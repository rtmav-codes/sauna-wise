import './style.css'
import {renderFeed} from './feed.js'
import {renderProfile,notifications} from './profile.js'
import {compose} from './compose.js'
import {insights} from './insights.js'
import {modes,phases,elapsed,clock,week,restoreLocalFeed,postForWorkout,publishWorkout} from './model.js'
import {enter,leave,client} from './auth.js'
import {createCloud} from './cloud.js'
import {renderNetwork} from './network.js'
import {analytics,openAIRecap} from './analytics.js'
import {renderZones} from './zones.js'
import './zones.css'
// A reload reopens Home or a running timer, even if another tab was scrolled.
history.scrollRestoration='manual'
const $=id=>document.getElementById(id)
// iOS can pan the visible area independently of the page when browser
// controls or the keyboard move. Only fit the unscaled viewport.
const viewport=window.visualViewport
function fitPhoneViewport(){
  if(!viewport||viewport.scale!==1||!viewport.height)return
  const style=$('app').style
  // Let 100dvh respond immediately to rotation when the two viewports agree.
  style.setProperty('--app-top',viewport.offsetTop>0?viewport.offsetTop+'px':'')
  style.setProperty('--app-height',viewport.height===innerHeight?'':viewport.height+'px')
}
viewport?.addEventListener('resize',fitPhoneViewport)
viewport?.addEventListener('scroll',fitPhoneViewport)

const colors=['#ff7943','#ff723d','#7ec8f0','#88e9be']
const paths=['M5 22Q9 18 5 13T5 4M12 20Q16 16 12 11T12 2M19 22Q23 18 19 13T19 4','M2 8H16Q23 8 20 3Q17 1 16 4M2 12H20M2 16H13Q20 16 17 21Q14 23 13 20','M12 2V22M3 7L21 17M3 17L21 7M9 4L12 7L15 4M9 20L12 17L15 20','M3 12A9 9 0 0 1 20 8L20 3M20 8H15M21 12A9 9 0 0 1 4 16V21M4 16H9']
let data,storageKey,cloud,userId
let revision=0
async function flushCloud(){
  if(!cloud)return true
  const current=++revision
  $('syncStatus').textContent='Syncing…'
  try{
    await cloud.flush()
    if(current===revision){
      if(data.pendingSaves){
        delete data.pendingSaves
        saveLocal()
      }
      $('syncStatus').textContent='Account synced'
      $('retrySync').hidden=true
    }
    return true
  }catch(error){
    if(current===revision){
      $('syncStatus').textContent=error.code==='23505'?'Username taken. Edit your profile.':'Unsynced changes. Keep this tab open and retry.'
      $('retrySync').hidden=false
    }
    return false
  }
}
function retrySync(){
  if(!cloud)return
  // A failed publish can leave the feed waiting for its first successful sync.
  if(tab==='feed'&&!$('retrySync').hidden)return showNetwork()
  return flushCloud()
}
$('retrySync').onclick=()=>{cloud.save(data);return retrySync()}
window.addEventListener('online',retrySync)
async function signOut(){
  if(await flushCloud()||confirm('Leave without syncing your latest changes?'))await leave()
}
async function refreshJournal(){
  if(!cloud || !await flushCloud())return
  const fresh=await cloud.load(data)
  if(fresh!==data){
    Object.assign(data,fresh)
    saveLocal()
  }
}
document.addEventListener('visibilitychange',async()=>{
  if(document.hidden||!cloud||currentRecap||document.querySelector('dialog[open]'))return
  try{
    await refreshJournal()
    if(!currentRecap&&!document.querySelector('dialog[open]'))render()
  }catch{
    $('syncStatus').textContent='Couldn’t refresh your journal. Check your connection and try again.'
  }
})
function showNetwork(){
  return renderNetwork($('social'),data,saveFeedChange,client,userId,{flushCloud,refreshJournal})
}
async function saveFeedChange(restore){
  if(!saveLocal())return false
  cloud.save(data)
  if(await flushCloud())return true
  // Replace the pending deletion before reconnect can replay it. Keep other edits.
  restore()
  cloud.save(data)
  saveLocal()
  await flushCloud()
  return false
}
function saveLocal(){
  try{
    localStorage.setItem(storageKey,JSON.stringify(data))
    return true
  }catch{
    alert('Your latest changes could not be saved. Check browser storage space.')
    return false
  }
}
function save(){
  if(!saveLocal())return false
  if(cloud){
    cloud.save(data)
    void flushCloud()
  }
  return true
}
async function openJournal(id){
  if(id){
    // A signed-in journal must never use the unscoped guest cache.
    storageKey='saunawise.v1.'+id
    try{
      const remote=createCloud(client,id)
      data=await remote.load(JSON.parse(localStorage.getItem(storageKey))??{})
      userId=id
      cloud=remote
    }catch{
      $('signin').hidden=false
      $('authInfo').textContent='You’re signed in, but your journal couldn’t load. Try again or sign out.'
      $('retryAccount').hidden=false
      $('retryAccount').onclick=()=>location.replace('/')
      $('signOutAccount').hidden=false
      $('signOutAccount').onclick=leave
      return
    }
    $('sync').hidden=false
    $('composeLabel').textContent='ACCOUNT FEED'
  }else{
    storageKey='saunawise.v1'
    data=JSON.parse(localStorage.getItem(storageKey))??{mode:0,rounds:2,log:[],run:null}
    restoreLocalFeed(data)
  }
  data.posts??=[]
  data.following??=[]
  $('intro').hidden=true
  navigate(data.run?'start':'home')
  setInterval(tick,250)
  if(needsPreferences()&&!data.run)settings()
}
let tab='home', setup=false
const tabs={
  home:'M3 10 12 3 21 10V21H15V14H9V21H3Z',
  feed:'M3 4H21V16H10L5 20V16H3ZM7 8H17M7 12H13',
  insights:'M4 19V13M10 19V5M16 19V10M22 19V3',
  start:'M12 4V20M4 12H20',

}
for(const [id,path] of Object.entries(tabs)){
  const button=document.createElement('button')
  button.id=id
  button.innerHTML=`<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${path}"/></svg>${id[0].toUpperCase()+id.slice(1)}`
  button.onclick=()=>navigate(id)
  document.querySelector('nav').append(button)
}
function navigate(next,{showSetup=false}={}){
  currentRecap=null
  tab=next
  setup=showSetup
  $('recap').hidden=true
  $('app').hidden=false
  render()
  // Phone layouts scroll main independently of the header and tabs.
  document.querySelector('#app>main').scrollTop=0
  window.scrollTo(0,0)
  fitPhoneViewport()
}
$('activeRun').onclick=()=>navigate('start')
$('bell').onclick=()=>notifications(data,save)
$('profile').onclick=()=>{
  renderProfile($('account'),data,save,{
    settings:()=>{$('profileSheet').close();settings()},
    leave:signOut,
    feed:()=>{$('profileSheet').close();navigate('feed')}
  })
  $('profileSheet').showModal()
}
$('dismissProfile').onclick=()=>$('profileSheet').close()
$('profileSheet').onclose=()=>render()
$('profileSheet').onclick=e=>{
  if(e.target!==$('profileSheet'))return
  const bounds=e.target.getBoundingClientRect()
  if(e.clientX<bounds.left||e.clientX>bounds.right||e.clientY<bounds.top||e.clientY>bounds.bottom)e.target.close()
}

const saunaAdvice='Leave Apple Watch SE and standard models outside. Keep Ultra outside above 55°C (130°F) or if the temperature is unknown.'
const iceAdvice='Check the water temperature and immersion limits for your exact model before an ice bath.'
const guidance=[saunaAdvice,'Leave every Apple Watch outside the steam room, including Ultra.',iceAdvice,saunaAdvice+' '+iceAdvice]
$('return').onclick=()=>{setup=false;render();$('modes').querySelector('[aria-label="'+modes[data.mode]+'"]').focus()}
$('cancel').onclick=()=>$('warning').close()
$('confirm').onclick=()=>{
  $('warning').close()
  data.run={start:Date.now(),saved:0,splits:[]}
  navigate('start')
  $('title').focus({preventScroll:true})
}
$('waves').innerHTML=Array.from({length:45},(_,i)=>`<path d="M-5 ${70+i*5} C150 ${350-i*3} 490 ${i*8-100} 705 ${140+i*4}"/>`).join('')
$('calendar').textContent=new Date().toLocaleDateString(undefined,{weekday:'long',month:'long',day:'numeric'})
function needsPreferences(){
  return !data.goal || !data.unit
}
function settings(){
  const onboarding=needsPreferences()
  $('form').innerHTML=`<h2 tabindex="-1" autofocus>${onboarding?'Make SaunaWise yours':'Session preferences'}</h2>
  <p>${cloud?'Your journal syncs to your account. New sessions post to Feed automatically. You can choose Public or Followers when you save.':'Sessions stay in this browser. Your profile is private.'}</p>
  <label>Display name<input name="nickname" maxlength="30" placeholder="Optional"></label>
  <label>Temperature<select name="unit" required><option value="">Choose a unit</option><option value="F">Fahrenheit °F</option><option value="C">Celsius °C</option></select></label>
  <label>Which session should appear first?<select name="favorite">${modes.map((name,i)=>`<option value="${i}">${name}</option>`).join('')}</select></label>
  <label>Weekly goal in sessions<input name="goal" type="number" min="1" max="30" required></label>
  <button class="primary">Save preferences</button>
  ${onboarding?'':'<button id="closePrefs" type="button">Cancel</button>'}`
  if($('closePrefs'))$('closePrefs').onclick=()=>$('modal').close()
  $('form').elements.goal.value=data.goal??3
  $('form').elements.favorite.value=data.favorite??0
  $('form').elements.nickname.value=data.name??''
  $('form').elements.unit.value=data.unit??''
  $('form').onsubmit=e=>{
    e.preventDefault()
    const values=new FormData(e.target)
    data.name=values.get('nickname').trim()
    data.unit=values.get('unit')
    data.goal=Number(values.get('goal'))
    data.favorite=Number(values.get('favorite'))
    $('modal').close()
    if(onboarding)navigate('home')
    else render()
  }
  $('modal').showModal()
}
$('modal').oncancel=e=>{if(needsPreferences()&&!data.run)e.preventDefault()}
$('historyTab').onclick=$('all').onclick=()=>navigate('history')
function finish(manual=false){
  const r=data.run
  if(r?.start!=null){r.saved=elapsed(r);r.start=null;render()}
  const ids=[...new Set(phases(data.mode,data.rounds))]
  $('form').innerHTML=`<h2>${modes[data.mode]} · ${manual?'Log session':clock(r.saved)}</h2>
  ${manual?'<label>Minutes<input name="minutes" required type="number" min="0.1" max="1440" step="0.1"></label>':''}
  ${ids.map(i=>`<label>${modes[i]} temperature (°${data.unit})<input type="number" step="0.1" name="t${i}" placeholder="Optional"></label>`).join('')}
  <label>Notes<input name="notes" maxlength="160"></label>
  ${cloud?`<label>Post to Feed<select name="audience"><option value="public">Public</option><option value="followers">Followers</option></select></label>
  <p>Saving posts the session type, duration, date and temperature. Anyone who follows you can see followers posts. Notes stay private.</p>`:''}
  <p>Saving sends the session type, duration and previous average to generate an AI summary. Notes and temperatures stay out of the request.</p>
  <button class="primary">Save session</button> <button type="button" id="back">Back</button>`
  if(cloud)$('form').elements.audience.value=data.visibility==='followers'?'followers':'public'
  $('back').onclick=()=>$('modal').close()
  $('form').onsubmit=e=>{
    e.preventDefault()
    const v=new FormData(e.target)
    if(!manual&&r.saved<=0){alert('Resume the timer before saving.');return}
    const splits=r?[...r.splits]:[]
    if(r&&r.saved>(splits.at(-1)??0))splits.push(r.saved)
    const item={session_id:crypto.randomUUID(),date:Date.now(),mode:data.mode,
      ms:manual?Math.round(Number(v.get('minutes'))*60000):r.saved,
      splits,notes:v.get('notes'),temps:ids.filter(i=>v.get('t'+i)).map(i=>modes[i]+' '+v.get('t'+i)+'°'+data.unit)}
    if(item.mode===3 && splits.length)item.ending_modality=splits.length%2?'heat':'cold'
    // Preserve distinct sessions even when the browser clock repeats a millisecond.
    while(data.log.some(w=>w.date===item.date)||postForWorkout(data,item))item.date++
    data.log.unshift(item)
    data.run=null
    if(cloud){
      publishWorkout(data,item).visibility=v.get('audience')
      data.pendingSaves??={userId,sessions:[]}
      data.pendingSaves.sessions.push(item.session_id)
    }
    if(!save()){
      data.run=r
      data.log.shift()
      if(cloud){
        data.posts.shift()
        data.pendingSaves.sessions.pop()
        if(!data.pendingSaves.sessions.length)delete data.pendingSaves
      }
      return
    }
    setup=false
    $('modal').close()
    render()
    showRecap(data.log[0])
  }
  $('modal').showModal()
}
function tick(){
  const r=data.run
  const ms=r?elapsed(r):0
  const part=ms-(r?.splits.at(-1)??0)
  if(r&&data.mode===3){
    const values=[clock(part),String(r.splits.length+1)+' / '+phases(data.mode,data.rounds).length]
    $('metrics').querySelectorAll('b').forEach((b,i)=>{if(i<2)b.textContent=values[i]})
  }
  $('time').textContent=clock(ms)
  $('dial').style.setProperty('--progress',r?(part%60000/600)+'%':'100%')
  $('state').textContent=!r?'Ready to start':r.start==null?'Paused':data.mode===3?'Stage '+clock(part):'Elapsed time'
}
function weeklyCount(){
  const monday=new Date()
  monday.setHours(0,0,0,0)
  monday.setDate(monday.getDate()-(monday.getDay()+6)%7)
  return data.log.filter(item=>item.date>=monday).length
}
function render(){
  save()
  const {mode,run:r,log,rounds}=data
  const sequence=phases(mode,rounds), index=r?.splits.length??0
  const history=tab==='history'
  const dashboard=tab==='home'
  const showTimer=tab==='start' || dashboard&&!r
  for(const key of Object.keys(tabs)){
    const current=tab===key || history&&key==='insights'
    $(key).classList.toggle('active',current)
    if(current)$(key).setAttribute('aria-current','page')
    else $(key).removeAttribute('aria-current')
  }
  $('activeRun').hidden=!r||tab==='start'
  if(r)$('activeRun').textContent='Return to '+modes[mode].toLowerCase()+' · '+(r.start==null?'Paused':'Timer running')+' →'
  $('welcome').hidden=!dashboard||setup
  $('overview').hidden=!showTimer
  $('social').hidden=tab!=='feed'
  const profile=$('profile')
  profile.querySelector('img')?.remove()
  profile.querySelector('svg').style.display=data.avatar?'none':''
  if(data.avatar){
    const img=new Image()
    img.alt=''
    img.src=data.avatar
    profile.append(img)
  }
  $('analysis').hidden=tab!=='insights'
  $('recent').hidden=!(history || tab==='insights'||dashboard&&!setup)
  $('historyTab').hidden=setup||!!r
  $('stats').hidden=!!r||!dashboard
  $('tracking').hidden=!r
  renderZones($('zones'),{storageKey,run:r,mode})
  $('overview').classList.toggle('single',!dashboard&&!r)
  document.documentElement.style.setProperty('--accent',colors[0])
  if(tab==='feed'&&cloud)return showNetwork()
  if(tab==='feed')return renderFeed($('social'),data,save)
  if(tab==='insights')insights($('analysis'),log,colors)
  const complete=weeklyCount(), goal=data.goal??3
  $('progress').textContent=complete+' / '+goal
  $('goalRing').style.setProperty('--filled',Math.min(100,complete/goal*100)+'%')
  $('greeting').textContent=data.name?'Welcome, '+data.name:'Your weekly progress'
  $('encouragement').textContent=r?'You have a session in progress.':complete>=goal?'Weekly goal reached.':complete===0?'Choose a session to get started.':(goal-complete)+' more to reach your weekly goal.'
  const menu=!setup&&!r
  $('modes').hidden=!menu
  $('hero').hidden=menu
  if(r){
    const previous=log.find(x=>x.mode===mode)
    $('metrics').innerHTML=(mode===3?metric(0,'Stage time')+metric(2,'Stage'):'')+
      metric(0,'Last session',previous?clock(previous.ms):'—')+
      metric(2,'Weekly goal',weeklyCount()+' / '+(data.goal??3))
  }
  $('return').hidden=!!r
  $('title').textContent=menu?'Choose a session':modes[mode]
  document.documentElement.style.setProperty('--accent',colors[menu||!showTimer?0:mode])
  const descriptions=['Dry heat','Humid heat','Cold immersion','Alternate sauna and ice bath']
  $('modes').innerHTML=modes.map((name,i)=>`<button aria-label="${name}" style="--c:${colors[i]}"><svg aria-hidden="true" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" fill="none"><path d="${paths[i]}"/></svg><div>${name}<span>${descriptions[i]}</span></div><b aria-hidden="true">›</b></button>`).join('')
  Array.from($('modes').children).forEach((b,i)=>b.onclick=()=>{
    data.mode=i
    navigate('start',{showSetup:true})
    $('title').focus({preventScroll:true})
  })
  $('modes').prepend($('modes').children[data.favorite??0])
  $('phase').textContent=(modes[sequence[index]]+(mode===3?' · '+(index+1)+'/'+sequence.length:'')).toUpperCase()
  $('actions').replaceChildren()
  function action(label,fn,primary=false){
    const b=document.createElement('button')
    b.textContent=label
    if(primary)b.className='primary'
    b.onclick=()=>{fn();if(!$("modal").open&&!$("warning").open)render()}
    $('actions').append(b)
    return b
  }
  if(!r){
    if(mode===3)action(rounds+(rounds===1?' round':' rounds'),()=>data.rounds=rounds%5+1)
    action('Start timer',()=>{
      $('guidance').textContent='Only bring a wearable if its manufacturer permits these conditions. '+guidance[mode]
      $('warning').showModal()
      $('cancel').focus()
    },true)
    action('Log manually',()=>finish(true))
  }else{
    action(r.start==null?'Resume':'Pause',()=>{
      if(r.start==null)r.start=Date.now()
      else{r.saved=elapsed(r);r.start=null}
    },true)
    if(index+1<sequence.length)action('Next',()=>{
      const total=elapsed(r)
      if(total>(r.splits.at(-1)??0))r.splits.push(total)
    }).disabled=r.start==null
    action('Finish',()=>finish())
  }
  tick()
  const days=week(log)
  $('total').textContent=Math.floor(days.reduce((a,b)=>a+b,0)/60000)+' min'
  $('chart').innerHTML=days.map((n,i)=>`<div title="${clock(n)}"><i style="height:${Math.max(5,n/Math.max(...days,1)*120)}px;${n?'background:var(--accent)':''}"></i><span>${'MTWTFSS'[i]}</span></div>`).join('')
  $('count').textContent=weeklyCount()+' / '+(data.goal??3)+' sessions · Weekly goal'
  $('heading').textContent=history?'Session history':'Recent sessions'
  $('all').hidden=history
  $('log').replaceChildren()
  if(!log.length)$('log').innerHTML='<p>Your first saved session will appear here.</p>'
  for(const item of log.slice(0,history?undefined:3)){
    const row=document.createElement('div')
    row.className='row'
    row.innerHTML='<div><button class="viewRecap"></button><br><span></span></div><b></b>'
    const recap=row.querySelector('.viewRecap')
    recap.textContent=modes[item.mode]
    recap.setAttribute('aria-label','View '+modes[item.mode]+' recap for '+new Date(item.date).toLocaleString())
    recap.onclick=()=>showRecap(item)
    const stages=item.mode===3?item.splits.map((end,i)=>modes[i%2*2]+' '+clock(end-(item.splits[i-1]??0))):[]
    row.querySelector('span').textContent=[new Date(item.date).toLocaleString(),...thermalDetails(item),...stages,item.notes].filter(Boolean).join(' · ')
    row.lastChild.textContent=clock(item.ms)
    const share=document.createElement('button')
    share.textContent=postForWorkout(data,item)?'View post':'Share'
    share.onclick=()=>shareWorkout(item)
    row.append(share)
    $('log').append(row)
  }
}
const icons=[
  '<circle cx="12" cy="14" r="8"/><path d="M10 2h4M12 6V2M12 14l3-4"/>',
  '<path d="M3 12h4l3-8 4 16 3-8h4"/>',
  '<path d="M4 20v-6m8 6V4m8 16V9"/>',
  '<path d="M9 14V5a3 3 0 0 1 6 0v9a5 5 0 1 1-6 0M12 17v-7"/>'
]
function metric(icon,label,value=''){
  return `<div class="metric"><svg aria-hidden="true" viewBox="0 0 24 24">${icons[icon]}</svg><span>${label}</span><b>${value}</b></div>`
}
function shareWorkout(item){
  if(postForWorkout(data,item))navigate('feed')
  else compose(item,data,save,()=>navigate('feed'))
}
function thermalDetails(item){
  return [
    item.venue_name,...item.temps,
    item.humidity_pct!=null && item.humidity_pct+'% humidity',
    item.manual_avg_bpm && item.manual_avg_bpm+' bpm average',
    item.time_cap_minutes && item.time_cap_minutes+' min cap',
    item.thermal_comfort && 'Comfort '+item.thermal_comfort+'/5',
    item.mood_tag,
    item.ending_modality && 'Finished with '+item.ending_modality,
    item.transition_lags?.length && 'Transition times '+item.transition_lags.map(s=>s+'s').join(', ')
  ].filter(Boolean)
}
function renderSummary(text){
  const insight=$('insight')
  insight.replaceChildren()
  // Plain text only. The service puts headings on their own lines.
  for(const section of text.split(/\n{2,}/)){
    const firstBreak=section.indexOf('\n')
    const heading=firstBreak>0&&firstBreak<=72
    if(heading){
      const title=document.createElement('h2')
      title.textContent=section.slice(0,firstBreak)
      insight.append(title)
    }
    const paragraph=document.createElement('p')
    paragraph.textContent=heading?section.slice(firstBreak+1):section
    insight.append(paragraph)
  }
}

let currentRecap
function showRecap(item){
  $('shareSession').textContent=postForWorkout(data,item)?'Edit post':'Share workout'
  $('shareSession').onclick=()=>compose(item,data,save,()=>navigate('feed'))
  const stats=analytics(item,data.log)
  $('app').hidden=true
  $('recap').hidden=false
  $('result').textContent=modes[item.mode]+' complete'
  $('cards').innerHTML=metric(0,'Duration',clock(item.ms))+metric(2,'Sessions in mode',stats.count)+metric(1,'Previous average',stats.mean===null?'—':clock(stats.mean))
  $('breakdown').replaceChildren()
  for(const line of [...thermalDetails(item),...(item.mode===3?stats.stages.map(x=>x.label+' · '+clock(x.ms)):[])]){
    const el=document.createElement('div')
    el.textContent=line
    $('breakdown').append(el)
  }
  $('source').textContent='Session analysis · Calculated locally'
  $('insight').textContent=stats.facts
  const retry=$('retrySummary'), status=$('summaryStatus')
  async function load(){
    retry.hidden=true
    status.textContent='Preparing your AI summary…'
    try{
      const text=await openAIRecap(item,stats,{client,userId})
      if(currentRecap!==load)return
      $('source').textContent='✦ AI summary'
      renderSummary(text)
      status.textContent=''
    }catch(error){
      if(currentRecap!==load)return
      status.textContent=({
        401:'Sign in again to get an AI summary.',
        422:'We couldn’t verify the summary for this session. Try again.',
        429:'Wait a minute before requesting another summary.',
        503:'AI summaries aren’t configured on this server.'
      })[error.status]??'Summary unavailable. Check your connection and try again.'
      retry.hidden=false
    }
  }
  currentRecap=load
  retry.onclick=load
  void load()
  $('result').focus({preventScroll:true})
  window.scrollTo(0,0)
}
$('done').onclick=()=>{
  navigate('home')
  $('greeting').focus({preventScroll:true})
  if(needsPreferences())settings()
}
const restore=Object.keys(localStorage).some(k=>k.startsWith('saunawise.v1')&&localStorage[k].includes('"run":{'))
const delay=restore||matchMedia('(prefers-reduced-motion: reduce)').matches?0:1800
export const ready=new Promise(resolve=>setTimeout(resolve,delay)).then(()=>enter(openJournal))
