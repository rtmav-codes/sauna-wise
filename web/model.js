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
export function week(log, today=new Date()) {
  return Array.from({length:7},(_,i)=>{
    const day=new Date(today)
    day.setDate(today.getDate()-((today.getDay()+6)%7)+i)
    return log.filter(x=>new Date(x.date).toDateString()===day.toDateString())
      .reduce((sum,x)=>sum+x.ms,0)
  })
}
