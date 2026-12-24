// Run with node tests/auth.js. A real SDK and an isolated Chrome profile, no server.
import assert from 'node:assert/strict'
import {mkdtemp,rm} from 'node:fs/promises'
import {resolve} from 'node:path'
import {chromium} from 'playwright-core'
import {build} from 'vite'
import {checkProvider, hostedSite} from '../scripts/check-oauth.mjs'

const temp=await mkdtemp(resolve('tests/auth-browser.'))
process.env.TMPDIR=temp
// Chrome cannot resolve any host. Intercept the exact production origin so
// tests catch an incorrect redirect without contacting a real project.
const site=hostedSite
assert.equal(site,'https://sauna-wise.vercel.app/')
const project='https://auth.example.test'
const key='sb_publishable_'+crypto.randomUUID()
const user={id:crypto.randomUUID()}
const legacy={
  'saunawise.v1':JSON.stringify({name:'Old journal',mode:2,log:[{notes:'Local only'}],run:{saved:1000}}),
  'zones.saunawise.v1':'[85,110]'
}

// Build only from this checkout. Never read the developer's provider settings.
async function buildSite(project) {
  const result=await build({
    root:'web',configFile:false,envDir:false,envPrefix:[],publicDir:false,logLevel:'error',
    cacheDir:temp,
    define:{'import.meta.env.VITE_SUPABASE_URL':JSON.stringify(project),
      'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY':JSON.stringify(key)},
    build:{write:false}
  })
  const assets=new Map([result].flat().flatMap(bundle=>bundle.output).map(asset=>['/'+asset.fileName,asset]))
  return (route,path)=>{
    const asset=assets.get(path==='/'?'/index.html':path)
    if(!asset)return route.fulfill({status:404})
    const contentType=asset.type==='chunk'?'text/javascript':path.endsWith('.css')?'text/css':'text/html'
    return route.fulfill({body:asset.code??asset.source,contentType})
  }
}

let browser
try{
  let serve=await buildSite('malformed')
  browser=await chromium.launch({channel:'chrome',env:{HOME:temp,TMPDIR:temp,PATH:process.env.PATH},
    args:['--host-resolver-rules=MAP * ~NOTFOUND']})
  const page=await browser.newPage({serviceWorkers:'block',reducedMotion:'reduce'})
  page.setDefaultTimeout(5000)
  const errors=[],requests=[],workouts=[]
  page.on('pageerror',error=>errors.push(error.message))
  let enabled=false,verified=true,settingsOffline=false,journalOffline=true
  const fixture=async route=>{
    const req=route.request(),url=new URL(req.url())
    if(url.origin+'/'===site)return serve(route,url.pathname)
    const json=(payload,status=200)=>route.fulfill({status,json:payload,headers:{'access-control-allow-origin':site.slice(0,-1)}})
    if(url.origin===project&&url.pathname.startsWith('/rest/v1/')){
      if(req.method()!=='GET')errors.push('Unexpected account write')
      if(url.pathname==='/rest/v1/profiles'){
        if(journalOffline)return json({message:'Unavailable'},403)
        return json([{id:user.id,unit:'C',goal:3}])
      }
      if(url.pathname==='/rest/v1/workouts'){
        if(url.searchParams.get('user_id')!=='eq.'+user.id)errors.push('Unscoped activity history')
        return json(workouts)
      }
      return json([])
    }
    if(url.origin!==project||!url.pathname.startsWith('/auth/v1/')){
      errors.push('Unexpected origin or path')
      return route.abort()
    }
    const path=url.pathname.split('/').pop()
    requests.push(path)
    if(path==='authorize')return route.fulfill({body:'Consent screen',contentType:'text/html'})
    if(req.headers().apikey!==key)errors.push('Missing publishable key')
    if(path==='settings'){
      if(settingsOffline)return json({},503)
      return json({external:{apple:enabled,google:enabled}})
    }
    if(path==='signup'){
      if(url.searchParams.get('redirect_to')!==site||req.postDataJSON().code_challenge_method!=='s256')errors.push('Bad signup redirect or PKCE')
      return json(user)
    }
    if(path==='token'){
      if(url.searchParams.get('grant_type')==='pkce'){
        const {auth_code,code_verifier}=req.postDataJSON()
        if(!code_verifier)errors.push('Missing PKCE verifier')
        if(auth_code==='expired')return json({message:'expired'},400)
        if(auth_code!=='valid')errors.push('Unexpected code')
      }
      return json({user,access_token:'test',refresh_token:'test',expires_in:3600,token_type:'bearer'})
    }
    if(path==='user')return json(verified?user:{id:crypto.randomUUID()})
    if(path==='logout'&&url.searchParams.get('scope')==='local')return route.fulfill({status:204})
    errors.push('Unexpected request '+path)
    return route.abort()
  }
  await page.route('**/*',fixture)
  async function probe(provider){
    const target=await browser.newPage({serviceWorkers:'block',reducedMotion:'reduce'})
    target.setDefaultTimeout(5000)
    await target.route('**/*',fixture)
    try{return await checkProvider(target,site,provider)}
    finally{await target.close()}
  }
  assert.match(await probe('google'),/VITE_SUPABASE_URL/)
  async function signOut(){
    await page.click('#profile')
    await page.getByRole('button',{name:'Settings',exact:true}).click()
    await page.getByRole('button',{name:'Sign out',exact:true}).click()
    await page.waitForSelector('#signin:not([hidden])')
    await noGuest()
    assert.equal(page.url(),site+'?app=1')
  }
  async function noGuest(){
    assert.equal(await page.locator('#guest').count(),0)
    assert.equal(await page.getByRole('button',{name:'Continue as guest'}).count(),0)
    assert.doesNotMatch(await page.locator('#signin').innerText(),/guest/i)
    // The account options stay available on the sign-in screen.
    assert.ok(await page.isVisible('#google')&&await page.isVisible('#apple'))
    if(await page.locator('[data-email-auth]').count())
      assert.equal(await page.locator('[data-email-auth] summary').innerText(),'Continue with email')
  }
  async function journalIntact(){
    for(const [name,value] of Object.entries(legacy)){
      assert.equal(await page.evaluate(key=>localStorage.getItem(key),name),value)
    }
  }
  await page.goto(site+'?app=1')
  await page.waitForSelector('#signin')
  assert.ok(await page.isDisabled('#apple')&&await page.isDisabled('#google'))
  assert.match(await page.innerText('#authInfo'),/not configured/)
  await noGuest()
  // An old guest choice must not open the local journal without an account.
  await page.evaluate(data=>{
    localStorage.setItem('sw.guest','yes')
    localStorage.setItem('saunawise.v1',JSON.stringify({name:'Guest',unit:'C',goal:3,log:[]}))
    for(const [key,value] of Object.entries(data))localStorage.setItem(key,value)
  },legacy)
  await page.reload()
  await page.waitForSelector('#signin:not([hidden])')
  await noGuest()
  assert.ok(await page.isHidden('#app'))
  await page.evaluate(()=>localStorage.removeItem('saunawise.v1'))
  await page.evaluate(data=>{
    for(const [key,value] of Object.entries(data))localStorage.setItem(key,value)
  },legacy)
  assert.deepEqual(requests,[])

  serve=await buildSite(' '+project+'/ ')
  for(const suffix of ['?code=a&code=b','?code=x#error=access_denied','?error_description=private',
    '#access_token=private','?code=valid&provider_token=private','?code=valid&id_token=private',
    '?code=valid&sb_flow_id=a&sb_flow_id=b','?code=valid#sb_flow_id=other','?provider_refresh_token=private']){
    await page.goto('about:blank')
    await page.goto(site+suffix)
    await page.waitForSelector('#signin')
    assert.match(await page.innerText('#authInfo'),/canceled/)
    assert.equal(page.url(),site)
  }
  await page.click('#apple')
  await page.getByText(/not enabled/).waitFor()
  assert.deepEqual(requests,['settings'])
  assert.match(await probe('apple'),/Enable this provider/)
  settingsOffline=true
  await page.click('#google')
  await page.getByText(/could not start/).waitFor()
  assert.ok(await page.isEnabled('#apple')&&await page.isEnabled('#google'))
  await noGuest()
  settingsOffline=false
  enabled=true
  for(const name of ['google','apple'])assert.equal(await probe(name),null)
  assert.ok(requests.every(req=>req==='settings'),'Preflight must stop before consent')
  // Leaving the provider without returning a code should allow another try.
  for(const provider of ['google','apple']){
    await page.click('#'+provider)
    await page.waitForURL(project+'/auth/v1/authorize?**')
    await page.goBack()
    await page.waitForSelector('#signin')
    assert.equal(page.url(),site)
    assert.ok(await page.isEnabled('#google')&&await page.isEnabled('#apple'))
    assert.ok(await page.isHidden('#app'))
  }
  // A different flow's code must not consume the last verifier.
  await page.click('#google')
  await page.waitForURL(project+'/auth/v1/authorize?**')
  await page.goto(site+'?code=valid&sb_flow_id=wrong-flow-id')
  await page.getByText(/could not finish/).waitFor()
  assert.equal(page.url(),site)
  assert.ok(!requests.includes('token'))
  await page.click('#google')
  await page.waitForURL(project+'/auth/v1/authorize?**')
  const query=new URL(page.url()).searchParams
  assert.equal(query.get('provider'),'google')
  assert.equal(query.get('redirect_to'),site)
  assert.equal(query.get('code_challenge_method'),'s256')
  await page.goto(site+'?code=expired')
  await page.waitForSelector('#signin')
  assert.match(await page.innerText('#authInfo'),/could not finish/)
  assert.equal(page.url(),site)
  assert.equal(requests.filter(x=>x==='token').length,1)
  for(const provider of ['apple','google']){
    await page.click('#'+provider)
    await page.waitForURL(project+'/auth/v1/authorize?**')
    assert.equal(new URL(page.url()).searchParams.get('provider'),provider)
    assert.equal(new URL(page.url()).searchParams.get('redirect_to'),site)
    const start=requests.length
    await page.goto(site+'?code=valid')
    await page.waitForSelector('#retryAccount')
    assert.deepEqual(await page.locator('#signin button:visible').allTextContents(),
      ['Retry loading journal','Sign out'])
    assert.equal(page.url(),site)
    await page.click('#signOutAccount')
    await page.waitForSelector('#signin:not([hidden]) #google:not([hidden])')
    await noGuest()
    assert.deepEqual(requests.slice(start),['token','user','logout'])
    await journalIntact()
  }
  await page.click('[data-email-auth] summary')
  await page.click('[data-email-auth] form button[type=button]')
  await page.fill('[name=email]','test@example.test')
  await page.fill('[name=password]',crypto.randomUUID())
  await page.click('[data-email-auth] form button[type=submit]')
  await page.getByText(/Check your inbox/).waitFor()
  assert.equal(await page.inputValue('[name=password]'),'')
  await noGuest()
  await page.fill('[name=password]',crypto.randomUUID())
  await page.click('[data-email-auth] form button[type=submit]')
  await page.waitForSelector('#retryAccount')
  journalOffline=false
  await page.click('#retryAccount')
  await page.waitForSelector('#welcome')
  const cache=await page.evaluate(id=>JSON.parse(localStorage.getItem('saunawise.v1.'+id)),user.id)
  assert.deepEqual(cache.log,[])
  assert.equal(cache.run,null)
  assert.equal(cache.mode,0)
  await journalIntact()
  // A completed workout arrives from another device. The untouched guest
  // journal and an account with no posts must not change what Activities shows.
  workouts.push({user_id:user.id,session_id:crypto.randomUUID(),date:Date.UTC(2026,11,19),
    mode:1,ms:630000,splits:[],temps:['Steam room 42°C'],venue_name:'North baths',
    manual_avg_bpm:103,thermal_comfort:4,notes:'Private check-in'})
  workouts.push({...workouts[0],session_id:crypto.randomUUID(),date:Date.UTC(2026,11,13),manual_avg_bpm:97})
  await page.reload()
  await page.click('#activities')
  const rows=page.locator('#activityList .viewRecap')
  assert.equal(await rows.count(),2)
  const preview=await rows.first().innerText()
  for(const detail of ['Steam room','10:30','42°C','North baths','103 bpm','Comfort 4/5']){
    assert.ok(preview.includes(detail),'Missing synced activity detail '+detail)
  }
  assert.doesNotMatch(await page.innerText('#activityList'),/Local only/)
  await rows.first().click()
  assert.deepEqual(await page.locator('#heartChart .manualRate b').allInnerTexts(),['103 bpm','97 bpm'])
  assert.equal(await page.locator('#heartChart svg').count(),0)
  await page.click('#activityBack')
  await rows.last().click()
  assert.ok(await page.isHidden('#heartChart'))
  assert.match(await page.innerText('#breakdown'),/97 bpm manual average/)
  await page.click('#activityBack')
  await journalIntact()
  // A rejected return must win over the signed-in session in this browser.
  const beforeFailure=requests.length
  await page.goto(site+'?error=access_denied&error_description=fixture_detail&state=fixture_state')
  async function checkRejectedReturn(){
    await page.waitForSelector('#signin')
    assert.equal(page.url(),site)
    assert.match(await page.innerText('#authInfo'),/canceled/)
    assert.doesNotMatch(await page.innerText('#authInfo'),/fixture_/)
    assert.ok(await page.isHidden('#app')&&await page.isEnabled('#google'))
  }
  await checkRejectedReturn()
  await page.reload()
  await checkRejectedReturn()
  assert.deepEqual(requests.slice(beforeFailure),[])
  verified=false
  await page.goto(site+'?app=1')
  await page.getByText(/Unable to restore/).waitFor()
  verified=true
  user.is_anonymous=true
  await page.reload()
  await page.getByText(/Unable to restore/).waitFor()
  assert.ok(await page.isHidden('#app'))
  user.is_anonymous=false
  await page.reload()
  await signOut()
  await journalIntact()
  assert.equal(requests.at(-1),'logout')
  assert.deepEqual(errors,[])
  console.log('Simulated Google, Apple and email checks passed with no guest entry, including PKCE, cancellation, journal retry, both sign-out paths and cache isolation.')
}finally{
  await browser?.close()
  await rm(temp,{recursive:true,force:true})
}
