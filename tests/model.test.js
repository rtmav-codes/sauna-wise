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
