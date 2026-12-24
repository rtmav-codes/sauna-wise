export function profileRow(id, data) {
  return {
    id, username: data.username || null, name: data.name ?? '',
    bio: data.bio ?? '', avatar: data.avatar ?? '',
    visibility: ['public', 'followers'].includes(data.visibility) ? data.visibility : 'private',
    unit: data.unit || null, favorite: data.favorite ?? 0, goal: data.goal ?? null,
    venue_presets: structuredClone(data.venue_presets ?? [])
  }
}

// Omitted columns on older clients should keep the server's value or default.
// Explicit nulls and zero-valued humidity readings must round-trip.
function columns(item, keys) {
  const values = {}
  for (const key of keys) {
    if (item[key] !== undefined) values[key] = structuredClone(item[key])
  }
  return values
}

export function workoutRow(user_id, item) {
  const {date, mode, ms, splits, temps, notes} = item
  return {user_id, date: Number(date), mode, ms: Math.round(ms),
    // Splits are cumulative millisecond offsets. Transition lags are seconds.
    splits: [...(splits ?? [])], temps: [...(temps ?? [])], notes: notes ?? '',
    ...columns(item, ['session_id', 'venue_name', 'humidity_pct', 'manual_avg_bpm',
      'time_cap_minutes', 'thermal_comfort', 'mood_tag', 'ending_modality', 'transition_lags'])}
}

export function postRow(user_id, item) {
  const {id, date, mode, ms, caption, visibility, photo} = item
  return {id, user_id, date: Number(date), mode, ms: Math.round(ms),
    caption: caption ?? '', visibility: visibility === 'followers' ? 'followers' : 'public', photo: photo || null,
    ...columns(item, ['workout_date', 'venue_name', 'temperature', 'humidity_pct'])}
}

function localRecord({user_id, ...record}) {
  return record
}

// Resume only explicit session saves from this account. A plain journal entry
// must never publish when opening another device or after deleting its post.
function resumeSaves(data, local, userId) {
  if (local?.pendingSaves?.userId !== userId) return
  const queued = new Set(local.pendingSaves.sessions)
  for (const item of local.log ?? []) {
    if (!item.session_id || !queued.has(item.session_id) || (item.user_id && item.user_id !== userId)) continue
    const existing = data.log.find(w=>w.session_id===item.session_id)
    let date = existing?.date ?? item.date
    if (!existing) {
      // Don't overwrite a different workout saved at the same time elsewhere.
      while (data.log.some(w=>w.date===date) || data.posts.some(p=>p.workout_date===date)) date++
      data.log.push({...item,date})
    }
    const post = local.posts?.find(p=>p.workout_date===item.date)
    if (!post || (post.user_id && post.user_id !== userId)) continue
    if (data.posts.some(p=>p.id===post.id || (p.workout_date ?? p.date)===date)) continue
    // The iPhone may have moved a session to a new primary key while offline.
    data.posts.push({...post,date:post.date===item.date ? date : post.date,workout_date:date})
  }
  data.log.sort((a,b)=>b.date-a.date)
  data.posts.sort((a,b)=>b.date-a.date)
  data.pendingSaves = local.pendingSaves
}

function equal(a, b) {
  return a === b || (Array.isArray(a) && JSON.stringify(a) === JSON.stringify(b))
}

async function result(query) {
  const {data, error} = await query
  if (error) throw error
  return data
}

export function createCloud(client, userId) {
  if (!client || !userId) {
    return {async load(local) { return local }, save() {}, async flush() {}}
  }

  const tables = {
    profiles: {key: 'id', conflict: 'id', row: profileRow},
    workouts: {key: 'date', conflict: 'user_id,date', row: workoutRow},
    posts: {key: 'id', conflict: 'id', row: postRow}
  }
  let synced, pending, writing, failure
  let revision = 0
  // Preserve inserts with missing responses until retry or explicit removal.
  const uncertainPosts = new Map()

  async function rows(table, order, columns = '*') {
    const records = []
    const size = table === 'posts' ? 20 : 500
    for (;;) {
      const page = await result(client.from(table).select(columns).eq('user_id', userId)
        .order(order, {ascending: false}).range(records.length, records.length + size - 1))
      records.push(...page)
      if (page.length < size) return records
    }
  }

  function snapshot(data) {
    const state = {}
    for (const [table, {key, row}] of Object.entries(tables)) {
      const items = table === 'profiles' ? [data] : table === 'workouts' ? data.log : data.posts
      state[table] = new Map()
      for (const item of items) {
        if (item.user_id && item.user_id !== userId) continue
        const record = row(userId, item)
        state[table].set(record[key], record)
      }
    }
    return state
  }

  async function followingNames() {
    const links = await rows('follows', 'target_id', 'target_id')
    const names = []
    for (let i = 0; i < links.length; i += 80) {
      const ids = links.slice(i, i + 80).map(link => link.target_id)
      const people = await result(client.from('profiles').select('id,username').in('id', ids))
      for (const person of people) {
        if (person.username) names.push(person.username)
      }
    }
    return names
  }

  async function ensureProfile() {
    const read = () => result(client.from('profiles').select('*').eq('id', userId).maybeSingle())
    const existing = await read()
    if (existing) return existing
    // A concurrent first sign-in may already have created and edited the row.
    const [created] = await result(client.from('profiles')
      .upsert({id:userId}, {onConflict:'id', ignoreDuplicates:true}).select('*'))
    const profile = created ?? await read()
    if (!profile) throw new Error('Unable to load your profile.')
    return profile
  }

  async function load(local = {}) {
    await flush()
    const current = ++revision
    const [profile, log, posts, following] = await Promise.all([
      ensureProfile(),
      rows('workouts', 'date'), rows('posts', 'id'), followingNames()
    ])
    // A foreground refresh can overlap a user edit. Don't replace its baseline.
    if (current !== revision) return local
    // Only device state survives hydration. Never seed a new account from guest records.
    const {id, ...settings} = profileRow(userId, profile)
    const data = {
      ...settings, run: local?.run ?? null, mode: local?.mode ?? 0, rounds: local?.rounds ?? 2,
      notificationsRead: local?.notificationsRead,
      hiddenPostIDs: local?.hiddenPostIDs ?? [],
      log: log.map(item => localRecord(workoutRow(userId, item))),
      posts: posts.map(item => localRecord(postRow(userId, item))).sort((a,b) => b.date - a.date),
      following
    }
    synced = snapshot(data)
    resumeSaves(data,local,userId)
    return data
  }

  function scoped(query, table, value) {
    if (table !== 'profiles') query = query.eq('user_id', userId)
    return query.eq(tables[table].key, value)
  }

  async function write(table, value, before, after) {
    const {key, conflict, row} = tables[table]
    const source = client.from(table)
    const conflictError = new Error('Conflicting ' + table + ' change. Reload before editing again.')
    if (!before) {
      // An insert may already have succeeded before a connection failure.
      const {data: inserted, error} = await source.upsert(after, {onConflict: conflict, ignoreDuplicates: true}).select(key)
      if (error) {
        // PostgREST can't target the partial (user_id, workout_date) index.
        // A different device may have won the race with a different post UUID.
        if (table !== 'posts' || error.code !== '23505' || after.workout_date == null) throw error
        const match = await result(source.select('*').eq('user_id',userId)
          .eq('workout_date',after.workout_date).maybeSingle())
        if (!match) throw error
        return postRow(userId, match)
      }
      if (inserted.length) return
      // An edit made while the first publish's response was in flight can
      // safely patch fields that still match the original insert.
      if (table==='posts' && uncertainPosts.get(value)!==after) before = uncertainPosts.get(value)
    }
    const current = await result(scoped(source.select('*'), table, value).maybeSingle())
    if (!current) {
      if (!after) return
      throw conflictError
    }
    const remote = row(userId, current)
    const patch = {}
    const guards = []
    for (const field of Object.keys(remote)) {
      if (after && !Object.hasOwn(after, field)) continue
      if (after && before && equal(before[field], after[field])) continue
      if (after && equal(remote[field], after[field])) continue
      if (!before || !equal(remote[field], before[field])) throw conflictError
      if (after) patch[field] = after[field]
      // Keep inline images and JSON out of PostgREST filter URLs.
      if (field !== 'photo' && field !== 'avatar' && !Array.isArray(remote[field])) guards.push(field)
    }
    if (after && !Object.keys(patch).length) return
    if (current.updated_at) {
      guards.push('updated_at')
      if (after) patch.updated_at = new Date().toISOString()
    }
    let query = scoped(after ? source.update(patch) : source.delete(), table, value)
    for (const field of guards) {
      query = current[field] == null ? query.is(field, null) : query.eq(field, current[field])
    }
    if (!(await result(query.select(key))).length) throw conflictError
  }

  async function drain() {
    while (pending) {
      const target = pending
      for(const [id,record] of uncertainPosts){
        if(target.posts.has(id))continue
        await write('posts',id,record,null)
        uncertainPosts.delete(id)
      }
      for (const table of Object.keys(tables)) {
        const known = synced[table]
        for (const [value, record] of target[table]) {
          if (pending !== target) break
          const previous = known.get(value)
          if (previous && Object.keys(record).every(field => equal(previous[field], record[field]))) continue
          if (table==='posts' && !previous && !uncertainPosts.has(value)) uncertainPosts.set(value,record)
          const existing = await write(table, value, previous, record)
          if(table === 'posts')uncertainPosts.delete(value)
          if (existing) {
            known.set(existing.id, existing)
            if (pending.posts.delete(value)) {
              pending.posts.set(existing.id, existing)
              const index = pending.journal.posts.findIndex(p=>p.id===value)
              if (index >= 0) pending.journal.posts[index] = localRecord(existing)
            }
            continue
          }
          known.set(value, record)
        }
      }
      for (const [id, record] of synced.posts) {
        if (pending !== target) break
        if (target.posts.has(id)) continue
        await write('posts', id, record, null)
        synced.posts.delete(id)
      }
      if (pending === target) pending = null
    }
  }

  function start() {
    if (!writing && pending && !failure) {
      writing = Promise.resolve().then(drain).catch(error => {
        failure = error
        return error
      }).finally(() => {
        writing = null
        if (pending && !failure) start()
      })
    }
  }

  function save(data) {
    if (!synced) return
    revision++
    pending = snapshot(data)
    pending.journal = data
    start()
  }

  async function flush() {
    do {
      start()
      const error = writing ? await writing : failure
      if (error) {
        if (failure === error) failure = null
        throw error
      }
    } while (pending)
  }

  return {load, save, flush}
}
