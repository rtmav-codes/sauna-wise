import test from 'node:test'
import assert from 'node:assert/strict'
import {analytics,checkedSummary} from '../web/analytics.js'

const item={date:200,mode:3,ms:90000,splits:[70000,90000],notes:'private',temps:['private']}
const facts={mode:'contrast',durationSeconds:90}
const recap=`Session overview
Your contrast session lasted 01:30, which was 00:30 shorter than your previous average of 02:00.

Heart rate
You didn’t record heart rate, so the timing alone can’t tell us how your pulse changed across stages.

Next session
Record readings around the transition to compare the stages with this session.`

test('only earlier sessions in this mode count and comparisons agree with both displayed clocks',()=>{
  const record={...item,ms:60001}
  const result=analytics(record,[{...item,date:201},record,{...item,date:150,mode:0},{...item,date:100,ms:59999}])
  assert.equal(result.count,2)
  assert.equal(result.mean,59999)
  assert.match(result.facts,/00:01 longer.*00:59/)
  assert.match(analytics(record,[record,{...item,date:100,ms:60999}]).facts,/matched/)
})

test('retain long plain-text sections, line breaks and exact duration',()=>{
  const full=recap+'\n'+('Zone 2 · 30 seconds (33%).\n'.repeat(150)).trim()
  assert.equal(checkedSummary('  '+full+'\n',facts),full)
  const steam=recap.replace('contrast','Steam room').replace('01:30','103:30')
  assert.equal(checkedSummary(steam,{mode:'steam room',durationSeconds:6210}),steam)
})

test('accept clean Markdown while checking the text a reader sees after emphasis',()=>{
  const formatted=recap.replace('Session overview','## Overview').replace('contrast','**contrast**')
    .replace('01:30','**01:30**').replace('Next session\nRecord','## Next Session\n- *Record*')
  assert.equal(checkedSummary(formatted,facts),formatted)
  for(const raw of [formatted.replace('**01:30**','1**01:30**'),formatted.replace('**contrast**','**contrast**ing'),
    ...['OpenAI','Gemma','Open**AI**','Gem`ma`','core **temperature**','[link](/relative)',
      '![image][ref]','java**script**:','<svg onload="run()">','&lt;script&gt;','&#60;img&#62;'].map(value=>formatted+' '+value)]){
    assert.equal(checkedSummary(raw,facts),undefined)
  }
})

test('reject malformed, ungrounded or unsafe summaries',()=>{
  for(const raw of [null,{},42,' ',recap.replaceAll('\n',' '),'Contrast\n01:30\nSession',
    recap.replace('contrast','sauna'),recap.replace('contrast','contrasting'),
    ...['01:31','101:30','01:300','00:01:30','01:30:00'].map(t=>recap.replace('01:30',t)),
    ...['<img>','HTTPS://example.test','http:','WWW.','javascript:','data:','\t','\0','\x7f','\x80',
      '\u061c','\u200e','\u202e','\u2069','é'.repeat(6000)].map(t=>recap+' '+t+' here')]){
    assert.equal(checkedSummary(raw,facts),undefined)
  }
})
