// Only --live sends a single synthetic seven-minute session.
import {chromium} from 'playwright-core'
import assert from 'node:assert/strict'
import {openTestSite} from './browser-site.js'

const live=process.argv.includes('--live')
const browser=await chromium.launch({channel:'chrome',args:['--host-resolver-rules=MAP * ~NOTFOUND']})
try{
  const page=await browser.newPage({reducedMotion:'reduce',viewport:{width:375,height:820}})
  page.setDefaultTimeout(live?80000:7500)
  const endpoint='http://127.0.0.1:8787/api/summary'
  const requests=[]
  const failures=[
    [401,/Sign in again/],
    [422,/couldn’t verify/],
    [429,/Wait a minute/],
    [503,/AI summary isn’t configured/]
  ]
  const click=name=>page.getByRole('button',{name,exact:true}).click()
  await openTestSite(page)
  await page.route(endpoint,route=>{
    requests.push(route.request())
    if(live)return route.continue()
    const headers={'Access-Control-Allow-Origin':'http://127.0.0.1:4317'}
    const status=failures[requests.length-1]?.[0]
    if(status)return route.fulfill({status,headers})
    return route.fulfill({headers,json:{summary:`Session overview
Your first recorded sauna session lasted 07:00.

Recovery
Heart rate and recovery readings aren’t available for this session.

Next session
Compare your next entry against today’s seven minutes.`}})
  })
  await click('Continue with Google')
  await page.selectOption('[name=unit]','C')
  await click('Save preferences')
  await click('Sauna')
  await click('Log manually')
  await page.fill('[name=minutes]','7')
  await page.fill('[name=t0]','42')
  await page.fill('[name=notes]','Synthetic private note')
  assert.match(await page.innerText('#form'),/AI summary/)
  assert.doesNotMatch(await page.innerText('#form'),/OpenAI|Gemma/i)
  assert.equal(requests.length,0)
  await click('Save session')
  if(!live){
    for(const [,message] of failures){
      await page.getByText(message).waitFor()
      assert.match(await page.innerText('#source'),/Calculated/)
      await click('Summarize with AI')
    }
  }
  await page.getByText(/✦ AI summary$/).waitFor()
  assert.match(await page.innerText('#insight'),/07:00/)
  assert.doesNotMatch(await page.innerText('#recap'),/OpenAI|Gemma/i)
  assert.equal(requests.length,live?1:failures.length+1)
  for(const r of requests){
    assert.ok(!r.headers().authorization)
    assert.deepEqual(r.postDataJSON(),{mode:'sauna',durationSeconds:420,previousAverageSeconds:null})
  }
  console.log(live?'PASS Chrome → Go → AI summary, synthetic recap only':'PASS automatic summary, minimized payload, status handling, retry and source label')
}finally{
  await browser.close()
}
