import assert from 'node:assert/strict'
import {mkdtempSync,rmSync} from 'node:fs'
import {fileURLToPath} from 'node:url'
import {chromium} from 'playwright-core'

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
  // Serve the app in memory without a dev server, provider configuration or any outbound requests.
  const origin='http://127.0.0.1'
  await page.route('**/*',route=>{
    const url=new URL(route.request().url())
    if(url.origin!==origin)return route.abort()
    const path=url.pathname
    const script=body=>route.fulfill({contentType:'text/javascript',body})
    if(path==='/auth.js')return script('export const client=null,leave=()=>{},enter=open=>open()')
    if(path.endsWith('.css')&&route.request().resourceType()==='script')return script('')
    if(path!=='/'&&!/^\/[a-z]+\.(js|css)$/.test(path))return route.abort()
    const file=new URL('../web'+(path==='/'?'/index.html':path),import.meta.url)
    return route.fulfill({path:fileURLToPath(file)})
  })
  await page.addInitScript(()=>localStorage.setItem('saunawise.v1',JSON.stringify({
    goal:3,unit:'C',mode:0,rounds:2,log:[],run:null
  })))
  await page.goto(origin+'/?app=1')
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
