function profileRow(id, data) {
  return {
    id, username: data.username || null, name: data.name ?? '',
    bio: data.bio ?? '', avatar: data.avatar ?? '',
    visibility: ['public', 'followers'].includes(data.visibility) ? data.visibility : 'private',
    unit: data.unit || null, favorite: data.favorite ?? 0, goal: data.goal ?? null
  }
}

function workoutRow(user_id, {date, mode, ms, splits, temps, notes}) {
  return {user_id, date: Number(date), mode, ms: Math.round(ms),
    splits: [...(splits ?? [])], temps: [...(temps ?? [])], notes: notes ?? ''}
}

function postRow(user_id, {id, date, mode, ms, caption, visibility, photo}) {
  return {id, user_id, date: Number(date), mode, ms: Math.round(ms),
    caption: caption ?? '', visibility, photo: photo || null}
}

function localRecord({user_id, ...record}) {
  return record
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

  async function load(local = {}) {
    await flush()
    const [profile, log, posts, following] = await Promise.all([
      result(client.from('profiles').select('*').eq('id', userId).maybeSingle()),
      rows('workouts', 'date'), rows('posts', 'id'), followingNames()
    ])
    // Only device state survives hydration. Never seed a new account from guest records.
    const {id, ...settings} = profileRow(userId, profile ?? {})
    const data = {
      ...settings, run: local?.run ?? null, mode: local?.mode ?? 0, rounds: local?.rounds ?? 2,
      notificationsRead: local?.notificationsRead,
      hiddenPostIDs: local?.hiddenPostIDs ?? [],
      log: log.map(item => localRecord(workoutRow(userId, item))),
      posts: posts.map(item => localRecord(postRow(userId, item))).sort((a,b) => b.date - a.date),
      following
    }
    synced = snapshot(data)
    if (!profile) synced.profiles.clear()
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
      const inserted = await result(source.upsert(after, {onConflict: conflict, ignoreDuplicates: true}).select(key))
      if (inserted.length) return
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
      if (after && before && equal(before[field], after[field])) continue
      if (after && equal(remote[field], after[field])) continue
      if (!before || !equal(remote[field], before[field])) throw conflictError
      if (after) patch[field] = after[field]
      // Keep inline images and JSON out of PostgREST filter URLs.
      if (field !== 'photo' && field !== 'avatar' && !Array.isArray(remote[field])) guards.push(field)
    }
    if (after && !Object.keys(patch).length) return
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
          if(table === 'posts' && !previous)uncertainPosts.set(value,record)
          await write(table, value, previous, record)
          if(table === 'posts')uncertainPosts.delete(value)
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
    pending = snapshot(data)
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
