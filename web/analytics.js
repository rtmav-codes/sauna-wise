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
  const stages=item.splits.map((end,i)=>({label:modes[i%2*2],ms:end-(item.splits[i-1]??0)}))
  const facts=mean===null?'This is your first recorded '+modes[item.mode].toLowerCase()+' session.':
    'Your session '+comparison(item.ms,mean)
  return {stages,mean,facts,count:prior.length+1}
}

const instructions='Combine the two facts into one short English sentence addressed to the user as “you”. Keep the mode name, all mm:ss times in order and the comparison as written. Return just the sentence without adding advice or health claims.'

export function localSummaryServer(){
  return ['http://127.0.0.1:4317','http://localhost:4317'].includes(location.origin)
}

// Send only whole seconds and a known mode. Never forward an account token
// across origins, including to the development listener.
export async function openAIRecap(item,{mean},{client,userId,signal}){
  const local=localSummaryServer()
  const mode=modes[item.mode]?.toLowerCase()
  const headers={'Content-Type':'application/json'}
  if(!mode||![item.ms,...(mean===null?[]:[mean])].every(x=>Number.isFinite(x)&&x>=0&&x<=86400000)){
    throw new Error('Invalid timing')
  }
  if(!local){
    if(location.protocol!=='https:'||!userId||!client)throw new Error('Sign-in required')
    const {data:{session}}=await client.auth.getSession()
    if(!session?.access_token||session.user.id!==userId)throw Object.assign(new Error(),{status:401})
    headers.Authorization='Bearer '+session.access_token
  }
  const result=await fetch(local?'http://127.0.0.1:8787/api/summary':'/api/summary',{
    method:'POST',credentials:'omit',redirect:'error',cache:'no-store',headers,
    signal:AbortSignal.any([signal,AbortSignal.timeout(16000)]),
    body:JSON.stringify({mode,durationSeconds:Math.floor(item.ms/1000),
      previousAverageSeconds:mean===null?null:Math.floor(mean/1000)})
  })
  if(!result.ok)throw Object.assign(new Error(),{status:result.status})
  const {summary}=await result.json()
  const input=`Your ${mode} session lasted ${clock(item.ms)}. It ${comparison(item.ms,mean)}`
  const text=checkedSummary(summary,mode,input)
  if(!text)throw new Error('Invalid recap')
  return text
}

// Allow the model to join the facts, but keep new claims and changed times out of the recap.
function checkedSummary(raw,mode,input){
  if(typeof raw!=='string')return
  const text=raw.trim()
  if(text.length>200||!/^[a-z][a-z0-9 ,:]*\.?$/i.test(text))return
  const lower=text.toLowerCase()
  // Reversing the subject and the average can change the meaning even with identical times.
  const timing=s=>(s.match(/[0-9:]+|\b(?:longer|shorter|average)\b/g)??[]).join(' ')
  const words=s=>s.toLowerCase().match(/[a-z]+/g)
  const allowed=new Set(words(input+' a an the and as at for with in which you completed lasting marking making'))
  const comparisonWord=input.match(/\b(first|matched|longer|shorter)\b/)[0]
  const output=words(lower)
  if(lower.includes(mode)&&timing(lower)===timing(input)&&output.includes(comparisonWord)&&
     output.every(word=>allowed.has(word)))return text
}

export async function summarize(item,stats){
  try{
    const mean=stats?.mean
    if(!Number.isFinite(item.ms)||item.ms<0||(mean!==null&&(!Number.isFinite(mean)||mean<0)))return
    const api=globalThis.window?.LanguageModel
    if(!api?.availability||!api.create)return
    const english=[{type:'text',languages:['en']}]
    const options={expectedInputs:english,expectedOutputs:english}
    // Creating a session in a downloadable or downloading state can start a model download.
    if(await api.availability(options)!=='available')return
    const mode=modes[item.mode].toLowerCase()
    const input=`Your ${mode} session lasted ${clock(item.ms)}. It ${comparison(item.ms,mean)}`
    const signal=AbortSignal.timeout(15000)
    const model=await api.create({...options,signal})
    try{
      const raw=await model.prompt(instructions+'\n'+input,{signal})
      if(!signal.aborted)return checkedSummary(raw,mode,input)
    }finally{model.destroy()}
  }catch{
    // Availability, session creation and generation can all fail. Keep the calculated facts.
    return undefined
  }
}
