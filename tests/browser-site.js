import {resolve} from 'node:path'
import {build} from 'vite'

// Build only from this checkout. Never read the developer's provider settings.
export async function buildSite(project, key, sampleJournal=false) {
  const fixture=resolve('tests/journal-fixture.js')
  const result=await build({
    root:'web',configFile:false,envDir:false,envPrefix:[],publicDir:false,logLevel:'error',
    cacheDir:resolve('web/dist/.test-cache'),
    resolve:{alias:sampleJournal?{'./cloud.js':fixture,'./network.js':fixture}:{}},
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

const origin='http://127.0.0.1:4317'
const project='https://auth.example.test'
const user={id:crypto.randomUUID()}
export const journalKey='saunawise.v1.'+user.id
let site

// Exercise the real sign-in UI and SDK. Only these isolated browser contexts
// receive simulated Google consent, token exchange and user verification.
export async function openTestSite(page) {
  site??=buildSite(project,'sb_publishable_'+crypto.randomUUID(),true)
  const serve=await site
  await page.route('**/*',route=>{
    const url=new URL(route.request().url())
    if(url.origin===origin)return serve(route,url.pathname)
    if(url.href==='http://127.0.0.1:8787/api/summary')return route.fallback()
    if(url.origin!==project)return route.abort()
    const json=body=>route.fulfill({json:body,headers:{'access-control-allow-origin':origin}})
    switch(url.pathname){
      case '/auth/v1/settings':return json({external:{google:true,apple:true}})
      case '/auth/v1/authorize':return route.fulfill({contentType:'text/html',
        body:'<script>location.replace("'+origin+'/?code=fixture")</script>'})
      case '/auth/v1/token':return json({user,access_token:'test',refresh_token:'test',expires_in:3600,token_type:'bearer'})
      case '/auth/v1/user':return json(user)
      case '/auth/v1/logout':return route.fulfill({status:204})
      default:return route.abort()
    }
  })
  await page.goto(origin+'/?app=1')
  await page.waitForSelector('#signin')
}
