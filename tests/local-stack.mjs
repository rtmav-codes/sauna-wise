// Invoked only inside the disposable cluster created by supabase/tests/run-local.sh.
// The provider redirect, token exchange and user endpoint are fixtures. The built
// app, Supabase client, PostgREST, migration and row policies run as shipped.
import assert from 'node:assert/strict'
import {execFileSync, spawn} from 'node:child_process'
import {createHash, createHmac, randomBytes, randomUUID} from 'node:crypto'
import {once} from 'node:events'
import {existsSync} from 'node:fs'
import {createInterface} from 'node:readline'
import {request} from 'node:http'
import {basename, dirname, resolve} from 'node:path'
import {setTimeout as delay} from 'node:timers/promises'
import {build} from 'vite'
import {chromium} from 'playwright-core'
import {createClient} from '@supabase/supabase-js'
import {createCloud} from '../web/cloud.js'
import {loadFeed} from '../web/social.js'

const work = process.argv[2]
assert.equal(dirname(work), process.cwd())
assert.match(basename(work), /^\.postgres\.[A-Za-z0-9]+$/)
const env = {PATH:process.env.PATH, HOME:work, LC_ALL:'C'}
const sql = input => execFileSync('psql', [
  '-XwqAt', '-v', 'ON_ERROR_STOP=1', '-h', work, '-p', '55432', '-U', 'postgres', 'postgres'
], {env, input, encoding:'utf8'}).trim()
assert.equal(sql('show data_directory'), resolve(work,'data'))
assert.equal(sql('show listen_addresses'), '')
const users = [randomUUID(), randomUUID()]
sql(`
  create role sw_api login noinherit;
  grant authenticated, anon to sw_api;
  create or replace function auth.uid() returns uuid language sql stable as $$
    select (current_setting('request.jwt.claims', true)::json->>'sub')::uuid
  $$;
  insert into auth.users(id) values ('${users[0]}'), ('${users[1]}');
`)

const socketPath = work+'/postgrest.sock'
const secret = randomBytes(32).toString('hex')
const api = spawn(process.env.POSTGREST || 'postgrest', [], {
  env: {...env, DYLD_FALLBACK_LIBRARY_PATH:execFileSync('pg_config',['--libdir'],{encoding:'utf8'}).trim(),
    PGRST_DB_URI:'postgresql://sw_api@/postgres?host='+encodeURIComponent(work)+'&port=55432',
    PGRST_DB_ANON_ROLE:'anon', PGRST_SERVER_UNIX_SOCKET:socketPath,
    PGRST_JWT_SECRET:secret, PGRST_LOG_LEVEL:'error'},
  stdio:['ignore','ignore','inherit']
})
let startupError
api.on('error', error => { startupError = error })

// All requests are intercepted below, including the exact production return.
const origin = 'https://sauna-wise.vercel.app'
const endPoint = 'https://api.saunawise.test'
const errors = []
function session(id){
  // These credentials are ephemeral and valid only in this private local cluster.
  const user = {id, role:'authenticated', aud:'authenticated'}
  const encode = obj => Buffer.from(JSON.stringify(obj)).toString('base64url')
  const exp = Math.floor(Date.now()/1000)+600
  const body = encode({alg:'HS256',typ:'JWT'})+'.'+encode({sub:id, role:user.role,exp})
  const token = body+'.'+createHmac('sha256',secret).update(body).digest('base64url')
  return {access_token:token, token_type:'bearer', expires_in:600, refresh_token:randomUUID(), user}
}

// Forward only the SDK's REST requests to the isolated Unix socket.
function rest(req, url){
  return new Promise((resolve,reject)=>{
    const headers = Object.fromEntries(Object.entries(req.headers()).filter(([name])=>
      ['accept','authorization','prefer','content-type','range','range-unit'].includes(name)))
    const upstream = request({socketPath, path:url.pathname.slice('/rest/v1'.length)+url.search,
      method:req.method(), headers}, res=>{
      const chunks=[]
      res.on('data',chunk=>chunks.push(chunk))
      res.on('end',()=>{
        if(res.statusCode>=400)errors.push(req.method()+' '+url.pathname+' HTTP '+res.statusCode)
        resolve({status:res.statusCode,body:Buffer.concat(chunks),contentType:res.headers['content-type']})
      })
    })
    upstream.on('error',reject)
    upstream.end(req.postDataBuffer())
  })
}

async function crossDeviceCheck(executable) {
  const token = session(users[0]).access_token
  const send = (url,method,prefer,body) => rest({
    method:()=>method,headers:()=>({'authorization':'Bearer '+token,'prefer':prefer,'content-type':'application/json'}),
    postDataBuffer:()=>body
  },new URL(url))
  async function phone(action) {
    const proc = spawn(executable,[users[0],work,action],{stdio:['pipe','pipe','inherit']})
    const completed = once(proc,'exit')
    const lines = createInterface({input:proc.stdout})
    try {
      for await (const line of lines) {
        const {url,method,prefer,body} = JSON.parse(line)
        const res = await send(url,method,prefer,Buffer.from(body,'base64'))
        proc.stdin.write(res.status+':'+res.body.toString('base64')+'\n')
      }
      assert.equal((await completed)[0],0)
    } finally {
      if (proc.exitCode===null) proc.kill()
    }
  }
  await phone('write')
  const client = createClient(endPoint,'fixture',{accessToken:async()=>null,global:{fetch:async (url,options)=>{
    const res = await send(String(url),options.method,new Headers(options.headers).get('prefer') || '',options.body)
    return new Response(res.body.length ? res.body : null,{status:res.status,headers:{'Content-Type':'application/json'}})
  }}})
  const cloud = createCloud(client,users[0])
  const data = await cloud.load()
  assert.equal(data.log.length,3)
  const item=data.log.find(row=>row.mode===3)
  assert.equal(item.notes,'Only me')
  assert.equal(item.manual_avg_bpm,103)
  assert.deepEqual(item.splits,[600125,721250])
  assert.deepEqual(item.temps,['Sauna 80°C'])
  assert.deepEqual(item.transition_lags,[17])
  const feed = await loadFeed(client,users[0])
  assert.equal(feed.comments.length,2)
  assert.equal(feed.likes.length,2)
  assert.ok(feed.comments.some(row=>row.body==='Hi from phone'))
  const post = data.posts.find(row=>row.workout_date===item.date)
  assert.equal(post.humidity_pct,0)
  assert.equal(post.venue_name,'Baths')
  assert.equal(post.temperature,'80°C')
  assert.equal(post.visibility,'followers')
  post.caption = 'Edited in browser'
  item.notes = 'From browser'
  cloud.save(data)
  await cloud.flush()
  await phone('read')
  console.log('PASS Swift and web workout, feed and interaction round trip through PostgREST')
}

const click = (root,name)=>root.getByRole('button',{name,exact:true}).click()
const idle = page => page.waitForSelector('.network:not([aria-busy])')
const synced = page => page.getByText('Account synced',{exact:true}).waitFor()
async function openAccount(browser,assets,index,provider){
  const page=await browser.newPage({reducedMotion:'reduce',serviceWorkers:'block'})
  page.setDefaultTimeout(6000)
  const credentials=session(users[index])
  const code=randomUUID()
  let challenge
  let exchanges=0, failFirstLoad=index===0
  page.on('pageerror',error=>errors.push(error.message))
  await page.route('**/*',async route=>{
    const req=route.request(), url=new URL(req.url())
    if(url.origin===origin){
      const asset=assets.get(url.pathname==='/'?'index.html':url.pathname.slice(1))
      if(!asset)return route.fulfill({status:404})
      const contentType=asset.type==='chunk'?'text/javascript':asset.fileName.endsWith('.css')?'text/css':'text/html'
      return route.fulfill({body:asset.code??asset.source,contentType})
    }
    if(url.origin!==endPoint)return route.abort()
    const headers={'access-control-allow-origin':origin,
      'access-control-allow-headers':req.headers()['access-control-request-headers']??'authorization',
      'access-control-allow-methods':'GET, POST, PATCH, DELETE, OPTIONS'}
    if(req.method()==='OPTIONS')return route.fulfill({headers,status:204})
    if(url.pathname==='/auth/v1/settings')return route.fulfill({headers,json:{external:{apple:true,google:true}}})
    if(url.pathname==='/auth/v1/authorize'){
      assert.equal(url.searchParams.get('provider'),provider.toLowerCase())
      assert.equal(url.searchParams.get('redirect_to'),origin+'/')
      challenge=url.searchParams.get('code_challenge')
      // Make the callback a new intercepted navigation. A followed HTTP
      // redirect can bypass Playwright's route for the returning document.
      const back=JSON.stringify(origin+'/?code='+code)
      return route.fulfill({contentType:'text/html',body:'<script>location.replace('+back+')</script>'})
    }
    if(url.pathname==='/auth/v1/token'){
      exchanges++
      const body=req.postDataJSON()
      assert.equal(body.auth_code,code)
      assert.equal(createHash('sha256').update(body.code_verifier).digest('base64url'),challenge)
      return route.fulfill({headers,json:credentials})
    }
    if(url.pathname==='/auth/v1/user')return route.fulfill({headers,json:credentials.user})
    if(failFirstLoad&&url.pathname==='/rest/v1/profiles'){
      failFirstLoad=false
      return route.fulfill({headers,status:403,json:{message:'Database unavailable'}})
    }
    if(url.pathname.startsWith('/rest/v1/'))return route.fulfill({headers,...await rest(req,url)})
    return route.abort()
  })
  await page.goto(origin+'/?app=1')
  await click(page,'Continue with '+provider)
  if(index===0){
    await page.locator('#retryAccount').waitFor()
    assert.match(await page.innerText('#authInfo'),/signed in, but your journal/)
    assert.equal(page.url(),origin+'/')
    await click(page,'Retry loading journal')
  }
  await page.selectOption('[name=unit]','C')
  assert.equal(exchanges,1,'Retry the journal without reusing the OAuth code')
  await page.fill('#form [name=nickname]',provider+' tester')
  await click(page,'Save preferences')
  await synced(page)
  return page
}

async function share(page,caption,visibility){
  await click(page,'Sauna')
  await click(page,'Log manually')
  await page.fill('[name=minutes]','7')
  await page.fill('[name=notes]','owner only')
  await page.fill('[name=t0]','82')
  await page.selectOption('[name=audience]',visibility)
  await click(page,'Save session')
  await click(page,'Edit post')
  await page.fill('[name=caption]',caption)
  assert.equal(await page.inputValue('#composer [name=visibility]'),visibility)
  await click(page.locator('#composer'),'Save changes')
}

let browser
try {
  for(let i=0;i<100&&!existsSync(socketPath)&&api.exitCode==null&&!startupError;i++)await delay(100)
  if(startupError)throw startupError
  assert.ok(existsSync(socketPath),'PostgREST did not create the private socket')
  const bundle=await build({root:'../../web',configFile:false,envDir:false,logLevel:'error',
    define:{'import.meta.env.VITE_SUPABASE_URL':JSON.stringify(endPoint),
      'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY':JSON.stringify('sb_publishable_'+randomUUID())},
    build:{write:false}})
  const assets=new Map(bundle.output.map(asset=>[asset.fileName,asset]))
  browser=await chromium.launch({channel:'chrome',args:['--host-resolver-rules=MAP * ~NOTFOUND']})
  const a=await openAccount(browser,assets,0,'Google')
  const b=await openAccount(browser,assets,1,'Apple')
  // Fail publishing once. Retry must reopen the feed and publish exactly once.
  const postURL='**/rest/v1/posts*'
  await a.route(postURL,route=>route.request().method()==='POST'
    ?route.fulfill({status:503,headers:{'access-control-allow-origin':origin},json:{message:'Try again'}})
    :route.fallback())
  await share(a,'Two browser test','public')
  await a.getByText('Retry sync before opening the feed.').waitFor()
  await a.unroute(postURL)
  await click(a,'Retry')
  await idle(a)
  await click(a,'Home')
  await share(a,'After following','followers')
  await idle(a)
  assert.equal(await a.getByRole('article').count(),2)
  assert.equal(sql(`select count(*) from posts p join workouts w
    on w.user_id=p.user_id and w.date=p.workout_date
    where w.session_id is not null and p.temperature='82°C' and w.temps->>0='Sauna 82°C'`),'2')
  await click(a,'Profile')
  await click(a,'Edit profile')
  await a.getByLabel('Username').fill('test.author')
  await click(a,'Save changes')
  await synced(a)
  await click(a,'Settings')
  await a.getByLabel('Profile visibility').selectOption('followers')
  await click(a,'Save visibility')
  await synced(a)
  await click(a,'Done')
  await idle(a)
  await click(b,'Feed')
  await idle(b)
  assert.equal(await b.getByRole('article').count(),1)
  assert.match(await b.innerText('#social'),/Two browser test/)
  assert.doesNotMatch(await b.innerText('#social'),/owner only|Google tester|test\.author/)
  await click(b,'Follow')
  await idle(b)
  assert.equal(await b.getByRole('article').count(),2)
  assert.match(await b.innerText('#social'),/After following/)
  assert.match(await b.innerText('#social'),/@test\.author/)
  await click(b.getByRole('article').filter({hasText:'Two browser test'}),'Unfollow')
  await idle(b)
  assert.equal(await b.getByRole('article').count(),1)
  assert.doesNotMatch(await b.innerText('#social'),/After following|test\.author/)
  await click(b,'Post options')
  await click(b,'Report post')
  await idle(b)
  assert.equal(sql('select count(*) from public.reports'),'1')
  await click(b,'Like · 0')
  await idle(b)
  await click(b,'Comments · 0')
  await b.fill('[placeholder="Add a comment"]','Well done')
  await click(b,'Post')
  await idle(b)
  await click(a,'Refresh')
  await idle(a)
  if (process.argv[3]) await crossDeviceCheck(process.argv[3])
  await click(a,'Comments · 1')
  assert.match(await a.innerText('dialog[open]'),/Well done/)
  await click(a,'Close')
  await click(a.getByRole('article').filter({hasText:'Two browser test'}),'Delete post')
  // A rejected delete must also roll back the cached journal and pending write.
  await a.route(postURL,route=>route.request().method()==='DELETE'
    ?route.fulfill({status:409,headers:{'access-control-allow-origin':origin},json:{message:'Try again'}})
    :route.fallback())
  await click(a.locator('dialog[open]'),'Delete post')
  await idle(a)
  await a.getByRole('alert').waitFor()
  await a.unroute(postURL)
  assert.equal(await a.evaluate(id=>JSON.parse(localStorage['saunawise.v1.'+id]).posts.length,users[0]),2)
  await a.evaluate(()=>window.dispatchEvent(new Event('online')))
  await synced(a)
  assert.equal(sql('select count(*) from public.posts'),'2')
  await click(a.locator('dialog[open]'),'Delete post')
  await idle(a)
  await click(b,'Close')
  await click(b,'Refresh')
  await idle(b)
  assert.equal(await b.locator('#social article').count(),0)
  await a.reload()
  await synced(a)
  assert.match(await a.innerText('#log'),/owner only/)
  assert.equal(sql('select count(*) from public.workouts'),'2')
  assert.equal(sql('select count(*) from public.posts'),'1')
  assert.equal(sql('select count(*) from public.likes'),'0')
  assert.equal(sql('select count(*) from public.comments'),'0')
  assert.equal(sql('select count(*) from public.reports'),'0')
  await click(b,'Home')
  await share(b,'From the second account','public')
  await idle(b)
  await click(a,'Feed')
  await idle(a)
  assert.match(await a.innerText('#social'),/From the second account/)
  await click(a,'Post options')
  await click(a,'Block author')
  await idle(a)
  await click(a,'Refresh')
  await idle(a)
  assert.doesNotMatch(await a.innerText('#social'),/From the second account/)
  assert.equal(sql('select count(*) from public.blocks'),'1')
  assert.deepEqual(errors,[])
  console.log('PASS two synthetic sessions, real SDK, local PostgREST, PostgreSQL and row policies')
} finally {
  if(errors.length)console.error(errors)
  await browser?.close()
  if(api.exitCode===null)api.kill()
}
