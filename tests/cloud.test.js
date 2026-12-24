import test from 'node:test'
import assert from 'node:assert/strict'
import {createCloud} from '../web/cloud.js'
import {publishWorkout, workoutFeed, workoutPostID} from '../web/model.js'
import {analytics} from '../web/analytics.js'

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
          if (!exists && table === 'posts' && values.workout_date != null &&
              rows.some(row => row.user_id === values.user_id && row.workout_date === values.workout_date)) {
            return {error: {code:'23505', message:'duplicate key value violates unique constraint "posts_user_workout_date"'}}
          }
          matches = exists ? [] : [structuredClone(values)]
          if (table === 'profiles' && !exists) matches[0].visibility ??= 'private'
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

test('loading an older journal never publishes it automatically', async () => {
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

const contrast = {
  session_id: '00000000-0000-4111-8111-000000000000', date: 1800000000123, mode: 3, ms: 721250,
  splits: [600125, 721250], temps: ['Sauna 80°C', 'Ice bath 9°C'], notes: 'Private',
  venue_name: 'Baths', humidity_pct: 0, manual_avg_bpm: 103, time_cap_minutes: 16,
  thermal_comfort: 4, mood_tag: 'Calm', ending_modality: 'cold', transition_lags: [17]
}

test('iPhone thermal fields, venue presets and cumulative splits survive web edits and a second login', async () => {
  const presets = [{id:crypto.randomUUID(), mode:'Sauna', name:'Baths', temperature:'80°C', humidityPct:0}]
  const linked = {...post, date:contrast.date+8000, workout_date:contrast.date, temperature:'80°C',
    venue_name:'Baths', humidity_pct:0, ms:contrast.ms, mode:3}
  const client = memoryClient({
    profiles:[{id:'a', venue_presets:presets}],
    workouts:[{...contrast,user_id:'a'}], posts:[{...linked,user_id:'a'}]
  })
  const cloud = createCloud(client,'a')
  const data = await cloud.load()
  assert.deepEqual(data.log, [contrast])
  assert.deepEqual(analytics(data.log[0], data.log).stages.map(stage=>stage.ms), [600125,121125])
  assert.deepEqual(data.posts, [linked])
  assert.deepEqual(data.venue_presets, presets)
  assert.equal(publishWorkout(data,data.log[0]).id, linked.id, 'link by workout_date even when post date differs')
  data.log[0].notes = 'Edited'
  data.posts[0].caption = 'Morning'
  data.venue_presets[0].humidityPct = 15
  cloud.save(data)
  await cloud.flush()
  const fresh = await createCloud(client,'a').load()
  assert.deepEqual(fresh.log, [{...contrast, notes:'Edited'}])
  assert.deepEqual(fresh.posts, [{...linked,caption:'Morning'}])
  assert.deepEqual(fresh.venue_presets, [{...presets[0],humidityPct:15}])
})

test('account creation precedes publication and retry after lost response leaves one post per workout', async () => {
  for (const visibility of ['private','followers','public']) {
    const client = memoryClient({profiles:[]})
    const cloud = createCloud(client, 'a')
    const data = await cloud.load()
    assert.equal(client.db.profiles[0].id, 'a')
    data.visibility = visibility
    data.log.push(structuredClone(contrast))
    const published = publishWorkout(data,data.log[0])
    assert.equal(publishWorkout(data,data.log[0]).id, published.id)
    assert.equal(data.posts.length,1)
    client.after = ({table,op})=>table === 'posts' && op === 'upsert' ? new Error('lost response') : null
    cloud.save(data)
    await assert.rejects(cloud.flush(), /lost response/)
    client.after = null
    await cloud.flush()
    const fresh = await createCloud(client,'a').load()
    assert.deepEqual(fresh.log,[contrast])
    assert.deepEqual(client.db.posts,[{
      id:published.id, user_id:'a', date:contrast.date, workout_date:contrast.date,
      mode:3, ms:contrast.ms, caption:'', photo:null, venue_name:'Baths', temperature:'80°C',
      humidity_pct:0, visibility:visibility==='followers'?'followers':'public'
    }])
    assert.deepEqual(fresh.posts.map(row=>row.id),[published.id])
    data.posts = []
    cloud.save(data)
    await cloud.flush()
    const afterDelete = await createCloud(client,'a').load()
    assert.deepEqual(afterDelete.posts,[])
    assert.deepEqual(afterDelete.log,[contrast])
  }
})

test('concurrent devices reconcile the unique workout link without overwriting an existing caption', async () => {
  const client = memoryClient({workouts:[{...contrast,user_id:'a'}]})
  const cloud = createCloud(client,'a')
  const data = await cloud.load()
  const mine = publishWorkout(data,data.log[0])
  const remote = {...mine, id:crypto.randomUUID(), caption:'From iPhone'}
  client.db.posts.push({...remote, user_id:'a'})
  cloud.save(data)
  await cloud.flush()
  assert.deepEqual(data.posts, [remote])
  cloud.save(data)
  await cloud.flush()
  assert.deepEqual(client.db.posts, [{...remote, user_id:'a'}])
})

test('restart recovers an interrupted web save for its owner only, even if the workout write succeeded', async () => {
  const client = memoryClient({workouts:[{...contrast,user_id:'a'}]})
  const cached = {log:[contrast,workout], pendingSaves:{userId:'a',sessions:[contrast.session_id]}}
  const published = publishWorkout(cached,contrast)
  const other = await createCloud(client,'b').load(cached)
  assert.deepEqual([other.posts, other.log],[[],[]])
  const cloud = createCloud(client,'a')
  const data = await cloud.load(cached)
  assert.deepEqual(data.log,[contrast])
  assert.deepEqual(data.posts,[published])
  cloud.save(data)
  await cloud.flush()
  assert.deepEqual(client.db.posts,[{...published,user_id:'a'}])
  assert.equal(client.db.workouts.length,1)
})

test('recovered publication uses the canonical date after another device moved the workout', async () => {
  const remote = {...contrast, user_id:'a', date:contrast.date+9000}
  const client = memoryClient({workouts:[remote]})
  const cached = {log:[contrast], pendingSaves:{userId:'a', sessions:[contrast.session_id]}}
  const pending = publishWorkout(cached,contrast)
  const cloud = createCloud(client,'a')
  const data = await cloud.load(cached)
  cloud.save(data)
  await cloud.flush()
  assert.deepEqual(client.db.workouts,[remote])
  assert.deepEqual(client.db.posts,[{...pending,user_id:'a',date:remote.date,workout_date:remote.date}])
})

test('caption edits after a lost publish response retry against the original post', async () => {
  const {client,cloud,data} = await lostInsertResponse()
  data.posts = [{...post,caption:'Edited while offline'}]
  cloud.save(data)
  await cloud.flush()
  assert.deepEqual(client.db.posts,[{...data.posts[0],user_id:'a'}])
})
