import test from 'node:test'
import assert from 'node:assert/strict'
import {openAIRecap} from '../web/analytics.js'

const item={mode:3,ms:60123,notes:'private',temperatures:[41],heartRate:108}
const stats={mean:59950}
const summary='Your contrast session lasted 01:00, which was 00:01 longer than your previous average of 00:59.'

function fixture(t,origin='https://app.example.test'){
  const previous=globalThis.location
  globalThis.location=new URL(origin)
  t.after(()=>{if(previous)globalThis.location=previous;else delete globalThis.location})
  const userId=crypto.randomUUID()
  const session={access_token:crypto.randomUUID(),user:{id:userId}}
  const params={userId,client:{auth:{getSession:async()=>({data:{session}})}},signal:new AbortController().signal}
  const fetch=t.mock.method(globalThis,'fetch',async()=>Response.json({summary}))
  return {fetch,session,params}
}

test('hosted summaries use the current session, the three timing fields and same-origin Go route',async t=>{
  const {fetch,session,params}=fixture(t)
  assert.equal(await openAIRecap(item,stats,params),summary)
  const [url,request]=fetch.mock.calls[0].arguments
  assert.equal(url,'/api/summary')
  assert.equal(request.redirect,'error')
  assert.equal(request.credentials,'omit')
  assert.ok(request.headers.Authorization==='Bearer '+session.access_token)
  assert.deepEqual(JSON.parse(request.body),{mode:'contrast',durationSeconds:60,previousAverageSeconds:59})
})

test('never forward a Supabase session to loopback',async t=>{
  const {fetch,params}=fixture(t,'http://127.0.0.1:4317')
  await openAIRecap(item,stats,params)
  const [url,request]=fetch.mock.calls[0].arguments
  assert.equal(url,'http://127.0.0.1:8787/api/summary')
  assert.ok(!request.headers.Authorization)
})

test('invalid timings, changed user and insecure origins send nothing',async t=>{
  const {fetch,params}=fixture(t)
  await assert.rejects(openAIRecap({...item,ms:Infinity},stats,params))
  await assert.rejects(openAIRecap(item,stats,{...params,userId:null}))
  await assert.rejects(openAIRecap(item,stats,{...params,userId:crypto.randomUUID()}))
  globalThis.location=new URL('http://app.example.test')
  await assert.rejects(openAIRecap(item,stats,params))
  assert.equal(fetch.mock.callCount(),0)
})

test('reject altered comparisons and errors without exposing their body',async t=>{
  const {fetch,params}=fixture(t)
  fetch.mock.mockImplementationOnce(async()=>Response.json({summary:summary.replace('longer','shorter')}))
  await assert.rejects(openAIRecap(item,stats,params),/Invalid recap/)
  fetch.mock.mockImplementationOnce(async()=>new Response('private',{status:429}))
  await assert.rejects(openAIRecap(item,stats,params),err=>err.status===429&&!err.message.includes('private'))
})
