// Supabase uses the signed-in client's token. Keep owner filters even when RLS
// narrows the same rows, especially for composite-key deletes.
async function checked(query) {
  const {data,error} = await query
  if (error) throw error
  return data
}

export async function rows(query) {
  const result = []
  for (;;) {
    const page = await checked(query.range(result.length,result.length+499))
    result.push(...page)
    if (page.length < 500) return result
  }
}

export async function loadFeed(client, userId, {following=false, offset=0, pageSize=25} = {}) {
  const [links,blocks] = await Promise.all(['follows','blocks'].map(table=>
    rows(client.from(table).select('target_id').eq('user_id',userId).order('target_id'))))
  const blocked = new Set(blocks.map(row=>row.target_id))
  const follows = new Set(links.map(row=>row.target_id).filter(id=>!blocked.has(id)))
  let query = client.from('posts')
    .select('id,user_id,date,mode,ms,caption,visibility,photo,workout_date,venue_name,temperature,humidity_pct')
    .order('date',{ascending:false}).order('id')
  if (following && follows.size) query = query.in('user_id',[...follows])
  const page = following && !follows.size ? [] : await checked(query.range(offset,offset+pageSize))
  const posts = page.slice(0,pageSize).filter(p=>!blocked.has(p.user_id) &&
    (!following || follows.has(p.user_id)) &&
    (p.visibility==='public' || follows.has(p.user_id) || p.user_id===userId))
  const ids = posts.map(p=>p.id)
  const [hearts,replies] = ids.length ? await Promise.all([
    rows(client.from('likes').select('post_id,user_id').in('post_id',ids).order('post_id').order('user_id')),
    rows(client.from('comments').select('id,post_id,user_id,body,created_at').in('post_id',ids).order('created_at').order('id'))
  ]) : [[],[]]
  const visible = row=>!blocked.has(row.user_id) && ids.includes(row.post_id)
  const likes = hearts.filter(visible)
  const comments = replies.filter(visible)
  const authors = [...new Set([...follows,...posts.map(p=>p.user_id),...comments.map(c=>c.user_id)])]
  const people = new Map()
  for (let i=0;i<authors.length;i+=80) {
    const results = await checked(client.from('profiles').select('id,username,name,bio,avatar,visibility').in('id',authors.slice(i,i+80)))
    for (const person of results) {
      if (!blocked.has(person.id) && (person.id===userId || person.visibility==='public' ||
          (person.visibility==='followers' && follows.has(person.id)))) people.set(person.id,person)
    }
  }
  return {posts,likes,comments,people,follows,blocked,more:page.length>pageSize}
}

export async function setSocial(client, userId, table, targetId, active) {
  if (!['likes','follows','blocks','reports'].includes(table)) throw new Error('Invalid interaction')
  const key = table==='likes' || table==='reports' ? 'post_id' : 'target_id'
  const link = {user_id:userId, [key]:targetId}
  const source = client.from(table)
  if (!active) return checked(source.delete().match(link))
  // These tables allow INSERT and DELETE, but do not grant UPDATE.
  const {error} = await source.insert(link)
  if (error && error.code!=='23505') throw error
}

export async function addComment(client, userId, postId, body) {
  body = body.trim()
  if (!body || [...body].length>500) throw new Error('Invalid comment')
  const comment = {id:crypto.randomUUID(), user_id:userId, post_id:postId, body}
  await checked(client.from('comments').insert(comment))
  return comment
}

export function removeComment(client, userId, commentId) {
  return checked(client.from('comments').delete().match({user_id:userId, id:commentId}))
}
