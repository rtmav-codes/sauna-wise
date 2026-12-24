import {el} from './elements.js'
import {clock, modes} from './model.js'

// The private journal syncs manual averages, not HealthKit samples. Compare
// like entries across sessions without implying a trace within this workout.
function manualComparison(root, item, log) {
  const valid = value => Number.isInteger(value) && value >= 30 && value <= 240
  if (item.heartRate?.averageBPM || !valid(item.manual_avg_bpm)) return
  const prior = log.filter(row => row.mode === item.mode && row.date < item.date && valid(row.manual_avg_bpm))
  if (!prior.length) return
  const current = item.manual_avg_bpm
  const mean = Math.round(prior.reduce((total,row) => total + row.manual_avg_bpm,0) / prior.length)
  function bar(label, bpm) {
    const fill = el('div')
    fill.style.width = 100*bpm/Math.max(current,mean)+'%'
    return el('div','manualRate',el('div','row',el('span','',label),el('b','',bpm+' bpm')),el('div','track',fill))
  }
  root.append(el('b','','Average heart rate'),el('p','','Manual entries · '+modes[item.mode]),
    bar('This session',current),bar(prior.length === 1 ? 'Previous session' : 'Average of '+prior.length+' earlier sessions',mean))
  root.hidden = false
}

// Only draw supplied [elapsed seconds, BPM] measurements. A synced manual
// average or a temporary zone reading is never a series.
export function renderHeartChart(root, item, log = []) {
  root.replaceChildren()
  root.hidden = true
  const series = item.heartRate?.series
  if (!series?.length) return manualComparison(root,item,log)
  const duration = item.ms/1000
  if (!Array.isArray(series) || series.length > 48 || !Number.isFinite(duration) || duration <= 0) return
  for (const [i,point] of series.entries()) {
    if (!Array.isArray(point) || point.length !== 2 || !point.every(Number.isFinite)) return
    const [time,bpm] = point
    if (time < 0 || time > duration || (i && time < series[i-1][0]) || bpm < 20 || bpm > 250) return
  }
  const rates = series.map(point=>point[1])
  const low = Math.min(...rates), high = Math.max(...rates)
  const range = low === high ? low+' bpm' : low+'–'+high+' bpm'
  const chart = document.createElementNS('http://www.w3.org/2000/svg','svg')
  chart.setAttribute('viewBox','0 0 400 106')
  chart.setAttribute('role','img')
  chart.setAttribute('aria-label','Heart rate over time, '+range)
  const line = document.createElementNS(chart.namespaceURI,'path')
  chart.append(line)
  const path = series.map(([time,bpm],i) => {
    const x = 3+394*time/duration
    const y = low === high ? 53 : 103-100*(bpm-low)/(high-low)
    const point = document.createElementNS(chart.namespaceURI,'circle')
    point.setAttribute('cx',x)
    point.setAttribute('cy',y)
    point.setAttribute('r',2.8)
    chart.append(point)
    return (i && time-series[i-1][0] <= 15 ? 'L' : 'M')+x+' '+y
  })
  line.setAttribute('d',path.join(' '))
  root.append(el('div','row',el('b','','Heart rate'),el('span','',range)),chart,
    el('div','row',el('span','','00:00'),el('span','',clock(item.ms))))
  root.hidden = false
}
