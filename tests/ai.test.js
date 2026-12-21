import test from 'node:test'
import assert from 'node:assert/strict'
import {analytics,summarize} from '../web/analytics.js'

const item={date:200,mode:3,ms:90000,splits:[70000,90000],notes:'private',temps:['private'],heartRate:173}
const stats=analytics(item,[item,{date:100,mode:3,ms:120000}])
const recap='Your contrast session lasted 01:30, which was 00:30 shorter than your previous average of 02:00.'

function mockAPI(t,api){
  const original=globalThis.window
  globalThis.window={LanguageModel:api}
  t.after(()=>{
    if(original===undefined)delete globalThis.window
    else globalThis.window=original
  })
}

test('only earlier sessions in this mode count and comparisons agree with both displayed clocks',()=>{
  const record={...item,ms:60001}
  const result=analytics(record,[{...item,date:201},record,{...item,date:150,mode:0},{...item,date:100,ms:59999}])
  assert.equal(result.count,2)
  assert.equal(result.mean,59999)
  assert.match(result.facts,/00:01 longer.*00:59/)
  assert.match(analytics(record,[record,{...item,date:100,ms:60999}]).facts,/matched/)
})

test('an absent API or any availability other than available skips creation',async t=>{
  assert.equal(await summarize(item,stats),undefined)
  let creates=0
  const api={create(){creates++}}
  mockAPI(t,api)
  assert.equal(await summarize(item,stats),undefined)
  for(const state of ['unavailable','downloading','downloadable','unknown',undefined]){
    api.availability=async()=>state
    assert.equal(await summarize(item,stats),undefined)
  }
  assert.equal(creates,0)
})

test('a ready model gets English timing facts only and releases its session',async t=>{
  let checked,created,prompt,signal,destroyed=0
  mockAPI(t,{
    availability:async options=>{checked=options;return 'available'},
    create:async options=>{
      created=options
      return {
        prompt:async (input,options)=>{prompt=input;signal=options.signal;return '  '+recap+'\n'},
        destroy:()=>{destroyed++}
      }
    }
  })
  assert.equal(await summarize(item,{...stats,facts:'private'}),recap)
  const english=[{type:'text',languages:['en']}]
  assert.deepEqual(checked,{expectedInputs:english,expectedOutputs:english})
  assert.ok(signal instanceof AbortSignal)
  assert.deepEqual(created,{...checked,signal})
  assert.match(prompt,/contrast session lasted 01:30.*00:30 shorter.*02:00/)
  assert.doesNotMatch(prompt,/private|173|70000|90000/)
  assert.equal(destroyed,1)
})

test('errors at every API step leave the calculated comparison in place',async t=>{
  const api={}
  mockAPI(t,api)
  const fail=()=>{throw Error('Synthetic failure')}
  let destroyed=0
  for(const step of ['availability','create','prompt','destroy']){
    api.availability=async()=>step==='availability'?fail():'available'
    api.create=async()=>step==='create'?fail():{
      prompt:async()=>step==='prompt'?fail():recap,
      destroy(){destroyed++;if(step==='destroy')fail()}
    }
    assert.equal(await summarize(item,stats),undefined,step)
  }
  assert.equal(destroyed,2)
  assert.match(stats.facts,/00:30 shorter.*02:00/)
})

test('blank, ungrounded, reversed, multiline and malformed responses fall back and release the model',async t=>{
  let destroyed=0
  const invalid=[null,{},'  ',recap.replace('contrast','sauna'),recap.replace('01:30','01:31'),
    'Your previous average of 01:30 was 00:30 shorter than your contrast session of 02:00.',
    recap.replace('00:30','00:31'),recap.replace('02:00','01:59'),recap.replace('shorter','longer'),
    recap.replace('shorter',''),recap.replace('01:30','01:30\n'),recap.replace('.',' for better health.'),
    recap+' Repeat tomorrow.',recap.replace('01:30','01:30 for 2 rounds'),recap.replace('lasted','lasted'.repeat(50))]
  const api={availability:async()=>'available'}
  mockAPI(t,api)
  for(const result of invalid){
    api.create=async()=>({prompt:async()=>result,destroy:()=>{destroyed++}})
    assert.equal(await summarize(item,stats),undefined,String(result))
  }
  assert.equal(destroyed,invalid.length)
})
