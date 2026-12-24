import {el, icon} from './elements.js'
import {clock, modes} from './model.js'

export const modePaths = [
  'M5 22Q9 18 5 13T5 4M12 20Q16 16 12 11T12 2M19 22Q23 18 19 13T19 4',
  'M2 8H16Q23 8 20 3Q17 1 16 4M2 12H20M2 16H13Q20 16 17 21Q14 23 13 20',
  'M12 2V22M3 7L21 17M3 17L21 7M9 4L12 7L15 4M9 20L12 17L15 20',
  'M3 12A9 9 0 0 1 20 8L20 3M20 8H15M21 12A9 9 0 0 1 4 16V21M4 16H9'
]
const dateTime = new Intl.DateTimeFormat(undefined,{dateStyle:'medium',timeStyle:'short'})

export function activityHistory(log, mode = null) {
  return log.filter(item => mode === null || item.mode === mode).sort((a,b) => b.date-a.date)
}

export function hypertrophyAlert(item) {
  return (item.mode === 2 || item.mode === 3) && item.metrics?.hypertrophyAlert === 1
}

function workoutRow(item, openRecap) {
  const name = modes[item.mode]
  const date = dateTime.format(item.date)
  const duration = clock(item.ms)
  const measured = item.heartRate?.averageBPM
  const details = [
    item.venue_name,
    ...(item.temps ?? []).filter(t=>typeof t === 'string')
      .map(t => item.mode === 3 ? t : t.replace(/^(Sauna|Steam room|Ice bath)\s+/,'')),
    measured ? measured+' bpm avg' : item.manual_avg_bpm && item.manual_avg_bpm+' bpm manual avg'
  ].filter(Boolean).join(' · ')
  const badges = []
  if (item.thermal_comfort) badges.push(el('span','comfort','Comfort '+item.thermal_comfort+'/5'))
  if (hypertrophyAlert(item)) badges.push(el('span','guardrail','Hypertrophy alert'))
  const row = el('button','viewRecap mode-'+item.mode,
    icon(modePaths[item.mode]),el('b','activityMode',name),el('time','',date),
    el('b','activityDuration',duration),icon('M9 6l6 6-6 6'))
  if (details) row.append(el('span','activityDetails',details))
  if (badges.length) row.append(el('span','activityBadges',...badges))
  row.setAttribute('aria-label',['View '+name+' recap for '+date,duration,details,
    ...badges.map(badge=>badge.textContent)].filter(Boolean).join(' · '))
  row.onclick = () => openRecap(item,row)
  return row
}

export function installActivities({filters, list, count}, openRecap) {
  let log = [], selected = null
  const chips = ['All','Sauna','Steam','Ice','Contrast'].map((label,index) => {
    const chip = el('button','',label)
    chip.onclick = () => {
      selected = index === 0 ? null : index-1
      draw()
    }
    return chip
  })
  filters.replaceChildren(...chips)

  function draw() {
    chips.forEach((chip,index) => chip.setAttribute('aria-pressed',index === (selected ?? -1)+1))
    const visible = activityHistory(log,selected)
    count.textContent = visible.length+(visible.length === 1 ? ' workout' : ' workouts')
    if (visible.length) {
      list.replaceChildren(...visible.map(item => workoutRow(item,openRecap)))
    } else {
      const title = !log.length ? 'No activities yet' : 'No '+modes[selected].toLowerCase()+' sessions'
      const hint = !log.length ? 'Save a session in Start to see it here.' : 'Choose All to see your other workouts.'
      list.replaceChildren(el('div','empty',el('h2','',title),el('p','',hint)))
    }
  }

  // Refilter refreshed account data in place. Leaving this tab resets the next visit to All.
  return {
    render(items) { log = items; draw() },
    clear() { log = []; selected = null; list.replaceChildren() }
  }
}
