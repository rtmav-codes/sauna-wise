import {modes,phases,elapsed,clock,week} from './model.js'
const $=id=>document.getElementById(id)
const colors=['#ff7943','#bd9cff','#60cdff','#88e9be']
const paths=['M5 22Q9 18 5 13T5 4M12 20Q16 16 12 11T12 2M19 22Q23 18 19 13T19 4','M2 8H16Q23 8 20 3Q17 1 16 4M2 12H20M2 16H13Q20 16 17 21Q14 23 13 20','M12 2V22M3 7L21 17M3 17L21 7M9 4L12 7L15 4M9 20L12 17L15 20','M3 12A9 9 0 0 1 20 8L20 3M20 8H15M21 12A9 9 0 0 1 4 16V21M4 16H9']
const data=JSON.parse(localStorage.getItem('saunawise.v1'))??{mode:0,rounds:2,log:[],run:null}
const save=()=>localStorage.setItem('saunawise.v1',JSON.stringify(data))
let history=false, setup=false
const saunaAdvice='Leave Apple Watch SE and standard models outside. Keep Ultra outside above 55°C (130°F) or if the temperature is unknown.'
const iceAdvice='Check the water temperature and immersion limits for your exact model before an ice bath.'
const guidance=[saunaAdvice,'Leave every Apple Watch outside the steam room, including Ultra.',iceAdvice,saunaAdvice+' '+iceAdvice]
$('return').onclick=()=>{setup=false;render();$('modes').children[data.mode].focus()}
$('cancel').onclick=()=>$('warning').close()
$('confirm').onclick=()=>{
  $('warning').close()
  data.run={start:Date.now(),saved:0,splits:[]}
  setup=false
  render()
  $('title').focus()
}
$('waves').innerHTML=Array.from({length:45},(_,i)=>`<path d="M-5 ${70+i*5} C150 ${350-i*3} 490 ${i*8-100} 705 ${140+i*4}"/>`).join('')
$('today').textContent=new Date().toLocaleDateString(undefined,{weekday:'long',month:'long',day:'numeric'})
function settings(){
  $('form').innerHTML=`<h2>${data.unit?'My profile':'Welcome to SaunaWise'}</h2>
  <p>Sessions stay in this browser. Your profile is private.</p>
  <label>Display name<input name="nickname" maxlength="30" placeholder="Optional"></label>
  <label>Temperature<select name="unit" required><option value="">Choose a unit</option><option value="F">Fahrenheit °F</option><option value="C">Celsius °C</option></select></label>
  <p>Keep devices outside steam rooms and high heat. Start and finish from outside or log afterward.</p>
  <button class="primary">Save preferences</button>`
  $('form').elements.nickname.value=data.name??''
  $('form').elements.unit.value=data.unit??''
  $('form').onsubmit=e=>{
    e.preventDefault()
    const values=new FormData(e.target)
    data.name=values.get('nickname').trim()
    data.unit=values.get('unit')
    $('modal').close()
    render()
  }
  $('modal').showModal()
}
$('modal').oncancel=e=>{if(!data.unit)e.preventDefault()}
$('profile').onclick=settings
$('home').onclick=()=>{history=false;setup=false;render()}
$('historyTab').onclick=$('all').onclick=()=>{history=true;render()}
function finish(manual=false){
  const r=data.run
  if(r?.start!=null){r.saved=elapsed(r);r.start=null;render()}
  const ids=[...new Set(phases(data.mode,data.rounds))]
  $('form').innerHTML=`<h2>${modes[data.mode]} · ${manual?'Log session':clock(r.saved)}</h2>
  ${manual?'<label>Minutes<input name="minutes" required type="number" min="0.1" max="1440" step="0.1"></label>':''}
  ${ids.map(i=>`<label>${modes[i]} temperature (°${data.unit})<input type="number" step="0.1" name="t${i}" placeholder="Optional"></label>`).join('')}
  <label>Notes<input name="notes" maxlength="160"></label>
  <button class="primary">Save session</button> <button type="button" id="back">Back</button>`
  $('back').onclick=()=>$('modal').close()
  $('form').onsubmit=e=>{
    e.preventDefault()
    const v=new FormData(e.target)
    data.log.unshift({date:Date.now(),mode:data.mode,ms:manual?Number(v.get('minutes'))*60000:r.saved,
      splits:r?[...r.splits,r.saved]:[],notes:v.get('notes'),temps:ids.filter(i=>v.get('t'+i)).map(i=>modes[i]+' '+v.get('t'+i)+'°'+data.unit)})
    setup=false
    data.run=null
    $('modal').close()
    render()
  }
  $('modal').showModal()
}
function tick(){
  const r=data.run
  const ms=r?elapsed(r):0
  const part=ms-(r?.splits.at(-1)??0)
  $('time').textContent=clock(ms)
  $('dial').style.setProperty('--progress',r?(part%60000/600)+'%':'100%')
  $('state').textContent=!r?'Ready to start':r.start==null?'Paused':data.mode===3?'Stage '+clock(part):'Elapsed time'
}
function render(){
  save()
  const {mode,run:r,log,rounds}=data
  const sequence=phases(mode,rounds), index=r?.splits.length??0
  $('overview').hidden=history
  $('home').classList.toggle('active',!history)
  $('historyTab').classList.toggle('active',history)
  $('profile').textContent=data.name||'My profile'
  const menu=!setup&&!r
  $('modes').hidden=!menu
  $('hero').hidden=menu
  $('return').hidden=!!r
  $('title').textContent=menu?'Choose a session':modes[mode]
  document.documentElement.style.setProperty('--accent',colors[menu?0:mode])
  const descriptions=['Dry heat','Humid heat','Cold immersion','Alternate sauna and ice bath']
  $('modes').innerHTML=modes.map((name,i)=>`<button aria-label="${name}" style="--c:${colors[i]}"><svg aria-hidden="true" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" fill="none"><path d="${paths[i]}"/></svg><div>${name}<span>${descriptions[i]}</span></div><b aria-hidden="true">›</b></button>`).join('')
  Array.from($('modes').children).forEach((b,i)=>b.onclick=()=>{
    data.mode=i
    setup=true
    render()
    $('title').focus()
  })
  $('phase').textContent=(modes[sequence[index]]+(mode===3?' · '+(index+1)+'/'+sequence.length:'')).toUpperCase()
  $('actions').replaceChildren()
  function action(label,fn,primary=false){
    const b=document.createElement('button')
    b.textContent=label
    if(primary)b.className='primary'
    b.onclick=()=>{fn();if(!$("modal").open&&!$("warning").open)render()}
    $('actions').append(b)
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
    if(index+1<sequence.length)action('Next',()=>r.splits.push(elapsed(r)))
    action('Finish',()=>finish())
  }
  tick()
  const days=week(log)
  $('total').textContent=Math.floor(days.reduce((a,b)=>a+b,0)/60000)+' min'
  $('chart').innerHTML=days.map((n,i)=>`<div title="${clock(n)}"><i style="height:${Math.max(5,n/Math.max(...days,1)*120)}px;${n?'background:var(--accent)':''}"></i><span>${'MTWTFSS'[i]}</span></div>`).join('')
  $('count').textContent=days.filter(Boolean).length+' active days this week'
  $('heading').textContent=history?'Session history':'Recent sessions'
  $('all').hidden=history
  $('log').replaceChildren()
  if(!log.length)$('log').innerHTML='<p>Your first saved session will appear here.</p>'
  for(const item of log.slice(0,history?undefined:3)){
    const row=document.createElement('div')
    row.className='row'
    row.innerHTML='<div><b></b><br><span></span></div><b></b>'
    row.firstChild.firstChild.textContent=modes[item.mode]
    const stages=item.mode===3?item.splits.map((end,i)=>modes[i%2*2]+' '+clock(end-(item.splits[i-1]??0))):[]
    row.querySelector('span').textContent=[new Date(item.date).toLocaleString(),...item.temps,...stages,item.notes].filter(Boolean).join(' · ')
    row.lastChild.textContent=clock(item.ms)
    $('log').append(row)
  }
}
render()
setInterval(tick,250)
if(!data.unit)settings()
