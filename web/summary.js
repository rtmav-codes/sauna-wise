import {el, icon} from './elements.js'

const paths = {
  overview:'M10 4C11 10 12 11 18 12C12 13 11 14 10 20C9 14 8 13 2 12C8 11 9 10 10 4ZM19 2v6M16 5h6M19 17v4M17 19h4',
  heart:'M20.5 12.5 12 21l-8.5-8.5A5.6 5.6 0 0 1 12 5.2a5.6 5.6 0 0 1 8.5 7.3ZM6 12h3l2-4 2 8 2-4h3',
  recovery:'M21 11.4A9 9 0 1 1 18.5 5M18.5 1v5H14M12 8v8m-4-4 4 4 4-4',
  thermal:'M9 21c-7-4-5-11 0-15 0 3 1 4 2 4 2-3 2-6 1-9 11 7 10 17 3 20 1-3 0-5-2-7-3 2-4 4-4 7Z',
  hydration:'M12 2C10 6 5 10 5 15a7 7 0 1 0 14 0c0-5-5-9-7-13ZM9 15q0 3 3 3',
  hypertrophy:'M3 10v4M6 7v10M9 9v6m0-3h6m0-3v6M18 7v10M21 10v4',
  next:'M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0ZM8 12h8m-4-4 4 4-4 4',
  default:'M4 5h16M4 10h12M4 15h16M4 20h9'
}

export function summaryTopic(heading) {
  const title = heading.toLowerCase().replace(/[*_`]/g,'').replace(/\p{Dash_Punctuation}/gu,' ')
  if (/\b(recovery|hrr|cool|cooldown)\b/.test(title)) return 'recovery'
  if (/\b(heart|heartrate|hr|zones?|pulse|bpm)\b/.test(title)) return 'heart'
  if (/\b(hydration|rehydration|electrolytes?|fluids?)\b/.test(title)) return 'hydration'
  if (/\b(hypertrophy|guardrails?)\b/.test(title)) return 'hypertrophy'
  if (/\b(thermal|strain|venue|temperature|humidity|heat|cold)\b/.test(title)) return 'thermal'
  if (/\b(next|take ?aways?)\b/.test(title)) return 'next'
  if (/\b(overview|summary)\b/.test(title)) return 'overview'
  return 'default'
}

// Older cached responses have short, unmarked titles at the start of a block.
// Keep plain paragraphs, soft line breaks and grouped bullets in reading order.
export function parseSummary(text) {
  const lines = text.split(/\r\n?|\n/).map(line => line.trim())
  const legacy = !lines.some(line => /^#{1,6}\s+/.test(line))
  const sections = []
  let section, block
  function begin(heading) {
    section = {heading,topic:summaryTopic(heading),blocks:[]}
    sections.push(section)
    block = null
  }
  for (const [index,line] of lines.entries()) {
    if (!line) { block = null; continue }
    const marked = line.match(/^#{1,6}\s+(.+)/)
    const bare = legacy && !lines[index-1] && lines[index+1] && /^[\p{L}\p{N} &()/–-]+$/u.test(line)
    const label = line.length <= 64 && /^\p{L}/u.test(line) && (line.endsWith(':') || bare)
    if (marked || label) {
      const title = (marked?.[1].replace(/\s+#+$/,'') ?? line).replace(/^[* :]+|[* :]+$/g,'')
      if (title) { begin(title); continue }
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
  root.replaceChildren(...parseSummary(text).map(({heading,topic,blocks}) => {
    const title = inline('h2',heading)
    title.prepend(icon(paths[topic]))
    const section = el('section','topic-'+topic,title)
    for (const block of blocks) {
      if (block.items) section.append(el('ul','',...block.items.map(item=>inline('li',item))))
      else section.append(inline('p',block.text))
    }
    return section
  }))
}
