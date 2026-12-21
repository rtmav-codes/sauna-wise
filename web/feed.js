import './feed.css'
import {clock, modes} from './model.js'

const samples = [
  {username:'maya.moves', name:'Maya Chen', mode:0, ms:1080000, likes:24,
    caption:'Sunday miles, then the cedar room. The best part was the quiet.'},
  {username:'eli.north', name:'Eli Brooks', mode:2, ms:150000, likes:12,
    caption:'First dip at the new studio. Still thinking about that sunrise.'},
  {username:'nia.flow', name:'Nia Bell', mode:3, ms:1440000, likes:31,
    caption:'Three rounds with my sister. We finally found a time that works for both of us.'}
]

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

export function renderFeed(root, data, save) {
  const me = {name:data.name || 'You', username:data.username || 'me', avatar:data.avatar}
  const state = data.feed ??= {blocked:[], reports:[], reactions:{}}
  data.following ??= []
  const list = el('div','stream')
  const dialog = el('dialog')
  const tabs = el('div','switcher')
  const notice = el('div','note','Local only · Sample profiles and activity')
  notice.setAttribute('role','status')
  root.replaceChildren(el('div','sw-feed',tabs,notice,list,dialog))
  let following = false

  function open(title, ...nodes) {
    dialog.setAttribute('aria-label',title)
    dialog.replaceChildren(el('div','line',el('h2','',title),button('Close',()=>dialog.close())),...nodes)
    if (!dialog.open) dialog.showModal()
  }

  function commit(message) {
    save()
    dialog.close()
    draw()
    if (message) notice.textContent = message
  }

  function follow(user) {
    const id = user.username
    const active = data.following.includes(id)
    return button(active?'Unfollow':'Follow',()=>{
      data.following = active ? data.following.filter(x=>x!==id) : [...data.following,id]
      commit()
    },active?'':'hot')
  }

  function block(user) {
    return button('Block @'+user.username,()=>{
      state.blocked.push(user.username)
      data.following = data.following.filter(id=>id!==user.username)
      commit('Blocked locally · Manage blocked profiles below')
    },'danger')
  }

  function profile(user) {
    const mine = user === me
    const posts = mine ? (data.posts || []).filter(p=>p.visibility==='public') : [user]
    const info = el('div','identity',avatar(user),el('div','',user.name,el('div','note','@'+user.username)))
    if (!mine) info.append(follow(user))
    open('Public profile',info,el('p','',mine?'Public workouts':'Sample profile · Public workouts'),
      ...posts.map(p=>el('div','summary',modes[p.mode]+' · '+clock(p.ms),el('p','',p.caption || ''))))
    if (!posts.length) dialog.append('No public workouts yet.')
    if (!mine) dialog.append(block(user))
  }

  function card(post,user,key) {
    const mine = user === me
    const reaction = state.reactions[key] || {liked:false,comments:[]}
    function persist() {
      state.reactions[key] = reaction
      save()
    }
    const meta = mine ? new Date(post.date).toLocaleDateString(undefined,{month:'short',day:'numeric'})+
      (post.visibility==='followers'?' · Followers only':' · Public') : '@'+user.username+' · Sample'
    const author = button(avatar(user),()=>profile(user),'identity')
    author.append(el('div','',user.name,el('div','note',meta)))
    const top = el('div','line',author)
    if (!mine) top.append(follow(user))
    const more = button('•••',()=>{
      if (mine) {
        open('Delete post?',el('p','','Your workout stays in your journal.'),button('Delete post',()=>{
          data.posts = data.posts.filter(p=>p.id!==post.id)
          delete state.reactions[key]
          commit('Post deleted · Local only')
        },'danger'))
      } else {
        const reported = state.reports.includes(key)
        open('Post options',el('p','','Reports stay on this device. Nothing is sent.'),
          button(reported?'Undo report':'Report post',()=>{
            state.reports = reported ? state.reports.filter(x=>x!==key) : [...state.reports,key]
            commit(reported?'Local report removed':'Reported locally · Nothing sent')
          }),block(user))
      }
    },'plain')
    more.setAttribute('aria-label',mine?'Delete post':'Post options')
    top.append(more)

    const workout = modes[post.mode]+' · '+clock(post.ms)
    const art = el('div','workout',el('div','',modes[post.mode]),el('div','duration',clock(post.ms)))
    const item = el('article','mode-'+post.mode,top,art)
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
      input.placeholder = 'Add a local comment'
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
      open('Comments · Local only',thread,form)
      showThread()
      input.focus()
    },'plain')
    function updateCounts() {
      like.replaceChildren(icon('M12 21 3 12C-3 4 7 0 12 6C17 0 27 4 21 12Z'),String((post.likes||0)+Number(reaction.liked)))
      like.setAttribute('aria-pressed',reaction.liked)
      like.setAttribute('aria-label',(reaction.liked?'Unlike':'Like')+' · '+like.textContent)
      comments.replaceChildren(icon('M5 18a9 9 0 1 1 4 2l-6 2Z'),String(reaction.comments.length))
      comments.setAttribute('aria-label','Comments · '+comments.textContent)
    }
    updateCounts()
    const share = button('Share',()=>{
      const text = ['@'+user.username+(mine?'':' (sample)'),workout,post.caption].filter(Boolean).join('\n')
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
    notice.textContent = 'Local only · Sample profiles and activity'
    tabs.replaceChildren(...['Discover','Following'].map((label,index)=>{
      const tab = button(label,()=>{following = Boolean(index); draw(); tabs.children[index].focus()})
      tab.setAttribute('aria-pressed',following===Boolean(index))
      return tab
    }))
    list.replaceChildren()
    if (!following) for (const post of data.posts || []) list.append(card(post,me,'own:'+post.id))
    for (const user of samples) {
      if (state.blocked.includes(user.username) || (following && !data.following.includes(user.username))) continue
      list.append(card(user,user,'sample:'+user.username))
    }
    if (!list.childElementCount) list.append(el('p','',following?'Follow someone in Discover to see workouts here.':'No shared workouts yet.'))
    for (const id of state.blocked) list.append(button('Unblock @'+id,()=>{
      state.blocked = state.blocked.filter(x=>x!==id)
      commit()
    }))
  }
  draw()
}
