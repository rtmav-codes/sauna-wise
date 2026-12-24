import test from 'node:test'
import assert from 'node:assert/strict'
import {createCloud} from '../web/cloud.js'
import {workoutFeed, workoutPostID} from '../web/model.js'

const workout = {date: 10, mode: 1, ms: 1000, splits: [500], temps: [], notes: ''}
const post = {id: 'p', date: 10, mode: 1, ms: 1000, visibility: 'public', caption: '', photo: null}

// Deliberately expose every account so missing client-side filters are observable.
function memoryClient(seed = {}) {
  const db = structuredClone({profiles: [{id: 'a'}], workouts: [], posts: [], follows: [], ...seed})
  const calls = []
  const client = {db, calls, from}
  return client

  function from(table) {
    function query(op, values, options) {
      const filters = []
      let order
      const builder = {
        eq(key, value) { filters.push(row => row[key] === value); return this },
        is(key, value) { return this.eq(key, value) },
        in(key, ids) { filters.push(row => ids.includes(row[key])); return run() },
        order(key, {ascending}) { order = {key, ascending}; return this },
        range(start, end) { return run(start, end) },
        maybeSingle() { return run(0, Infinity, true) },
        select() { return run() }
      }

      async function run(start = 0, end = Infinity, single = false) {
        const call = {table, op, values}
        calls.push(call)
        const error = await client.before?.(call)
        if (error) return {error}
        const rows = db[table]
        let matches = rows.filter(row => filters.every(filter => filter(row)))
        if (op === 'upsert') {
          const key = table === 'workouts' ? 'user_id,date' : 'id'
          assert.deepEqual(options, {onConflict: key, ignoreDuplicates: true})
          const exists = rows.some(row => key.split(',').every(k => row[k] === values[k]))
          matches = exists ? [] : [structuredClone(values)]
          rows.push(...matches)
        } else if (op === 'update') {
          for (const row of matches) Object.assign(row, structuredClone(values))
        } else if (op === 'delete') {
          db[table] = rows.filter(row => !matches.includes(row))
        }
        if (order) {
          const {key, ascending} = order
          matches.sort((a,b) => (a[key] > b[key] ? 1 : -1) * (ascending ? 1 : -1))
        }
        const data = single ? matches[0] ?? null : matches.slice(start, end + 1)
        return {data: structuredClone(data), error: client.after?.(call)}
      }
      return builder
    }
    return {
      select: () => query('select'),
      upsert: (row, options) => query('upsert', row, options),
      update: patch => query('update', patch),
      delete: () => query('delete')
    }
  }
}

test('offline and signed-out clouds preserve local data without querying', async () => {
  const client = memoryClient()
  for (const cloud of [createCloud(null, 'a'), createCloud(client, null)]) {
    const local = {log: [workout]}
    assert.equal(await cloud.load(local), local)
    cloud.save(local)
    await cloud.flush()
  }
  assert.deepEqual(client.calls, [])
})

test('a new account keeps device settings and discards guest and other account records', async () => {
  const client = memoryClient({
    profiles: [{id: 'b', username: 'bob'}],
    workouts: [{...workout, user_id: 'b'}], posts: [{...post, user_id: 'b'}],
    follows: [{user_id: 'b', target_id: 'b'}]
  })
  const cloud = createCloud(client, 'a')
  const local = {name: 'guest', mode: 3, rounds: 4, log: [workout], posts: [post], following: ['bob']}
  cloud.save(local)
  const data = await cloud.load(local)
  assert.equal(data.mode, 3)
  assert.equal(data.rounds, 4)
  assert.equal(data.name, '')
  assert.equal(data.visibility, 'private')
  assert.deepEqual([data.log, data.posts, data.following], [[], [], []])
  cloud.save({...data, log: client.db.workouts, posts: client.db.posts})
  await cloud.flush()
  assert.deepEqual(client.calls.filter(c => c.op !== 'select').map(c => c.table), ['profiles'])
  assert.equal(client.db.profiles[1].id, 'a')
})

test('saved workouts sync to the private feed and appear publicly only after sharing', async () => {
  const client = memoryClient()
  const cloud = createCloud(client, 'a')
  const data = await cloud.load()
  assert.deepEqual(workoutFeed(data), [])
  data.log.unshift({...workout, notes:'Journal only', temps:['Steam room 42°C']})
  cloud.save(data)
  await cloud.flush()
  assert.equal(client.db.workouts.length, 1)
  assert.deepEqual(client.db.posts, [])
  const fresh = await cloud.load()
  assert.deepEqual(workoutFeed(fresh).map(p => [p.date, p.visibility]), [[workout.date, 'private']])
  const hidden = await cloud.load({hiddenPostIDs:[workoutPostID(workout.date)]})
  assert.deepEqual(workoutFeed(hidden), [])
  assert.deepEqual(hidden.log, fresh.log)
  fresh.posts.push(post)
  cloud.save(fresh)
  await cloud.flush()
  assert.deepEqual(client.db.posts, [{...post, user_id:'a'}])
  assert.deepEqual(workoutFeed(await cloud.load()).map(p => p.id), [post.id])
})

test('load paginates, sorts posts by date, resolves follows and establishes a clean snapshot', async () => {
  const people = Array.from({length: 81}, (_, i) => ({id: 'b'+i, username: 'user'+i}))
  const client = memoryClient({
    profiles: [{id: 'a'}, ...people],
    follows: people.map(person => ({user_id: 'a', target_id: person.id})),
    workouts: Array.from({length: 501}, (_, date) => ({...workout, user_id: 'a', date})),
    posts: Array.from({length: 21}, (_, date) => ({...post, user_id: 'a', date, id: 'p'+(21-date)}))
  })
  const cloud = createCloud(client, 'a')
  const data = await cloud.load()
  assert.deepEqual(data.log.map(w => w.date), Array.from({length: 501}, (_, i) => 500-i))
  assert.deepEqual(data.posts.map(p => p.date), Array.from({length: 21}, (_, i) => 20-i))
  assert.deepEqual(data.following.sort(), people.map(p => p.username).sort())
  assert.ok([...data.log, ...data.posts].every(row => !('user_id' in row)))
  const count = client.calls.length
  cloud.save(structuredClone(data))
  await cloud.flush()
  assert.equal(client.calls.length, count)
})

test('save coalesces pending snapshots and deduplicates normalized keys, last value wins', async () => {
  const client = memoryClient()
  const cloud = createCloud(client, 'a')
  const data = await cloud.load()
  cloud.save({...data, name: 'superseded'})
  const last = {...workout, date: '10', ms: 1234.6, splits: [123]}
  cloud.save({...data, log: [workout, last], posts: [post, {...post, caption: 'last'}]})
  last.splits.push(456)
  await cloud.flush()
  assert.deepEqual(client.db.workouts, [{...workout, user_id: 'a', ms: 1235, splits: [123]}])
  assert.deepEqual(client.db.posts, [{...post, user_id: 'a', caption: 'last'}])
  assert.deepEqual(client.calls.filter(c => c.op !== 'select').map(c => c.table), ['workouts', 'posts'])
})

test('updates scope identical workout dates by account and delete only owned posts', async () => {
  const client = memoryClient({
    workouts: ['b','a'].map(user_id => ({...workout, user_id})),
    posts: [{...post, user_id: 'a'}, {...post, id: 'other', user_id: 'b'}]
  })
  const cloud = createCloud(client, 'a')
  const data = await cloud.load()
  data.log[0].notes = 'edited'
  data.posts = []
  cloud.save(data)
  await cloud.flush()
  assert.deepEqual(client.db.workouts.map(w => w.notes), ['', 'edited'])
  assert.deepEqual(client.db.posts, [{...post, id: 'other', user_id: 'b'}])
  data.posts = [{...post, id: 'other'}]
  cloud.save(data)
  await assert.rejects(cloud.flush(), /Conflicting posts/)
})

test('concurrent flushes share a failure and retry resumes after completed rows', async () => {
  const client = memoryClient()
  const cloud = createCloud(client, 'a')
  const data = await cloud.load()
  client.before = ({table}) => table === 'posts' ? new Error('offline') : null
  cloud.save({...data, log: [workout], posts: [post]})
  await Promise.all([
    assert.rejects(cloud.flush(), /offline/),
    assert.rejects(cloud.flush(), /offline/)
  ])
  assert.equal(client.db.posts.length, 0)
  client.before = null
  await cloud.flush()
  assert.deepEqual(client.calls.filter(c => c.op === 'upsert').map(c => c.table),
    ['workouts', 'posts', 'posts'])
  assert.equal(client.db.posts.length, 1)
})

async function lostInsertResponse() {
  const client = memoryClient()
  const cloud = createCloud(client, 'a')
  const data = await cloud.load()
  client.after = ({op}) => op === 'upsert' ? new Error('lost response') : null
  cloud.save({...data, posts: [post]})
  await assert.rejects(cloud.flush(), /lost response/)
  assert.equal(client.db.posts.length, 1)
  client.after = null
  return {client, cloud, data}
}

test('retry verifies an already committed insert without duplicating it', async () => {
  const {client, cloud} = await lostInsertResponse()
  await cloud.flush()
  assert.deepEqual(client.db.posts, [{...post, user_id: 'a'}])
  assert.deepEqual(client.calls.slice(-2).map(c => c.op), ['upsert', 'select'])
})

test('removing a post after a lost insert response reconciles the committed row',
  async () => {
    const {client, cloud, data} = await lostInsertResponse()
    cloud.save(data)
    await cloud.flush()
    assert.deepEqual(client.db.posts, [])
  })

test('profile patch preserves unrelated changes and rejects a concurrent same-field edit', async () => {
  const client = memoryClient({profiles: [{id: 'a', name: 'Alice', bio: '', goal: null}]})
  const cloud = createCloud(client, 'a')
  const data = await cloud.load()
  client.db.profiles[0].bio = 'remote'
  cloud.save({...data, goal: 3})
  await cloud.flush()
  assert.deepEqual(client.db.profiles[0], {id: 'a', name: 'Alice', bio: 'remote', goal: 3})
  client.before = ({op}) => {
    if (op === 'update') client.db.profiles[0].name = 'remote name'
  }
  cloud.save({...data, goal: 3, name: 'local name'})
  await assert.rejects(cloud.flush(), /Conflicting profiles/)
  assert.equal(client.db.profiles[0].name, 'remote name')
})
