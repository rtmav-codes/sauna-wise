import test from 'node:test'
import assert from 'node:assert/strict'
import {requestSummary} from '../web/analytics.js'

const item={date:2345678901,mode:3,ms:60123,notes:'private',temperatures:[41],heartRate:108}
const stats={mean:59950}
const summary=`Session overview
Your contrast session lasted 01:00, one second longer than your previous average of 00:59.

Recovery
There are no readings after this session. You can compare the duration, but there isn’t enough information to assess recovery.`

function fixture(t,origin='https://app.example.test'){
  const storage=new Map()
  const replace=(key,value)=>{
    const original=Object.getOwnPropertyDescriptor(globalThis,key)
    Object.defineProperty(globalThis,key,{configurable:true,writable:true,value})
    t.after(()=>original?Object.defineProperty(globalThis,key,original):delete globalThis[key])
  }
  replace('location',new URL(origin))
  replace('localStorage',{getItem:key=>storage.get(key)??null,setItem:(key,value)=>storage.set(key,value)})
  const userId=crypto.randomUUID()
  const session={access_token:crypto.randomUUID(),user:{id:userId}}
  const params={userId,client:{auth:{getSession:async()=>({data:{session}})}}}
  const fetch=t.mock.method(globalThis,'fetch',async()=>Response.json({summary}))
  return {fetch,session,params,storage}
}

test('hosted summaries use current Bearer, three timing fields, long timeout and no redirects',async t=>{
  const {fetch,session,params}=fixture(t)
  const timeout=t.mock.method(AbortSignal,'timeout')
  assert.equal(await requestSummary(item,stats,params),summary)
  const [url,request]=fetch.mock.calls[0].arguments
  assert.equal(url,'/api/summary')
  assert.equal(request.method,'POST')
  assert.equal(request.redirect,'error')
  assert.equal(request.credentials,'omit')
  assert.equal(request.cache,'no-store')
  assert.equal(timeout.mock.calls[0].arguments[0],75000)
  assert.ok(request.headers.Authorization==='Bearer '+session.access_token)
  assert.deepEqual(JSON.parse(request.body),{mode:'contrast',durationSeconds:60,previousAverageSeconds:59})
})

test('never forward a Supabase session to loopback',async t=>{
  const {fetch,params}=fixture(t,'http://127.0.0.1:4317')
  await requestSummary(item,stats,params)
  const [url,request]=fetch.mock.calls[0].arguments
  assert.equal(url,'http://127.0.0.1:8787/api/summary')
  assert.ok(!request.headers.Authorization)
})

test('invalid timings, changed user and insecure origins send nothing',async t=>{
  const {fetch,params,session}=fixture(t)
  await assert.rejects(requestSummary({...item,ms:Infinity},stats,params))
  await assert.rejects(requestSummary(item,stats,{...params,userId:null}))
  await assert.rejects(requestSummary(item,stats,{...params,userId:crypto.randomUUID()}))
  session.user.is_anonymous=true
  await assert.rejects(requestSummary(item,stats,params))
  session.user.is_anonymous=false
  globalThis.location=new URL('http://app.example.test')
  await assert.rejects(requestSummary(item,stats,params))
  assert.equal(fetch.mock.callCount(),0)
})

test('reject unverified, malformed and oversized replies, propagate status only and allow retries',async t=>{
  const {fetch,params,storage}=fixture(t)
  for(const body of ['{',JSON.stringify({summary:summary.replace('01:00','03:00')}),
      JSON.stringify({summary:'short'}),JSON.stringify({summary,padding:'x'.repeat(65536)})]){
    fetch.mock.mockImplementationOnce(async()=>new Response(body))
    await assert.rejects(requestSummary(item,stats,params),/Invalid recap/)
  }
  for(const status of [301,401,422,429,503]){
    fetch.mock.mockImplementationOnce(async()=>new Response('private',{status}))
    await assert.rejects(requestSummary(item,stats,params),err=>err.status===status&&!err.message.includes('private'))
  }
  assert.equal(storage.size,0)
  assert.equal(await requestSummary(item,stats,params),summary)
})

test('deduplicate in-flight requests and persist verified text scoped to account, workout and timing',async t=>{
  const {fetch,params,storage,session}=fixture(t)
  let started
  const dispatched=new Promise(resolve=>{started=resolve})
  fetch.mock.mockImplementationOnce(()=>new Promise(resolve=>started(()=>resolve(Response.json({summary})))))
  const first=requestSummary(item,stats,params)
  const finish=await dispatched
  const lookup=new Promise(resolve=>t.mock.method(localStorage,'getItem',key=>{
    resolve()
    return storage.get(key)??null
  }))
  const second=requestSummary({...item,notes:'changed'},stats,params)
  await lookup
  assert.equal(fetch.mock.callCount(),1)
  finish()
  assert.deepEqual(await Promise.all([first,second]),[summary,summary])
  assert.equal(storage.size,1)
  const [key]=storage.keys()
  assert.match(key,/^saunawise\.summary\.v1\.[a-f\d]{64}$/)
  assert.equal(storage.get(key),summary)
  const reloaded=await import('../web/analytics.js?reload')
  assert.equal(await reloaded.requestSummary(item,stats,params),summary)
  assert.equal(fetch.mock.callCount(),1)
  storage.set(key,'<script>corrupt</script>')
  await requestSummary(item,stats,params)
  await requestSummary({...item,date:item.date+1},stats,params)
  await requestSummary(item,{mean:80000},params)
  session.user.id=crypto.randomUUID()
  await requestSummary(item,stats,{...params,userId:session.user.id})
  assert.equal(fetch.mock.callCount(),5)
})
