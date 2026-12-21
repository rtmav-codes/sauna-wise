import {modes,clock} from './model.js'

export function report(log,days,now=new Date()){
  const start=new Date(now)
  start.setHours(0,0,0,0)
  start.setDate(start.getDate()-days+1)
  const sessions=log.filter(x=>(!days || x.date>=start)&&x.date<=now)
  const total=sessions.reduce((sum,x)=>sum+x.ms,0)
  const active=new Set(sessions.map(x=>new Date(x.date).toDateString())).size
  const mix=modes.map((name,i)=>{
    const records=sessions.filter(x=>x.mode===i)
    return {name,count:records.length,ms:records.reduce((s,x)=>s+x.ms,0)}
  })
  return {total,active,mix,count:sessions.length,mean:sessions.length?total/sessions.length:0}
}

export function insights(root,log,colors,days=7){
  const stats=report(log,days)
  root.innerHTML=`<div class="row"><h1>Insights</h1><select aria-label="Time period">
  <option value="7">Last 7 days</option><option value="28">Last 28 days</option><option value="0">All time</option></select></div>
  <div class="numbers">${[['Sessions',stats.count],['Total time',clock(stats.total)],['Average time',clock(stats.mean)],['Active days',stats.active]].map(([name,v])=>`<article><span>${name}</span><b>${v}</b></article>`).join('')}</div>
  <article><small>TIME BY SESSION TYPE</small>
  ${stats.mix.map(({name,count,ms},i)=>`<div class="row"><b>${name}</b><span>${count} × · ${clock(ms)}</span></div>
  <div class="track"><div style="width:${stats.total?ms/stats.total*100:0}%;background:${colors[i]}"></div></div>`).join('')}
  <p>${stats.count?'Times shown in minutes and seconds. Contrast includes both stages.':'Save a session to see your activity here.'}</p></article>`
  const select=root.querySelector('select')
  select.value=days
  select.onchange=()=>insights(root,log,colors,Number(select.value))
}
