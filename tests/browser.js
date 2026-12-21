import {chromium} from 'playwright-core'
import assert from 'node:assert/strict'
const browser=await chromium.launch({channel:'chrome'})
try {
  for(const width of [375,1280]){
    const p=await browser.newPage({viewport:{width,height:850}})
    p.setDefaultTimeout(4000)
    const click=name=>p.getByRole('button',{name}).click()
    await p.goto('http://127.0.0.1:4317')
    await p.selectOption('select','C')
    await click('Save preferences')
    await click('Contrast')
    await click('Start')
    await p.reload()
    await click('Next')
    await click('Pause')
    await click('Finish')
    await click('Save session')
    await click('Steam room')
    await click('Log manually')
    await p.fill('[name=minutes]','12')
    await p.fill('[name=t1]','42')
    await click('Save session')
    await p.reload()
    await click('History')
    assert.match(await p.innerText('#log'),/42°C/)
    assert.equal(await p.locator('#log .row').count(),2)
    await click('Overview')
    assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
    console.log(width,'passed')
    await p.close()
  }
}finally{await browser.close()}
