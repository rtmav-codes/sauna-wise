// Build, sign in and receive synthetic summaries entirely through browser fixtures.
import assert from 'node:assert/strict'
import {chromium} from 'playwright-core'
import {openTestSite} from './browser-site.js'

const origin='https://app.example.test'
const browser=await chromium.launch({channel:'chrome',args:['--host-resolver-rules=MAP * ~NOTFOUND']})
try{
  const page=await browser.newPage({serviceWorkers:'block',reducedMotion:'reduce',viewport:{width:320,height:568}})
  page.setDefaultTimeout(7500)
  const errors=[],requests=[]
  page.on('pageerror',error=>errors.push(error.message))
  await openTestSite(page,origin)
  const sections=[
    ['Session overview','Your 05:00 sauna session is the first in your journal. No earlier sauna duration is available to compare with this entry.'],
    ['Heart rate','You didn’t record heart rate with this session.\nThe time alone can’t tell us how your pulse changed.'],
    ['Recovery and next session','Keep the session type and duration handy. When you next record a sauna session, compare the result with today’s five minutes.']
  ]
  const summary=sections.map(([title,paragraph])=>title+'\n'+paragraph).join('\n\n')
  const markdown=`## Overview
Your sauna session lasted **06:00**, a minute longer than your previous session of *05:00*.

## Heart Rate & Zones
No readings were available for this session.

## Next Session
- **Compare durations** with this session.
- Record how you felt in your \`notes\`.`
  await page.route(origin+'/api/summary',route=>{
    requests.push(route.request())
    const text=[summary,markdown,'<script>unexpected</script>'][requests.length-1]
    return route.fulfill({json:{summary:text}})
  })
  const click=name=>page.getByRole('button',{name,exact:true}).click()
  await click('Continue with Google')
  await page.selectOption('[name=unit]','C')
  await click('Save preferences')
  async function save(minutes){
    await click('Sauna')
    await click('Log manually')
    await page.fill('[name=minutes]',minutes)
    await page.fill('[name=notes]','Synthetic private note')
    await click('Save session')
  }
  await save('5')
  await page.getByText(/✦ AI summary$/).waitFor()
  assert.equal(requests.length,1)
  assert.ok(requests[0].headers().authorization==='Bearer test')
  assert.deepEqual(requests[0].postDataJSON(),{mode:'sauna',durationSeconds:300,previousAverageSeconds:null})
  assert.deepEqual(await page.locator('#insight h2').allInnerTexts(),sections.map(x=>x[0]))
  assert.deepEqual(await page.locator('#insight p').allInnerTexts(),sections.map(x=>x[1]))
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  await click('Return to main menu')
  await page.reload()
  await click('Activities')
  await page.getByRole('button',{name:/View Sauna recap/}).click()
  await page.getByText(/✦ AI summary$/).waitFor()
  assert.equal(requests.length,1)
  await click('Back to Activities')
  await click('Start')
  await save('6')
  await page.getByText(/✦ AI summary$/).waitFor()
  assert.deepEqual(await page.locator('#insight h2').allInnerTexts(),['Overview','Heart Rate & Zones','Next Session'])
  assert.equal(await page.locator('#insight section svg').count(),3)
  assert.deepEqual(await page.locator('#insight strong').allInnerTexts(),['06:00','Compare durations'])
  assert.equal(await page.innerText('#insight em'),'05:00')
  assert.equal(await page.innerText('#insight code'),'notes')
  assert.equal(await page.locator('#insight ul > li').count(),2)
  assert.doesNotMatch(await page.innerText('#recap'),/\*\*|##|OpenAI|Gemma/i)
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  await click('Return to main menu')
  await save('7')
  await page.getByText(/couldn’t verify/).waitFor()
  assert.match(await page.innerText('#source'),/Calculated/)
  assert.match(await page.innerText('#insight'),/01:30 longer.*05:30/)
  assert.equal(await page.locator('#insight :is(script,svg,strong)').count(),0)
  assert.equal(requests.length,3)
  assert.deepEqual(errors,[])
  console.log('PASS authenticated summaries, cached Activities recaps, Markdown sections and invalid reply handling')
}finally{
  await browser.close()
}
