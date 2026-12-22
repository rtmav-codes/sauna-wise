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
const pageHTML=`<section id="signin" hidden>
  <button id="google">Google</button><button id="apple">Apple</button>
  <button id="guest">Guest</button><p id="authInfo"></p></section>
  <button id="leave" hidden></button>
  <script type="module">
    import {enter,leave} from './auth.js'
    const button=document.getElementById('leave')
    button.onclick=leave
    enter(id=>{button.hidden=false;button.textContent=id||'Guest';document.getElementById('signin').hidden=true})
  </script>`

async function bundle(url){
  const [{output}]=await build({
    configFile:false,envDir:false,envPrefix:[],cacheDir:temp,logLevel:'error',
    define:{'import.meta.env.VITE_SUPABASE_URL':JSON.stringify(url),
      'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY':JSON.stringify(key)},
    build:{write:false,lib:{entry:'web/auth.js',formats:['es'],fileName:'auth'}}
  })
  return output[0].code
}

let browser
try{
  let script=await bundle('malformed')
  browser=await chromium.launch({channel:'chrome',env:{HOME:temp,TMPDIR:temp,PATH:process.env.PATH},
    args:['--host-resolver-rules=MAP * ~NOTFOUND']})
  const page=await browser.newPage({serviceWorkers:'block'})
  page.setDefaultTimeout(5000)
  const errors=[],requests=[]
  page.on('pageerror',error=>errors.push(error.message))
  let enabled=false,verified=true,settingsOffline=false
  const fixture=async route=>{
    const req=route.request(),url=new URL(req.url())
    if(url.origin+'/'===site){
      if(url.pathname==='/auth.js')return route.fulfill({body:script,contentType:'text/javascript'})
      if(url.pathname==='/')return route.fulfill({body:pageHTML,contentType:'text/html'})
      return route.fulfill({status:404})
    }
    const json=(payload,status=200)=>route.fulfill({status,json:payload,headers:{'access-control-allow-origin':site.slice(0,-1)}})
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
    const target=await browser.newPage({serviceWorkers:'block'})
    target.setDefaultTimeout(5000)
    await target.route('**/*',fixture)
    try{return await checkProvider(target,site,provider)}
    finally{await target.close()}
  }
  assert.match(await probe('google'),/VITE_SUPABASE_URL/)
  await page.goto(site)
  await page.waitForSelector('#signin')
  assert.ok(await page.isDisabled('#apple')&&await page.isDisabled('#google'))
  assert.match(await page.innerText('#authInfo'),/not configured/)
  await page.click('#guest')
  assert.equal(await page.innerText('#leave'),'Guest')
  await page.reload()
  await page.click('#leave')
  await page.waitForSelector('#signin')
  assert.deepEqual(requests,[])

  script=await bundle(' '+project+'/ ')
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
  assert.ok(await page.isEnabled('#apple')&&await page.isEnabled('#guest'))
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
    assert.ok(await page.isHidden('#leave'))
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
    await page.waitForSelector('#leave')
    assert.equal(await page.innerText('#leave'),user.id)
    assert.equal(page.url(),site)
    await page.click('#leave')
    await page.waitForSelector('#signin')
    assert.deepEqual(requests.slice(start),['token','user','logout'])
  }
  await page.click('summary')
  await page.click('form button[type=button]')
  await page.fill('[name=email]','test@example.test')
  await page.fill('[name=password]',crypto.randomUUID())
  await page.click('form button[type=submit]')
  await page.getByText(/Check your inbox/).waitFor()
  assert.equal(await page.inputValue('[name=password]'),'')
  assert.ok(await page.isEnabled('#guest'))
  await page.fill('[name=password]',crypto.randomUUID())
  await page.click('form button[type=submit]')
  await page.waitForSelector('#leave')
  assert.equal(await page.innerText('#leave'),user.id)
  // A rejected return must win over the signed-in session in this browser.
  const beforeFailure=requests.length
  await page.goto(site+'?error=access_denied&error_description=fixture_detail&state=fixture_state')
  async function checkRejectedReturn(){
    await page.waitForSelector('#signin')
    assert.equal(page.url(),site)
    assert.match(await page.innerText('#authInfo'),/canceled/)
    assert.doesNotMatch(await page.innerText('#authInfo'),/fixture_/)
    assert.ok(await page.isHidden('#leave')&&await page.isEnabled('#google'))
  }
  await checkRejectedReturn()
  await page.reload()
  await checkRejectedReturn()
  assert.deepEqual(requests.slice(beforeFailure),[])
  verified=false
  await page.goto(site+'?app=1')
  await page.getByText(/Unable to restore/).waitFor()
  verified=true
  await page.reload()
  await page.click('#leave')
  await page.waitForSelector('#signin')
  assert.equal(requests.at(-1),'logout')
  assert.deepEqual(errors,[])
  console.log('Google and Apple checks passed at the intercepted production origin, including preflight, PKCE, cancellation, retry, sign-out and email.')
}finally{
  await browser?.close()
  await rm(temp,{recursive:true,force:true})
}
