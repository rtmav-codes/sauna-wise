import test from 'node:test'
import assert from 'node:assert/strict'
import {clock,elapsed,week,phases} from '../web/model.js'
test('elapsed and paused time survive reload',()=>{
  assert.equal(clock(elapsed({start:1000,saved:60000},2000)),'01:01')
  assert.equal(elapsed({start:null,saved:3500},10000),3500)
})
test('contrast alternates',()=>assert.deepEqual(phases(3,2),[0,2,0,2]))
test('local Monday excludes Sunday',()=>{
  const date=new Date(2026,11,21)
  assert.deepEqual(week([{date,ms:3},{date:new Date(2026,11,20),ms:6}],date),[3,0,0,0,0,0,0])
})
import {analytics} from '../web/analytics.js'
test('recap compares only prior sessions of this mode and measures each split',()=>{
  const item={mode:3,ms:90000,splits:[70000,90000]}
  const result=analytics(item,[item,{mode:1,ms:2000},{mode:3,ms:120000}])
  assert.equal(result.mean,120000)
  assert.deepEqual(result.stages.map(x=>x.ms),[70000,20000])
  assert.match(result.facts,/00:30 shorter/)
  assert.equal(analytics(item,[item]).mean,null)
})
import {summarize} from '../web/analytics.js'
test('on-device recap excludes notes and destroys its model session',async()=>{
  let destroyed=false
  const item={mode:0,ms:65000,splits:[],notes:'personal information'}
  const recap='Your first recorded sauna session lasted 01:05.'
  globalThis.window=globalThis
  globalThis.LanguageModel={
    availability:async()=>'available',
    create:async()=>({
      prompt:async input=>{
        assert.doesNotMatch(input,/personal information/)
        assert.match(input,/01:05/)
        return recap
      },
      destroy:()=>{destroyed=true}
    })
  }
  try{
    assert.equal(await summarize(item,analytics(item,[item])),recap)
    assert.equal(destroyed,true)
  }finally{delete globalThis.LanguageModel;delete globalThis.window}
})
import {report} from '../web/insights.js'
test('insight windows include the first local day and partition by mode',()=>{
  const now=new Date(2026,11,21,15)
  const log=[{date:+new Date(2026,11,15),mode:1,ms:3000},{date:+new Date(2026,11,14,23),mode:2,ms:4000},{date:+now,mode:3,ms:1500}]
  const result=report(log,7,now)
  assert.equal(result.active,2)
  assert.equal(result.mean,2250)
  assert.equal(result.mix[3].ms,1500)
  assert.equal(report(log,0,now).count,3)
  assert.equal(report([],28,now).mean,0)
})
