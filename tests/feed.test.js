import test from 'node:test'
import assert from 'node:assert/strict'
import {workoutFeed, workoutPostID, setWorkoutHidden, restoreLocalFeed} from '../web/model.js'

const manual = {date:100, mode:1, ms:720000, temps:['Steam room 42°C'], notes:'Journal only', splits:[]}
const timed = {date:200, mode:2, ms:121000, temps:[], notes:'', splits:[121000]}

test('an empty journal, legacy sample activity and a running timer produce no feed posts', () => {
  const data = {log:[], posts:[]}
  assert.deepEqual(workoutFeed(data), [])
  data.following = ['old']
  data.feed = {blocked:['old'], reports:['sample:old'], reactions:{'sample:old':{liked:true}, 'own:1':{comments:['Hi']}}}
  data.posts.push({id:'sample:old', username:'old', mode:0, ms:60000, likes:24, visibility:'public'})
  data.run = {start:100, saved:5000, splits:[]}
  restoreLocalFeed(data)
  assert.deepEqual(data.following, [])
  assert.deepEqual(data.posts, [])
  assert.deepEqual(data.feed, {reactions:{'own:1':{comments:['Hi']}}})
  assert.deepEqual(workoutFeed(data), [])
})

test('manual and timed workouts appear once each, newest first, without publishing journal notes', () => {
  const data = {log:[manual, timed, {...manual}], posts:[]}
  const feed = workoutFeed(data)
  assert.deepEqual(feed.map(p => [p.date, p.mode, p.ms, p.visibility]), [
    [200, 2, 121000, 'private'], [100, 1, 720000, 'private']
  ])
  assert.deepEqual(feed[1].temps, manual.temps)
  assert.ok(feed.every(p => !('notes' in p)))
  assert.deepEqual(workoutFeed(JSON.parse(JSON.stringify(data))), feed)
  assert.deepEqual(data.posts, [])
})

test('a shared workout replaces only the owner’s private card, even with matching dates across accounts', () => {
  const shared = {id:'post', date:100, mode:1, ms:720000, caption:'After work', visibility:'followers'}
  const data = {log:[manual, timed], posts:[shared]}
  restoreLocalFeed(data)
  assert.deepEqual(workoutFeed(data).map(p => p.id), [workoutPostID(200), 'post'])
  const other = {...shared, user_id:'other', id:'other-post', date:200, visibility:'public'}
  const actual = workoutFeed({...data, posts:[]}, [{...shared, user_id:'me'}, other], 'me')
  assert.deepEqual(actual.map(p => p.id).sort(), ['other-post', 'post', workoutPostID(200)].sort())
  assert.equal(actual.at(-1).caption, shared.caption)
})

test('deletion survives reload while failed changes and explicit re-sharing restore the workout', () => {
  const data = {log:[manual, timed], posts:[]}
  const rollback = setWorkoutHidden(data, manual.date, true)
  assert.equal(workoutFeed(data).length, 1)
  rollback()
  assert.equal(workoutFeed(data).length, 2)
  setWorkoutHidden(data, manual.date, true)
  setWorkoutHidden(data, manual.date, true)
  const reloaded = JSON.parse(JSON.stringify(data))
  assert.deepEqual(reloaded.hiddenPostIDs, [workoutPostID(manual.date)])
  assert.deepEqual(workoutFeed(reloaded).map(p => p.date), [timed.date])
  assert.deepEqual(reloaded.log, [manual, timed])
  setWorkoutHidden(reloaded, manual.date, false)
  assert.deepEqual(workoutFeed(reloaded).map(p => p.date), [timed.date, manual.date])
})
