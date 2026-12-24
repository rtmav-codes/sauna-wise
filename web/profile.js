import './profile.css'
import {modes,clock} from './model.js'

const audiences = {private:'Private', followers:'Followers', public:'Public'}
const escape = value => String(value ?? '').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')
const validPhoto = src => /^data:image\/(jpeg|png|webp);base64,[a-z0-9+/=]+$/i.test(src)
const privacyNote = 'Profile visibility includes venue presets. New posts default to Followers for a followers-only profile and Public for all other profiles.'

function portrait(data) {
  const initials = (data.name || data.username || 'SW').trim().split(/\s+/).slice(0,2).map(word=>Array.from(word)[0]).join('')
  return `<div class="sw-portrait">${validPhoto(data.avatar) ? `<img alt="" src="${data.avatar}">` : escape(initials.toUpperCase())}</div>`
}

function identity(data) {
  return `<div class="sw-identity">${portrait(data)}<div>
    <h2>${escape(data.name || data.username || 'SaunaWise member')}</h2>
    ${data.username ? `<span>@${escape(data.username)}</span>` : ''}
    </div></div>${data.bio ? `<p class="sw-bio">${escape(data.bio)}</p>` : ''}`
}

function modal(title, content) {
  const dialog = document.createElement('dialog')
  dialog.className = 'sw-profile'
  dialog.setAttribute('aria-label', title)
  dialog.innerHTML = `<div class="sw-bar"><h2>${title}</h2><button type="button" aria-label="Close">×</button></div>${content}
    <p role="alert"></p>`
  dialog.querySelector('button').onclick = ()=>dialog.close()
  dialog.onclose = ()=>dialog.remove()
  document.body.append(dialog)
  dialog.showModal()
  return dialog
}

// Keep the in-memory profile consistent if browser storage is full.
function persist(dialog, data, save, changes) {
  const before = {...data}
  Object.assign(data, changes)
  try {
    if(save()===false) throw Error()
    return true
  } catch {
    for (const key of Object.keys(changes)) {
      if (Object.hasOwn(before,key)) data[key] = before[key]
      else delete data[key]
    }
    dialog.querySelector('[role=alert]').textContent = 'Could not save. Check available browser storage and try again.'
    return false
  }
}

async function resize(file) {
  const image = await createImageBitmap(file)
  try {
    const canvas = document.createElement('canvas')
    canvas.width = canvas.height = 192
    const side = Math.min(image.width,image.height)
    canvas.getContext('2d').drawImage(image,(image.width-side)/2,(image.height-side)/2,side,side,0,0,192,192)
    return canvas.toDataURL('image/jpeg',.84)
  } finally {
    image.close()
  }
}

function edit(data,save,refresh) {
  let avatar = data.avatar || ''
  const dialog = modal('Edit profile', `
    <form>
      <div class="sw-photo">${portrait(data)}
        <input type="file" name="photo" accept="image/jpeg,image/png,image/webp" hidden>
        <button type="button" class="sw-pick">Choose photo</button>
        <button type="button" class="sw-remove">Remove</button>
      </div>
      <label>Display name<input name="nickname" maxlength="30" autocomplete="nickname"></label>
      <label>Username<input name="username" pattern="(?=.{3,24}$)[A-Za-z0-9_]+([.][A-Za-z0-9_]+)*" minlength="3" maxlength="24" autocapitalize="none" spellcheck="false" placeholder="Optional" aria-describedby="sw-hint"></label>
      <p id="sw-hint">Use 3–24 letters, numbers, underscores or dots without @.</p>
      <label>Bio<textarea name="bio" maxlength="160" rows="3" placeholder="What brings you here?"></textarea></label>
      <button class="sw-save">Save changes</button>
    </form>`)
  const form = dialog.querySelector('form')
  const {nickname, username, bio, photo} = form.elements
  nickname.value = data.name || ''
  username.value = data.username || ''
  bio.value = data.bio || ''
  const remove = form.querySelector('.sw-remove')
  const submit = form.querySelector('.sw-save')
  const error = dialog.querySelector('[role=alert]')
  function showPhoto(value) {
    avatar = value
    remove.hidden = !avatar
    form.querySelector('.sw-portrait').outerHTML = portrait({...data,avatar})
  }
  remove.hidden = !avatar
  remove.onclick = ()=>showPhoto('')
  form.querySelector('.sw-pick').onclick = ()=>photo.click()
  photo.onchange = async ()=>{
    const file = photo.files[0]
    if (!file) return
    photo.value = ''
    error.textContent = ''
    for (const button of form.querySelectorAll('button')) button.disabled = true
    try {
      if (!['image/jpeg','image/png','image/webp'].includes(file.type)) throw new Error()
      showPhoto(await resize(file))
    } catch {
      error.textContent = 'Choose a readable JPEG, PNG or WebP photo.'
    } finally {
      for (const button of form.querySelectorAll('button')) button.disabled = false
    }
  }
  form.onsubmit = event=>{
    event.preventDefault()
    if (submit.disabled || !persist(dialog,data,save,{name:nickname.value.trim(), username:username.value, bio:bio.value.trim(), avatar})) return
    dialog.close()
    refresh()
  }
}

function preferences(data,save,refresh,{settings,leave}) {
  const dialog = modal('Profile settings', `
    <label>Profile visibility<select>${Object.entries(audiences).map(([value,label])=>`<option value="${value}">${label}</option>`).join('')}</select></label>
    <p>${privacyNote}</p>
    <button class="sw-save">Save visibility</button>
    <button class="sw-link">Session preferences <span>›</span></button>
    <p>Name, temperature unit, favorite session and weekly goal</p>
    <button class="sw-link sw-out">Sign out</button>`)
  const select = dialog.querySelector('select')
  select.value = data.visibility
  dialog.querySelector('.sw-save').onclick = ()=>{
    if (!persist(dialog,data,save,{visibility:select.value})) return
    dialog.close()
    refresh()
  }
  dialog.querySelector('.sw-link').onclick = ()=>{dialog.close(); settings()}
  dialog.querySelector('.sw-out').onclick = ()=>{dialog.close(); leave()}
}

function preview(data) {
  const message = {
    private:'Your profile is private. Only you can see this preview.',
    followers:'Only followers can see this profile.',
    public:'Anyone can see this profile.'
  }
  const posts = (data.posts || []).filter(post=>post.visibility === 'public')
  modal('Public preview', `<p>${message[data.visibility]}</p>
    <div class="sw-card">${identity(data)}<p>${posts.length} public ${posts.length === 1 ? 'post' : 'posts'}</p>
      ${posts.map(post=>`<div class="sw-event"><b>${modes[post.mode]} · ${clock(post.ms)}</b><p>${escape(post.caption)}</p></div>`).join('')}</div>
    <p>${privacyNote}</p>`)
}

export function notifications(data,save) {
  const events = []
  const session = data.log?.[0]
  if (session) events.push(['Session saved',`${modes[session.mode] || 'Session'} · ${Math.round(session.ms/60000)} min`,session.date])
  if (data.posts?.length) events.push(['Shared posts',`${data.posts.length} in your feed`,data.posts[0].id])
  if (data.following?.length) events.push(['Following',data.following.map(name=>'@'+name.replace(/^@/,'')).join(', ')])
  const key = JSON.stringify([session?.date,data.log?.length,data.posts?.[0]?.id,data.posts?.length,data.following?.length,data.following?.at(-1)])
  const dialog = modal('Notifications', `
    <p>Recent activity</p>
    ${events.map(([title,detail])=>`<div class="sw-event"><b>${title}</b><p>${escape(detail)}</p></div>`).join('') || '<p>No activity yet. Log a session or follow someone to get started.</p>'}
    <button class="sw-save">Mark all as read</button>`)
  const button = dialog.querySelector('.sw-save')
  button.hidden = !events.length
  function read() {
    button.disabled = true
    button.textContent = 'All caught up'
  }
  if (data.notificationsRead === key) read()
  button.onclick = ()=>{if (persist(dialog,data,save,{notificationsRead:key})) read()}
}

export function renderProfile(root,data,save,{settings,leave,feed}) {
  if (!Object.hasOwn(audiences,data.visibility)) data.visibility = 'private'
  const refresh = ()=>renderProfile(root,data,save,{settings,leave,feed})
  const log = data.log || []
  const minutes = Math.round(log.reduce((total,item)=>total+item.ms,0)/60000)
  const stats = [[log.length,'Sessions'],[minutes,'Minutes'],[data.posts?.length || 0,'Shared'],[data.following?.length || 0,'Following']]
  root.innerHTML = `<div class="sw-profile">
    <div class="sw-bar"><h1>My profile</h1><button class="sw-settings">Settings</button></div>
    <div class="sw-card">
      <div class="sw-badge">${audiences[data.visibility]}</div>
      ${identity(data)}
      <div class="sw-actions"><button class="sw-save">Edit profile</button><button class="sw-preview">Public preview</button></div>
      <div class="sw-stats">${stats.map(([count,label])=>`<div><b>${count.toLocaleString()}</b><span>${label}</span></div>`).join('')}</div>
    </div>
    <button class="sw-link sw-open-feed">Community feed <span>→</span></button>
    <button class="sw-link sw-notices">Notifications <span>›</span></button>
    <p>${privacyNote}</p>
  </div>`
  root.querySelector('.sw-save').onclick = ()=>edit(data,save,refresh)
  root.querySelector('.sw-settings').onclick = ()=>preferences(data,save,refresh,{settings,leave})
  root.querySelector('.sw-open-feed').onclick = ()=>feed()
  root.querySelector('.sw-preview').onclick = ()=>preview(data)
  root.querySelector('.sw-notices').onclick = ()=>notifications(data,save)
}
