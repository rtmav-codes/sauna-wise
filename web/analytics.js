import {clock,modes} from './model.js'

// Subtract the whole seconds shown on the two clocks, including at minute boundaries.
function comparison(ms,mean){
  if(mean===null)return 'was your first recorded session in this mode.'
  const diff=Math.floor(ms/1000)-Math.floor(mean/1000)
  if(!diff)return 'matched your previous average.'
  return 'was '+clock(Math.abs(diff)*1000)+(diff>0?' longer':' shorter')+' than your previous average of '+clock(mean)+'.'
}

export function analytics(item,log){
  const prior=log.filter(x=>x.mode===item.mode&&x!==item&&(item.date==null||x.date<item.date))
  const mean=prior.length?prior.reduce((sum,x)=>sum+x.ms,0)/prior.length:null
  const stages=(item.splits??[]).map((end,i)=>({label:modes[i%2*2],ms:end-(item.splits[i-1]??0)}))
  const facts=mean===null?'This is your first recorded '+modes[item.mode].toLowerCase()+' session.':
    'Your session '+comparison(item.ms,mean)
  return {stages,mean,facts,count:prior.length+1}
}

function localSummaryServer(){
  return ['http://127.0.0.1:4317','http://localhost:4317'].includes(location.origin)
}

// Match the Go validator and recheck locally cached text before display.
const unsafe=/[<>\x00-\x09\x0b-\x1f\x7f-\x9f\u061c\u200e-\u200f\u202a-\u202e\u2066-\u2069]|https?:|www\.|javascript:|data:|\]\s*[\[(:]|&(?:#\w+|[a-z][a-z0-9]+);/i
const provider=/\b(?:open[ -]*ai|gem(?:ma|ini)|gpt|chat[ -]*gpt|anthropic|claude|deepseek|llama|mistral)(?:\b|\d)/i
const internalTemperature=/\b(?:core|internal)[\s-]+(?:body[\s-]+)?temp(?:erature)?s?\b/i
export function checkedSummary(raw,{mode,durationSeconds}){
  if(typeof raw!=='string')return
  const text=raw.trim()
  const size=new TextEncoder().encode(text).length
  if(size<160||size>12000||text.split('\n').filter(line=>line.trim()).length<3)return
  const sessionMode=new RegExp('\\b'+mode+'\\b','i')
  const duration=new RegExp('(^|[^\\w:])'+clock(durationSeconds*1000)+'($|[^\\w:])')
  for(const version of [text,text.replace(/[*_`]/g,'')]){
    if(unsafe.test(version)||provider.test(version)||internalTemperature.test(version))return
    if(!sessionMode.test(version)||!duration.test(version))return
  }
  return text
}

function failure(status){
  return Object.assign(new Error(status===422?'Invalid recap':'Summary unavailable'),{status})
}

async function readSummary(response,facts){
  // Bound the decoded body even when Content-Length is absent or compressed.
  if(!response.body)throw failure(422)
  const reader=response.body.getReader()
  const decoder=new TextDecoder('utf-8',{fatal:true})
  let bytes=0,raw=''
  try{
    while(true){
      const {done,value}=await reader.read()
      if(done)break
      bytes+=value.byteLength
      if(bytes>65536)throw failure(422)
      raw+=decoder.decode(value,{stream:true})
    }
    const text=checkedSummary(JSON.parse(raw+decoder.decode())?.summary,facts)
    if(text)return text
  }catch{
    await reader.cancel().catch(()=>{})
  }
  throw failure(422)
}

const pending=new Map()

// The journal identifies workouts by (account, date). Keep both out of the
// request and cache only verified text, separately from journal sync.
export async function requestSummary(item,{mean},{client,userId}){
  const local=localSummaryServer()
  if(!Number.isInteger(item.mode)||!modes[item.mode]||
    ![item.ms,...(mean===null?[]:[mean])].every(x=>Number.isFinite(x)&&x>=0&&x<=86400000)){
    throw new Error('Invalid timing')
  }
  const headers={'Content-Type':'application/json'}
  if(!local){
    if(location.protocol!=='https:'||!userId||!client)throw failure(401)
    const {data:{session},error}=await client.auth.getSession()
    if(error||!session?.access_token||session.user?.id!==userId||session.user.is_anonymous)throw failure(401)
    headers.Authorization='Bearer '+session.access_token
  }
  const facts={mode:modes[item.mode].toLowerCase(),durationSeconds:Math.floor(item.ms/1000),
    previousAverageSeconds:mean===null?null:Math.floor(mean/1000)}
  const generate=async()=>{
    const response=await fetch(local?'http://127.0.0.1:8787/api/summary':'/api/summary',{
      method:'POST',credentials:'omit',redirect:'error',cache:'no-store',headers,
      signal:AbortSignal.timeout(75000),body:JSON.stringify(facts)
    })
    if(response.status!==200)throw failure(response.status)
    return readSummary(response,facts)
  }
  if(!Number.isSafeInteger(item.date))return generate()
  const identity=new TextEncoder().encode(JSON.stringify([userId,item.date,facts]))
  const digest=await crypto.subtle.digest('SHA-256',identity)
  const key='saunawise.summary.v1.'+Array.from(new Uint8Array(digest),x=>x.toString(16).padStart(2,'0')).join('')
  try{
    const cached=checkedSummary(localStorage.getItem(key),facts)
    if(cached)return cached
  }catch{/* Browser storage may be disabled. */}
  if(!pending.has(key)){
    // Let a started request finish even if its recap closes and reopens.
    const request=generate().then(text=>{
      try{localStorage.setItem(key,text)}catch{/* A full cache must not hide a successful summary. */}
      return text
    }).finally(()=>pending.delete(key))
    pending.set(key,request)
  }
  return pending.get(key)
}
