import './network.css'
import {clock, modes, setWorkoutHidden} from './model.js'
import {loadFeed, setSocial, addComment, removeComment, rows} from './social.js'
import {emptyWorkoutFeed, workoutArt, workoutMeta} from './feed.js'

function el(tag, cls = '', ...children) {
  const node = document.createElement(tag)
  node.className = cls
  node.append(...children)
  return node
}

function button(label, action, cls) {
  const node = el('button', cls, label)
  node.type = 'button'
  node.onclick = action
  return node
}

function icon(path) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg','svg')
  svg.setAttribute('viewBox','0 0 24 24')
  svg.setAttribute('aria-hidden','true')
  const line = document.createElementNS(svg.namespaceURI,'path')
  line.setAttribute('d',path)
  svg.append(line)
  return svg
}

function photo(src, alt, cls) {
  const img = el('img', cls)
  img.alt = alt
  img.src = src
  return img
}

function avatar(user) {
  return user.avatar?.startsWith('data:image/') ? photo(user.avatar,'','face')
    : el('div','face',user.name.trim().split(/\s+/).slice(0,2).map(word=>word[0]).join('').toUpperCase())
}

function displayName(person) {
  return person?.name?.trim() || (person?.username ? '@'+person.username : 'Anonymous')
}

export function renderNetwork(root,data,save,client,userId,{flushCloud,refreshJournal} = {}) {
  if (!client || !userId) {
    root.replaceChildren('Sign in to see shared workouts.')
    return
  }
  const list = el('div','stream')
  const dialog = el('dialog')
  const tabs = el('div','switcher')
  const notice = el('div','note')
  notice.setAttribute('role','status')
  const refresh = button('Refresh',()=>run(async()=>{
    if (refreshJournal) await refreshJournal()
    return load()
  }),'plain')
  const manage = button('Blocked',()=>{if (!busy) showBlocked()},'plain')
  const view = el('div','sw-feed network',tabs,el('div','line updates',notice,manage,refresh),list,dialog)
  root.replaceChildren(view)
  let following = false
  let busy = false
  let posts = [], likes = [], comments = []
  let people = new Map(), follows = new Set(), blocked = new Set()
  const reported = new Set()
  const pageSize = 25
  let more = false, offset = 0

  function open(title,...nodes) {
    dialog.setAttribute('aria-label',title)
    dialog.replaceChildren(el('div','line',el('h2','',title),button('Close',()=>dialog.close())),...nodes)
    if (!dialog.open) dialog.showModal()
  }

  async function run(action) {
    if (busy) return
    busy = true
    view.setAttribute('aria-busy','true')
    dialog.querySelector('[role=alert]')?.remove()
    notice.textContent = 'Updating…'
    try {
      notice.textContent = await action() || ''
    } catch {
      notice.textContent = 'Couldn’t update the feed. Refresh to try again.'
      if (dialog.open) {
        const error = el('p','danger','Couldn’t save that change. Please try again.')
        error.setAttribute('role','alert')
        dialog.append(error)
      }
    } finally {
      busy = false
      view.removeAttribute('aria-busy')
    }
  }

  function syncFollowing() {
    // The app replaces the feed's entire container when reopening this tab.
    if (!view.isConnected) return
    data.following = [...follows].map(id=>people.get(id)?.username).filter(Boolean)
  }

  async function load(append=false) {
    if (flushCloud && !await flushCloud()) return 'Retry sync before opening the feed.'
    if (view.parentNode!==root) return
    const start = append ? offset : 0
    const page = await loadFeed(client,userId,{following,offset:start,pageSize})
    if (view.parentNode!==root) return
    const ids = new Set(page.posts.map(p=>p.id))
    if (!append) people.clear()
    for (const id of [...page.follows,...page.posts.map(p=>p.user_id),...page.comments.map(c=>c.user_id)]) {
      people.delete(id)
    }
    for (const [id,person] of page.people) people.set(id,person)
    follows = page.follows
    blocked = page.blocked
    more = page.more
    offset = start+pageSize
    posts = (append ? posts.filter(p=>!ids.has(p.id)) : []).concat(page.posts)
    likes = (append ? likes.filter(l=>!ids.has(l.post_id)) : []).concat(page.likes)
    comments = (append ? comments.filter(c=>!ids.has(c.post_id)) : []).concat(page.comments)
    syncFollowing()
    draw()
  }

  function follow(id) {
    const active = follows.has(id)
    return button(active?'Unfollow':'Follow',()=>run(async()=>{
      await setSocial(client,userId,'follows',id,!active)
      if (active) {
        follows.delete(id)
        if (people.get(id)?.visibility==='followers') people.delete(id)
      } else follows.add(id)
      syncFollowing()
      dialog.close()
      draw()
      await load()
    }),active?'':'hot')
  }

  function block(id) {
    return button('Block author',()=>run(async()=>{
      await setSocial(client,userId,'blocks',id,true)
      blocked.add(id)
      // RLS removes these posts from the next range, including on Discover.
      offset -= posts.filter(p=>p.user_id===id).length
      const linked = follows.delete(id)
      syncFollowing()
      dialog.close()
      draw()
      if (linked) {
        try {
          await setSocial(client,userId,'follows',id,false)
        } catch {
          return 'Author blocked. Couldn’t confirm removal of the follow.'
        }
      }
      return 'Author blocked.'
    }),'danger')
  }

  function showBlocked() {
    // RLS hides blocked profiles. An account identifier remains available.
    open('Blocked accounts', ...[...blocked].map(id=>el('div','line',
      el('p','note',people.has(id) ? displayName(people.get(id)) : id),
      button('Unblock',()=>run(async()=>{
        await setSocial(client,userId,'blocks',id,false)
        blocked.delete(id)
        dialog.close()
        await load()
        return 'Account unblocked.'
      })))))
  }

  function identity(id,meta='') {
    const person = people.get(id)
    const name = id===userId && !person?.name?.trim() && !person?.username ? 'You' : displayName(person)
    const face = avatar({name,avatar:person?.avatar})
    const detail = [person?.username && '@'+person.username,meta].filter(Boolean).join(' · ')
    // The profile's read-only workout list can load while Follow or Block runs.
    const node = person ? button(face,()=>{if (!busy) profile(person)},'identity') : el('div','identity',face)
    node.append(el('div','',name,el('div','note',detail)))
    return node
  }

  async function profile(person) {
    const id = person.id
    const info = el('div','line',identity(id))
    if (id!==userId) info.append(follow(id))
    const workouts = el('div')
    const title = person.visibility==='public' ? 'Public profile' :
      person.visibility==='followers' ? 'Followers-only profile' : 'Private profile'
    open(title,info,el('p','caption',person.bio || ''),el('h3','','Public workouts'),workouts)
    if (id!==userId) dialog.append(block(id))
    workouts.textContent = 'Loading workouts…'
    try {
      const shared = await rows(client.from('posts').select('mode,ms,caption,date')
        .eq('user_id',id).eq('visibility','public').order('date',{ascending:false}).order('id'))
      workouts.replaceChildren(...shared.map(p=>el('div','summary',modes[p.mode]+' · '+clock(p.ms),
        el('p','caption',p.caption || ''))))
      if (!shared.length) workouts.textContent = 'No public workouts yet.'
    } catch {
      workouts.textContent = 'Couldn’t load public workouts. Reopen this profile to retry.'
    }
  }

  function options(post) {
    if (post.user_id===userId) {
      open('Delete post?',el('p','','Your workout stays in your journal.'),button('Delete post',()=>run(async()=>{
        const index = data.posts?.findIndex(p=>p.id===post.id) ?? -1
        if (index<0) {
          open('Reload needed',el('p','','Reload the page to sync this post before deleting it.'))
          return
        }
        const undoHide = setWorkoutHidden(data,post.workout_date ?? post.date,true)
        const removed = data.posts.splice(index,1)[0]
        const next = data.posts[index]?.id
        // A pending save can outlive the dialog. Preserve edits made in the meantime.
        function restore() {
          undoHide()
          if (!removed || data.posts.some(p=>p.id===post.id)) return
          const position = data.posts.findIndex(p=>p.id===next)
          data.posts.splice(position<0 ? data.posts.length : position,0,removed)
        }
        try {
          if (await save(restore)===false) throw new Error('Save failed')
        } catch (error) {
          restore()
          throw error
        }
        posts = posts.filter(p=>p.id!==post.id)
        offset--
        dialog.close()
        draw()
        return 'Post removed.'
      }),'danger'))
      return
    }
    const report = button('Report post',()=>run(async()=>{
      await setSocial(client,userId,'reports',post.id,true)
      reported.add(post.id)
      dialog.close()
      return 'Post reported.'
    }))
    open('Post options',reported.has(post.id)?el('p','note','Already reported.'):report,block(post.user_id))
  }

  function card(post) {
    const id = post.user_id
    const mine = id===userId
    const top = el('div','line',identity(id,workoutMeta(post)))
    if (!mine) top.append(follow(id))
    const menu = button('•••',()=>options(post),'plain')
    menu.setAttribute('aria-label',mine?'Delete post':'Post options')
    top.append(menu)
    const item = el('article','mode-'+post.mode,top,workoutArt(post))
    const workout = modes[post.mode]+' · '+clock(post.ms)
    if (post.photo?.startsWith('data:image/')) item.append(photo(post.photo,'Workout photo','picture'))
    if (post.caption) item.append(el('p','caption',post.caption))

    const link = {user_id:userId,post_id:post.id}
    const mineLike = row=>row.post_id===post.id && row.user_id===userId
    const like = button('',()=>run(async()=>{
      const active = likes.some(mineLike)
      await setSocial(client,userId,'likes',post.id,!active)
      if (active) likes = likes.filter(row=>!mineLike(row))
      else likes.push(link)
      updateCounts()
    }),'plain heart')
    const replies = ()=>comments.filter(c=>c.post_id===post.id && !blocked.has(c.user_id))
    const discuss = button('',()=>{
      const thread = el('div','thread')
      function showThread() {
        thread.replaceChildren(...replies().map(c=>{
          const mine = c.user_id===userId
          const line = el('p','caption',el('b','',mine?'You ':displayName(people.get(c.user_id))+' '),c.body)
          if (mine) line.append(button('Delete comment',()=>run(async()=>{
            await removeComment(client,userId,c.id)
            comments = comments.filter(reply=>reply.id!==c.id)
            showThread()
            updateCounts()
          }),'plain danger'))
          return line
        }))
        if (!thread.childElementCount) thread.append('No comments yet.')
        thread.scrollTop = thread.scrollHeight
      }
      const input = el('input')
      input.placeholder = 'Add a comment'
      input.setAttribute('aria-label',input.placeholder)
      input.maxLength = 500
      const form = el('form','line',input,el('button','hot','Post'))
      form.onsubmit = event=>{
        event.preventDefault()
        const body = input.value.trim()
        if (!body) return
        run(async()=>{
          comments.push(await addComment(client,userId,post.id,body))
          if (input.value.trim()===body) input.value = ''
          showThread()
          updateCounts()
          input.focus()
        })
      }
      open('Comments',thread,form)
      showThread()
      input.focus()
    },'plain')
    function updateCounts() {
      const active = likes.some(mineLike)
      const count = likes.filter(l=>l.post_id===post.id && !blocked.has(l.user_id)).length
      like.replaceChildren(icon('M12 21 3 12C-3 4 7 0 12 6C17 0 27 4 21 12Z'),String(count))
      like.setAttribute('aria-pressed',active)
      like.setAttribute('aria-label',(active?'Unlike':'Like')+' · '+count)
      discuss.replaceChildren(icon('M5 18a9 9 0 1 1 4 2l-6 2Z'),String(replies().length))
      discuss.setAttribute('aria-label','Comments · '+discuss.textContent)
    }
    updateCounts()
    const share = button('Share',()=>{
      const person = people.get(id)
      const author = person?.visibility==='public' ? displayName(person) : ''
      const text = [author,workout,post.caption].filter(Boolean).join('\n')
      const preview = el('textarea')
      preview.readOnly = true
      preview.value = text
      preview.setAttribute('aria-label','Workout text')
      const status = el('p','','Copy text only · No photo or public link')
      status.setAttribute('role','status')
      open('Share workout',preview,status,button('Copy text',async()=>{
        try {
          await navigator.clipboard.writeText(text)
          status.textContent = 'Copied'
        } catch {
          preview.select()
          status.textContent = 'Text selected. Copy manually.'
        }
      },'hot'))
    },'plain')
    share.prepend(icon('M12 15V2M7 7l5-5 5 5M4 11v10h16V11'))
    item.append(el('div','actions',like,discuss,share))
    return item
  }

  function draw(loading=false) {
    tabs.replaceChildren(...['Discover','Following'].map((label,index)=>{
      const tab = button(label,()=>run(async()=>{
        if (following===Boolean(index)) return
        following = Boolean(index)
        posts = []
        more = false
        draw(true)
        tabs.children[index].focus()
        await load()
      }))
      tab.setAttribute('aria-pressed',following===Boolean(index))
      return tab
    }))
    manage.hidden = !blocked.size
    const feed = posts.filter(p=>!blocked.has(p.user_id) &&
      (!following || follows.has(p.user_id)) &&
      (p.visibility==='public' || follows.has(p.user_id) || p.user_id===userId))
    list.replaceChildren(...feed.map(card))
    if (!feed.length && !more && !loading) list.append(following
      ? el('p','note',follows.size?'No shared workouts yet.':'Follow someone in Discover to see workouts here.')
      : emptyWorkoutFeed())
    if (more) list.append(button('Load more',()=>run(()=>load(true))))
  }

  draw(true)
  return run(load)
}
