import assert from 'node:assert/strict'
import {mkdtempSync,rmSync} from 'node:fs'
import {fileURLToPath} from 'node:url'
import {chromium} from 'playwright-core'
import {openTestSite} from './browser-site.js'

const work=mkdtempSync(fileURLToPath(new URL('./ai-chrome.',import.meta.url)))
process.env.TMPDIR=work
let browser
try{
  browser=await chromium.launch({channel:'chrome',args:[
    '--disable-component-update','--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'
  ]})
  const page=await browser.newPage({offline:true,serviceWorkers:'block',reducedMotion:'reduce'})
  page.setDefaultTimeout(5000)
  const errors=[]
  page.on('pageerror',error=>errors.push(error.message))
  await openTestSite(page)
  await page.click('#google')
  await page.selectOption('[name=unit]','C')
  await page.getByRole('button',{name:'Save preferences'}).click()
  // The standalone capability probe imports these two modules outside the bundle.
  for(const name of ['analytics','model']){
    await page.route('**/'+name+'.js',route=>route.fulfill({
      path:fileURLToPath(new URL('../web/'+name+'.js',import.meta.url))
    }))
  }
  const native=await page.evaluate(async()=>{
    const {analytics,summarize}=await import('./analytics.js')
    const item={mode:0,ms:300000,splits:[]}
    const english=[{type:'text',languages:['en']}]
    const status=await window.LanguageModel?.availability?.({expectedInputs:english,expectedOutputs:english})
    return {secure:isSecureContext,offline:!navigator.onLine,status,summary:await summarize(item,analytics(item,[item]))}
  })
  assert.ok(native.secure&&native.offline)
  if(native.status!=='available')assert.equal(native.summary,undefined)
  console.log('Chrome',browser.version(),'native Prompt API',native.status??'absent',native.summary??'calculated fallback')

  // Check the source label and text in the real save flow with simulated responses.
  async function save(minutes,response){
    await page.evaluate(reply=>{
      Object.defineProperty(window,'LanguageModel',{configurable:true,value:{
        availability:async()=>'available',
        create:async()=>({prompt:async()=>reply,destroy(){window.released=true}})
      }})
      window.released=false
    },response)
    await page.getByRole('button',{name:'Sauna',exact:true}).click()
    await page.getByRole('button',{name:'Log manually'}).click()
    await page.fill('[name=minutes]',minutes)
    await page.getByRole('button',{name:'Save session'}).click()
    await page.waitForFunction(()=>window.released)
  }
  const valid='Your first recorded sauna session lasted 05:00.'
  await save('5',valid)
  assert.match(await page.innerText('#source'),/AI summary/)
  assert.equal(await page.innerText('#insight'),valid)
  await page.click('#done')
  await save('6','Your sauna session lasted 06:00, which was 01:00 shorter than your previous average of 05:00.')
  assert.match(await page.innerText('#source'),/Calculated/)
  assert.match(await page.innerText('#insight'),/01:00 longer.*05:00/)
  assert.deepEqual(errors,[])
  console.log('Simulated Chrome responses passed the generated and calculated UI checks.')
}finally{
  await browser?.close()
  rmSync(work,{recursive:true,force:true})
}
