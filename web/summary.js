import {el, icon} from './elements.js'

const paths = {
  overview:'M10 4C11 10 12 11 18 12C12 13 11 14 10 20C9 14 8 13 2 12C8 11 9 10 10 4ZM19 2v6M16 5h6M19 17v4M17 19h4',
  heart:'M20.5 12.5 12 21l-8.5-8.5A5.6 5.6 0 0 1 12 5.2a5.6 5.6 0 0 1 8.5 7.3ZM6 12h3l2-4 2 8 2-4h3',
  zones:'M3 12h4v8H3ZM10 4h4v16h-4ZM17 8h4v12h-4Z',
  recovery:'M21 11.4A9 9 0 1 1 18.5 5M18.5 1v5H14M12 8v8m-4-4 4 4 4-4',
  thermal:'M9 21c-7-4-5-11 0-15 0 3 1 4 2 4 2-3 2-6 1-9 11 7 10 17 3 20 1-3 0-5-2-7-3 2-4 4-4 7Z',
  venue:'M20 10c0 6-8 12-8 12S4 16 4 10a8 8 0 1 1 16 0ZM15 10a3 3 0 1 1-6 0 3 3 0 1 1 6 0Z',
  hydration:'M12 2C10 6 5 10 5 15a7 7 0 1 0 14 0c0-5-5-9-7-13ZM9 15q0 3 3 3',
  contrast:'M3 10a9 9 0 0 1 17-2l1 1m-5 0h5V4M21 14a9 9 0 0 1-17 2l-1-1m5 0H3v5',
  respiratory:'M12 2v8l-4 4m4-4 4 4M9 6C6 6 2 15 2 19q0 3 4 2l2-1q2-1 2-3M15 6c3 0 7 9 7 13q0 3-4 2l-2-1q-2-1-2-3',
  hypertrophy:'M3 10v4M6 7v10M9 9v6m0-3h6m0-3v6M18 7v10M21 10v4',
  comfort:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM8.5 10h.1M15.5 10h.1M8 15q4 5 8 0',
  next:'M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0ZM8 12h8m-4-4 4 4-4 4'
}

// Match SummarySection's alternatives. Keep topic paths reserved for later headings.
const alternatives = [
  'M4 5h16M4 10h12M4 15h16M4 20h9', // text
  'M9 17c0-4-4-4-4-8a7 7 0 0 1 14 0c0 4-4 4-4 8ZM10 21h4', // lightbulb
  'M3 3v18h18M6 15l5-6 4 3 6-7M16 5h5v5', // trend
  'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM12 6v6l4 2', // clock
  'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM18 12a6 6 0 1 1-12 0 6 6 0 1 1 12 0ZM12 12h.1', // target
  'M12 2l3 6.5 7 1-5 5 1 7-6-3.5-6 3.5 1-7-5-5 7-1Z', // star
  'M5 22V4c5-5 9 4 15-1v11c-6 5-10-4-15 1', // flag
  'M5 21V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v16l-7-5Z', // bookmark
  'M14 2 4 14h7l-1 8 10-12h-7Z', // bolt
  'M5 18C1 6 12 7 20 3c1 11-3 20-15 15ZM3 21l11-10' // leaf
]

// Long summaries get their section number as a badge instead of repeating icons.
function numberBadge(number) {
  const digits = [
    'h5v10h-5z','m0 2.5 2.5-2.5v10m-2.5 0h5','h5v5h-5v5h5','h5v10h-5m0-5h5','v5h5m0-5v10',
    'm5 0h-5v5h5v5h-5','m5 0h-5v10h5v-5h-5','h5l-4 10','h5v10h-5zm0 5h5','m0 10h5v-10h-5v5h5'
  ]
  const label = String(number)
  const svg = icon([...label].map((digit,i)=>`M${i*9+2} 2${digits[digit]}`).join(''))
  svg.setAttribute('viewBox',`0 0 ${9*label.length} 14`)
  return svg
}

export function summaryTopic(heading) {
  const words = new Set(heading.toLowerCase().replace(/[*_`]/g,'').split(/[^\p{L}]+/u))
  const mentions = (...terms)=>terms.some(term=>words.has(term))
  if (mentions('recovery','hrr','cooldown','cool')) return 'recovery'
  if (mentions('heart','heartrate','hr','pulse','bpm')) return 'heart'
  if (mentions('zone','zones')) return 'zones'
  if (mentions('hydration','rehydration','electrolytes','electrolyte','fluid','fluids')) return 'hydration'
  if (mentions('hypertrophy','guardrail','guardrails')) return 'hypertrophy'
  if (mentions('contrast','round','rounds')) return 'contrast'
  if (mentions('respiratory','respiration','breathing','breath','breaths')) return 'respiratory'
  if (mentions('comfort','readiness')) return 'comfort'
  if (mentions('thermal')) return 'thermal'
  if (mentions('venue','environment','environmental','humidity')) return 'venue'
  if (mentions('strain','temperature','heat','cold','exposure')) return 'thermal'
  if (mentions('next','takeaway','takeaways') || (mentions('take') && mentions('away','aways'))) return 'next'
  if (mentions('overview','summary')) return 'overview'
  return 'default'
}

function markedHeading(line) {
  const hash = line.match(/^#{1,6}\s+(.+)/)
  if (!hash && !line.startsWith('**')) return
  const raw = hash ? hash[1].replace(/\s+#+$/,'') : line
  const title = raw.replace(/^[\s:]+|[\s:]+$/g,'')
  const bold = title.match(/^\*\*([^*]+)\*\*$/)
  if (bold) return bold[1].replace(/^[\s:]+|[\s:]+$/g,'')
  if (hash) return title
}

function isLabel(line) {
  return line.length <= 64 && /^\p{L}/u.test(line) && line.endsWith(':')
}

// Older cached responses have short, unmarked titles at the start of a block.
// Keep plain paragraphs, soft line breaks and grouped bullets in reading order.
export function parseSummary(text) {
  const lines = text.split(/\r\n?|\n/).map(line => line.trim())
  const headings = lines.map(markedHeading)
  const legacy = !headings.some(Boolean)
  const sections = []
  let section, block
  function begin(heading) {
    section = {heading,topic:summaryTopic(heading),blocks:[]}
    sections.push(section)
    block = null
  }
  for (const [index,line] of lines.entries()) {
    if (!line) { block = null; continue }
    const bare = legacy && !lines[index-1] && lines[index+1] && !isLabel(lines[index+1]) &&
      line.length <= 64 && /^\p{L}[\p{L}\p{N} &()/–-]*$/u.test(line)
    if (headings[index] || isLabel(line) || bare) {
      begin(headings[index] || line.replace(/[ :]+$/,''))
      continue
    }
    if (!section) begin('Overview')
    const bullet = line.match(/^[-*•]\s+(.+)/)
    if (bullet) {
      if (!block?.items) {
        block = {items:[]}
        section.blocks.push(block)
      }
      block.items.push(bullet[1])
    } else if (block?.text) {
      block.text += '\n'+line
    } else {
      block = {text:line}
      section.blocks.push(block)
    }
  }
  return sections
}

// Only these three tags are created. Links, HTML and malformed delimiters
// stay inert text even if a caller bypasses the response validator.
function inline(tag, text) {
  const node = el(tag)
  let offset = 0
  for (const match of text.matchAll(/`([^`\n]+)`|\*\*([^*\n]+)\*\*|(?<!\*)\*([^*\n]+)\*(?!\*)/g)) {
    const [,code,bold,italic] = match
    node.append(text.slice(offset,match.index),el(code ? 'code' : bold ? 'strong' : 'em','',code ?? bold ?? italic))
    offset = match.index+match[0].length
  }
  node.append(text.slice(offset))
  return node
}

export function renderSummary(root, text) {
  const used = new Set()
  let fallback = 0
  root.replaceChildren(...parseSummary(text).map(({heading,topic,blocks},index) => {
    const title = inline('h2',heading)
    const preferred = paths[topic]
    const path = preferred && !used.has(preferred) ? preferred : alternatives[fallback++]
    if (path) used.add(path)
    title.prepend(path ? icon(path) : numberBadge(index+1))
    const section = el('section','topic-'+topic,title)
    for (const block of blocks) {
      if (block.items) section.append(el('ul','',...block.items.map(item=>inline('li',item))))
      else section.append(inline('p',block.text))
    }
    return section
  }))
}
