export const modes = ['Sauna','Steam room','Ice bath','Contrast']
export function phases(mode, rounds) {
  return mode === 3 ? Array.from({length:rounds},()=>[0,2]).flat() : [mode]
}
export function elapsed(run, now = Date.now()) {
  return run.saved + (run.start == null ? 0 : Math.max(0,now-run.start))
}
export function clock(ms) {
  const s=Math.floor(ms/1000)
  return [Math.floor(s/60),s%60].map(v=>String(v).padStart(2,'0')).join(':')
}

// Legacy shares predate workout_date and used the workout time as post.date.
export function postForWorkout(data, workout) {
  return data.posts?.find(p=>Number(p.workout_date ?? p.date)===Number(workout.date))
}

export function publishWorkout(data, workout) {
  const existing = postForWorkout(data, workout)
  if (existing) return existing
  const {date, mode, ms, venue_name, humidity_pct, temps} = workout
  const temperature = workout.temperature || temps?.[0]?.replace(/^(Sauna|Steam room|Ice bath|Contrast)\s+/, '') || ''
  // Keep the public snapshot separate from notes, heart rate and check-ins.
  const post = {
    id:crypto.randomUUID(), date:Number(date), workout_date:Number(date), mode, ms:Math.round(ms),
    caption:'', photo:null, visibility:data.visibility==='followers' ? 'followers' : 'public',
    venue_name:venue_name ?? '', humidity_pct:humidity_pct ?? null, temperature:temperature.slice(0,24)
  }
  data.posts ??= []
  data.posts.unshift(post)
  return post
}

export function workoutPostID(date) {
  return 'workout:'+Number(date)
}

// The old local feed stored reactions and follows for built-in profiles.
// Keep only interactions on the user's own posts. Account follows are remote.
export function restoreLocalFeed(data) {
  data.following = []
  const workouts = new Set((data.log ?? []).map(item=>item.date))
  data.posts = (data.posts ?? []).filter(post=>post.id && workouts.has(post.workout_date ?? post.date))
  const reactions = Object.entries(data.feed?.reactions ?? {}).filter(([key])=>key.startsWith('own:'))
  data.feed = {reactions:Object.fromEntries(reactions)}
}

export function workoutFeed(data, posts = data.posts ?? [], userId) {
  const covered = new Set(data.hiddenPostIDs)
  const shared = post => post.id && Number.isFinite(Number(post.date)) && ['public','followers'].includes(post.visibility)
  // The account's own shares may be beyond the currently loaded network page.
  for (const post of data.posts ?? []) {
    if (shared(post)) covered.add(workoutPostID(post.workout_date ?? post.date))
  }
  const feed = posts.filter(shared)
  for (const post of feed) {
    if (post.user_id === userId) covered.add(workoutPostID(post.workout_date ?? post.date))
  }
  for (const {date,mode,ms,temps} of data.log ?? []) {
    const id = workoutPostID(date)
    if (covered.has(id) || !Number.isFinite(date) || !Number.isInteger(mode) || !modes[mode] ||
        !Number.isFinite(ms) || ms <= 0) continue
    covered.add(id)
    feed.push({id, date, mode, ms, temps, visibility:'private'})
  }
  return feed.sort((a,b)=>b.date-a.date)
}

export function setWorkoutHidden(data, date, hidden) {
  const before = data.hiddenPostIDs
  const id = workoutPostID(date)
  const ids = new Set(before)
  if (ids.has(id) === hidden) return () => {}
  if (hidden) ids.add(id)
  else ids.delete(id)
  data.hiddenPostIDs = [...ids]
  return () => {
    // A delayed save failure should only undo this workout's change.
    const current = new Set(data.hiddenPostIDs)
    if (hidden) current.delete(id)
    else current.add(id)
    if (before || current.size) data.hiddenPostIDs = [...current]
    else delete data.hiddenPostIDs
  }
}

export function week(log, today=new Date()) {
  return Array.from({length:7},(_,i)=>{
    const day=new Date(today)
    day.setDate(today.getDate()-((today.getDay()+6)%7)+i)
    return log.filter(x=>new Date(x.date).toDateString()===day.toDateString())
      .reduce((sum,x)=>sum+x.ms,0)
  })
}
