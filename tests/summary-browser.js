// Only --live sends a single synthetic seven-minute session to the local API.
import {chromium} from 'playwright-core'
import assert from 'node:assert/strict'
import {openTestSite} from './browser-site.js'

const live=process.argv.includes('--live')
const browser=await chromium.launch({channel:'chrome'})
try{
  const page=await browser.newPage({reducedMotion:'reduce',viewport:{width:375,height:820}})
  page.setDefaultTimeout(20000)
  await page.addInitScript(()=>Object.defineProperty(window,'LanguageModel',{value:undefined}))
  const endpoint='http://127.0.0.1:8787/api/summary'
  const requests=[]
  page.on('request',r=>{
    if(r.url()===endpoint&&r.method()==='POST')requests.push(r)
  })
  if(!live)await page.route(endpoint,route=>{
    const headers={'Access-Control-Allow-Origin':'http://127.0.0.1:4317'}
    if(requests.length===1)return route.fulfill({status:503,headers})
    return route.fulfill({headers,json:{summary:'Your first recorded sauna session lasted 07:00.'}})
  })
  const click=name=>page.getByRole('button',{name,exact:true}).click()
  await openTestSite(page)
  await click('Continue with Google')
  await page.selectOption('[name=unit]','C')
  await click('Save preferences')
  await click('Sauna')
  await click('Log manually')
  await page.fill('[name=minutes]','7')
  await page.fill('[name=t0]','42')
  await page.fill('[name=notes]','Synthetic private note')
  await click('Save session')
  await page.locator('#cloudSummary summary').click()
  assert.equal(requests.length,0)
  if(!live){
    await click('Send timing and summarize')
    await page.getByText(/Cloud summary unavailable/).waitFor()
    assert.match(await page.innerText('#source'),/Calculated/)
  }
  const response=page.waitForResponse(r=>r.url()===endpoint&&r.request().method()==='POST')
  await click('Send timing and summarize')
  assert.equal((await response).status(),200)
  await page.getByText(/AI summary · OpenAI/).waitFor()
  assert.match(await page.innerText('#insight'),/07:00/)
  assert.equal(requests.length,live?1:2)
  for(const r of requests){
    assert.ok(!r.headers().authorization)
    assert.deepEqual(r.postDataJSON(),{mode:'sauna',durationSeconds:420,previousAverageSeconds:null})
  }
  console.log(live?'PASS Chrome → Go → OpenAI, synthetic recap only':'PASS consent, minimized payload, error recovery and source label')
}finally{
  await browser.close()
}
