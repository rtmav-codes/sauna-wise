import './feed.css'
import {clock, modes, setWorkoutHidden, workoutFeed} from './model.js'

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

export function emptyWorkoutFeed() {
  return el('p','empty',el('strong','','No workouts in your feed yet.'),' Save a session to see it here.')
}

export function workoutMeta(post) {
  const date = new Date(Number(post.date)).toLocaleString(undefined,{dateStyle:'medium',timeStyle:'short'})
  const audience = {private:'Only you',followers:'Followers only',public:'Public'}
  return date+' · '+audience[post.visibility]
}

export function workoutArt(post) {
  const art = el('div','workout',el('div','',modes[post.mode]),el('div','duration',clock(post.ms)))
  const details = post.visibility==='private' ? post.temps ?? [] :
    [post.venue_name,post.temperature,post.humidity_pct!=null && post.humidity_pct+'% humidity'].filter(Boolean)
  if (details.length) art.append(el('div','',details.join(' · ')))
  return art
}

export function renderFeed(root, data, save) {
  const me = {name:data.name || 'You', username:data.username, avatar:data.avatar}
  const state = data.feed ??= {reactions:{}}
  const list = el('div','stream')
  const dialog = el('dialog')
  const notice = el('div','note')
  notice.setAttribute('role','status')
  root.replaceChildren(el('div','sw-feed',notice,list,dialog))

  function open(title, ...nodes) {
    dialog.setAttribute('aria-label',title)
    dialog.replaceChildren(el('div','line',el('h2','',title),button('Close',()=>dialog.close())),...nodes)
    if (!dialog.open) dialog.showModal()
  }

  function profile() {
    const posts = (data.posts || []).filter(p=>p.visibility==='public')
    const info = el('div','identity',avatar(me),el('div','',me.name,el('div','note',me.username?'@'+me.username:'')))
    open('Public profile',info,el('p','','Public workouts'),
      ...posts.map(p=>el('div','summary',modes[p.mode]+' · '+clock(p.ms),el('p','',p.caption || ''))))
    if (!posts.length) dialog.append('No public workouts yet.')
  }

  function card(post) {
    const key = 'own:'+post.id
    const reaction = state.reactions[key] || {liked:false,comments:[]}
    function persist() {
      state.reactions[key] = reaction
      save()
    }
    const author = button(avatar(me),profile,'identity')
    author.append(el('div','',me.name,el('div','note',workoutMeta(post))))
    const top = el('div','line',author)
    const more = button('•••',()=>{
      open('Delete post?',el('p','','Your workout stays in your journal.'),button('Delete post',async()=>{
        const posts = data.posts
        const restore = setWorkoutHidden(data,post.workout_date ?? post.date,true)
        data.posts = posts.filter(p=>p.id!==post.id)
        delete state.reactions[key]
        if (await save()===false) {
          data.posts = posts
          state.reactions[key] = reaction
          restore()
          return
        }
        dialog.close()
        notice.textContent = 'Post deleted.'
        draw()
      },'danger'))
    },'plain')
    more.setAttribute('aria-label','Delete post')
    top.append(more)

    const workout = modes[post.mode]+' · '+clock(post.ms)
    const item = el('article','mode-'+post.mode,top,workoutArt(post))
    if (post.photo?.startsWith('data:image/')) item.append(photo(post.photo,'Workout photo','picture'))
    if (post.caption) item.append(el('p','caption',post.caption))

    const like = button('',()=>{
      reaction.liked = !reaction.liked
      persist()
      updateCounts()
    },'plain heart')
    const comments = button('',()=>{
      const thread = el('div','thread')
      function showThread() {
        thread.replaceChildren(...reaction.comments.map(text=>el('p','caption',el('b','',me.name+' '),text)))
        if (!reaction.comments.length) thread.append('No comments yet.')
        thread.scrollTop = thread.scrollHeight
      }
      const input = el('input')
      input.placeholder = 'Add a comment'
      input.setAttribute('aria-label',input.placeholder)
      input.maxLength = 500
      const submit = el('button','hot','Post')
      const form = el('form','line',input,submit)
      form.onsubmit = event=>{
        event.preventDefault()
        if (!input.value.trim()) return
        reaction.comments.push(input.value.trim())
        persist()
        input.value = ''
        showThread()
        updateCounts()
        input.focus()
      }
      open('Comments',thread,form)
      showThread()
      input.focus()
    },'plain')
    function updateCounts() {
      like.replaceChildren(icon('M12 21 3 12C-3 4 7 0 12 6C17 0 27 4 21 12Z'),String(Number(reaction.liked)))
      like.setAttribute('aria-pressed',reaction.liked)
      like.setAttribute('aria-label',(reaction.liked?'Unlike':'Like')+' · '+like.textContent)
      comments.replaceChildren(icon('M5 18a9 9 0 1 1 4 2l-6 2Z'),String(reaction.comments.length))
      comments.setAttribute('aria-label','Comments · '+comments.textContent)
    }
    updateCounts()
    const share = button('Share',()=>{
      const text = [me.username && '@'+me.username,workout,post.caption].filter(Boolean).join('\n')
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
    item.append(el('div','actions',like,comments,share))
    return item
  }

  function draw() {
    list.replaceChildren(...workoutFeed(data).map(card))
    if (!list.childElementCount) list.append(emptyWorkoutFeed())
  }
  draw()
}
