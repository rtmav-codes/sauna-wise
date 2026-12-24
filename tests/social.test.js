import test from 'node:test'
import assert from 'node:assert/strict'
import {createClient} from '@supabase/supabase-js'
import {addComment, loadFeed, removeComment, setSocial} from '../web/social.js'

// Exercise the installed SDK's actual URL encoding, filters and request bodies.
function network(reply) {
  const calls = []
  const client = createClient('https://feed.invalid', 'mock', {
    accessToken:async ()=>null,
    global:{fetch:async (input,{method,body})=>{
      const url = new URL(input)
      const table = url.pathname.split('/').at(-1)
      calls.push({method, table, filters:Object.fromEntries(url.searchParams), body:body && JSON.parse(body)})
      const {data, status=200} = reply(table)
      return Response.json(data, {status})
    }}
  })
  return {client,calls}
}

test('Discover and Following request visible posts with thermal metadata, reactions and profiles', async () => {
  const shared = {id:'p', user_id:'friend', date:250, workout_date:100, visibility:'followers',
    mode:3, ms:721250, temperature:'80°C', humidity_pct:0, venue_name:'Baths'}
  const db = {
    follows:[{target_id:'friend'}, {target_id:'blocked'}], blocks:[{target_id:'blocked'}],
    posts:[shared, {id:'b',user_id:'blocked',visibility:'public'},
      {id:'c',user_id:'unknown',visibility:'followers'}, {id:'d',user_id:'unknown',visibility:'public'}],
    likes:[{user_id:'me',post_id:'p'}, {user_id:'blocked',post_id:'p'}],
    comments:[{id:'1',user_id:'friend',post_id:'p',body:'Hello'}, {id:'2',user_id:'blocked',post_id:'p',body:'Hidden'}],
    profiles:[{id:'friend', visibility:'followers', name:'Friend'}, {id:'unknown',visibility:'private'}]
  }
  const {client,calls} = network(table=>({data:db[table]}))
  const feed = await loadFeed(client,'me')
  assert.deepEqual(feed.posts, [shared, db.posts[3]])
  assert.deepEqual(feed.likes, [db.likes[0]])
  assert.deepEqual(feed.comments, [db.comments[0]])
  assert.deepEqual([...feed.people.keys()], ['friend'])
  assert.deepEqual([...feed.follows], ['friend'])
  assert.deepEqual([...feed.blocked], ['blocked'])
  const posts = calls.find(c=>c.table==='posts').filters
  assert.equal(posts.order, 'date.desc,id.asc')
  for (const column of ['workout_date','temperature','humidity_pct','venue_name']) {
    assert.ok(posts.select.split(',').includes(column))
  }
  for (const table of ['follows','blocks']) assert.equal(calls.find(c=>c.table===table).filters.user_id,'eq.me')
  for (const table of ['likes','comments']) assert.equal(calls.find(c=>c.table===table).filters.post_id,'in.(p,d)')
  const following = await loadFeed(client,'me',{following:true})
  assert.deepEqual(following.posts,[shared])
  assert.equal(calls.findLast(c=>c.table==='posts').filters.user_id,'in.(friend)')
  db.follows = []
  assert.deepEqual((await loadFeed(client,'me',{following:true})).posts,[])
  assert.equal(calls.filter(c=>c.table==='posts').length,2)
})

test('social mutations scope both keys, omit server-managed comment timestamps and propagate rejected writes', async () => {
  let response = {data:null}
  const {client,calls} = network(()=>response)
  for (const table of ['likes','follows','blocks','reports']) {
    const column = ['likes','reports'].includes(table) ? 'post_id' : 'target_id'
    await setSocial(client,'me',table,'target',true)
    assert.deepEqual(calls.at(-1),{table,method:'POST',body:{user_id:'me',[column]:'target'},filters:{}})
    await setSocial(client,'me',table,'target',false)
    assert.equal(calls.at(-1).method,'DELETE')
    assert.deepEqual(calls.at(-1).filters,{user_id:'eq.me',[column]:'eq.target'})
  }
  const comment = await addComment(client,'me','p','  Hello  ')
  assert.deepEqual(calls.at(-1).body,{user_id:'me',post_id:'p',body:'Hello',id:comment.id})
  assert.ok(comment.id)
  await removeComment(client,'me',comment.id)
  assert.deepEqual(calls.at(-1).filters,{id:'eq.'+comment.id,user_id:'eq.me'})
  assert.equal(calls.at(-1).method,'DELETE')
  const count = calls.length
  await assert.rejects(addComment(client,'me','p',' '))
  await assert.rejects(addComment(client,'me','p','x'.repeat(501)))
  assert.equal(calls.length,count)
  response = {status:409,data:{code:'23505',message:'duplicate'}}
  await setSocial(client,'me','likes','target',true)
  response = {status:403,data:{code:'42501',message:'denied'}}
  await assert.rejects(setSocial(client,'me','follows','target',true),{code:'42501'})
  await assert.rejects(removeComment(client,'me',comment.id),{code:'42501'})
})
