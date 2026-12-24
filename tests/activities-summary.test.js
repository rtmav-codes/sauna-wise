import test from 'node:test'
import assert from 'node:assert/strict'
import {installNavigation} from '../web/navigation.js'
import {activityHistory,installActivities} from '../web/activities.js'
import {renderHeartChart} from '../web/heart-chart.js'
import {parseSummary,renderSummary,summaryTopic} from '../web/summary.js'

// Exercise the actual rendering and click handlers without requiring a browser
// in npm test. Text stays distinct from elements, and parsing markup is forbidden.
function documentFixture(t) {
  class Element {
    constructor(tag,namespaceURI) {
      this.tag = tag
      this.namespaceURI = namespaceURI
    }
    attrs = new Map()
    style = {}
    nodes = []
    classList = {toggle:(name,active)=>{ this.className = active ? name : '' }}
    get children() { return this.nodes.filter(child=>child instanceof Element) }
    get textContent() { return this.nodes.map(node=>node.textContent ?? node).join('') }
    set textContent(value) { this.replaceChildren(value) }
    set innerHTML(value) { assert.fail('Renderer tried to parse HTML') }
    append(...items) { this.nodes.push(...items) }
    prepend(...items) { this.nodes.unshift(...items) }
    replaceChildren(...items) { this.nodes = items }
    setAttribute(key,value) { this.attrs.set(key,String(value)) }
    removeAttribute(key) { this.attrs.delete(key) }
    all(tag) {
      return [...(this.tag === tag ? [this] : []), ...this.children.flatMap(child=>child.all(tag))]
    }
  }
  const createElement = name=>new Element(name)
  const original = globalThis.document
  globalThis.document = {createElement,createElementNS:(ns,name)=>new Element(name,ns)}
  t.after(()=>{ if (original) globalThis.document = original; else delete globalThis.document })
  return createElement
}

test('five tabs and both history links select Activities independently of Insights', t=>{
  const el = documentFixture(t)
  const nav = el('nav'), links = [el('button'),el('button')]
  const select = installNavigation(nav,links,id=>select(id))
  assert.deepEqual(nav.children.map(node=>node.textContent),['Home','Feed','Start','Activities','Insights'])
  assert.equal(nav.all('svg').length,5)
  const current = ()=>nav.children.filter(node=>node.attrs.get('aria-current') === 'page').map(node=>node.id)
  for (const link of [...links,nav.children[3]]) {
    nav.children[4].onclick()
    assert.deepEqual(current(),['insights'])
    link.onclick()
    assert.deepEqual(current(),['activities'])
    assert.equal(nav.children[3].className,'active')
    assert.equal(nav.children[4].className,'')
  }
})

test('Activities uses only journal rows in newest-first order and preserves the filter on refresh', t=>{
  const el = documentFixture(t)
  const filters = el('div'), list = el('div'), count = el('span')
  const log = [
    {date:100,mode:2,ms:90000,manual_avg_bpm:82,thermal_comfort:4,metrics:{hypertrophyAlert:1}},
    {date:400,mode:1,ms:750000,temps:['Steam room 42°C'],venue_name:'<img src=x>',notes:'private'},
    {date:200,mode:3,ms:360000,temps:['Sauna 80°C','Ice bath 9°C'],heartRate:{averageBPM:99}},
    {date:300,mode:0,ms:600000}
  ]
  const original = structuredClone(log)
  assert.deepEqual(activityHistory(log).map(item=>item.date),[400,300,200,100])
  assert.deepEqual(log,original)
  const opened = []
  const activities = installActivities({filters,list,count},item=>opened.push(item))
  activities.render([])
  assert.match(list.textContent,/No activities yet/)
  activities.render(log)
  assert.deepEqual(filters.children.map(node=>node.textContent),['All','Sauna','Steam','Ice','Contrast'])
  assert.equal(count.textContent,'4 workouts')
  assert.match(list.children[0].textContent,/Steam room.*12:30.*<img src=x> · 42°C/)
  assert.equal(list.all('img').length,0)
  assert.doesNotMatch(list.textContent,/private/)
  assert.match(list.children[2].textContent,/Sauna 80°C · Ice bath 9°C · 99 bpm avg/)
  assert.match(list.children[3].textContent,/82 bpm manual avg.*Comfort 4\/5.*Hypertrophy alert/)
  assert.doesNotMatch(list.children[2].textContent,/Hypertrophy/)
  for (const [mode,chip] of filters.children.slice(1).entries()) {
    chip.onclick()
    assert.equal(chip.attrs.get('aria-pressed'),'true')
    assert.equal(list.children.length,1)
    list.children[0].onclick()
    assert.equal(opened.at(-1),log.find(workout=>workout.mode === mode))
  }
  activities.render([log[1]])
  assert.match(list.textContent,/No contrast sessions/)
  activities.clear()
  activities.render(log)
  assert.equal(filters.children[0].attrs.get('aria-pressed'),'true')
  assert.equal(list.children.length,4)
})

test('a pulse trace breaks long gaps and never turns a manual average into a series', t=>{
  const el = documentFixture(t), root = el('article')
  const item = {ms:60000,heartRate:{series:[[0,90],[10,100],[50,98]]}}
  renderHeartChart(root,item)
  assert.equal(root.hidden,false)
  assert.equal(root.all('circle').length,3)
  assert.match(root.all('path')[0].attrs.get('d'),/^M[^L]+L[^M]+M/)
  assert.match(root.textContent,/90–100 bpm/)
  for (const record of [{ms:60000,manual_avg_bpm:105},{...item,heartRate:{series:[[61,98]]}}]) {
    renderHeartChart(root,record)
    assert.equal(root.hidden,true)
    assert.equal(root.children.length,0)
  }
})

test('manual average comparison uses only earlier logged averages for the same activity', t=>{
  const root = documentFixture(t)('article')
  const item = {date:500,mode:1,manual_avg_bpm:110}
  const log = [item,{...item,date:600,manual_avg_bpm:99},{...item,date:200,mode:2},
    {...item,date:400,manual_avg_bpm:100},{...item,date:300,manual_avg_bpm:90},
    {...item,date:100,manual_avg_bpm:null}]
  renderHeartChart(root,item,log)
  assert.equal(root.hidden,false)
  assert.match(root.textContent,/Manual entries · Steam room.*This session110 bpm.*2 earlier sessions95 bpm/)
  assert.equal(root.all('svg').length,0)
  renderHeartChart(root,log[4],log)
  assert.equal(root.hidden,true)
  assert.equal(root.children.length,0)
})

test('summary topics choose distinct SVGs for new and cached section titles', t=>{
  const el = documentFixture(t), root = el('div')
  const topics = {
    overview:['Overview','Session summary'],heart:['Heart Rate & Zones','Heart-rate response','Zones and load'],
    recovery:['Recovery & Strain','Heart rate recovery','HRR','Cool-down'],thermal:['Thermal Strain','Venue'],
    hydration:['Hydration & Next Session','Electrolytes'],hypertrophy:['Hypertrophy','Guardrails'],
    next:['Next Session','Takeaways'],default:['Other observations']
  }
  for (const [topic,headings] of Object.entries(topics)) {
    for (const heading of headings) assert.equal(summaryTopic(heading),topic)
  }
  renderSummary(root,Object.values(topics).map(([heading])=>'## '+heading+'\nDetails.').join('\n'))
  assert.deepEqual(root.children.map(node=>node.className),Object.keys(topics).map(topic=>'topic-'+topic))
  const paths = root.all('path').map(path=>path.attrs.get('d'))
  assert.equal(new Set(paths).size,Object.keys(topics).length)
})

test('Markdown sections preserve emphasis, inline code, paragraphs and contiguous bullet lists', t=>{
  const el = documentFixture(t), root = el('div')
  const text = '## **Overview**:\n\nYour **05:00** session.\n\nKeep this\nparagraph together.\n'+
    '## Next Session\n- *Note* your `time`.\n- **Compare** it.\n\nUnmatched **marker.'
  renderSummary(root,text)
  assert.deepEqual(root.all('h2').map(node=>node.textContent),['Overview','Next Session'])
  assert.deepEqual(root.all('strong').map(node=>node.textContent),['05:00','Compare'])
  assert.equal(root.all('em')[0].textContent,'Note')
  assert.equal(root.all('code')[0].textContent,'time')
  assert.equal(root.all('ul').length,1)
  assert.deepEqual(root.all('li').map(node=>node.textContent),['Note your time.','Compare it.'])
  assert.deepEqual(root.all('p').map(node=>node.textContent),['Your 05:00 session.','Keep this\nparagraph together.','Unmatched **marker.'])
})

test('legacy heading lines, colon labels and plain summaries retain their text', ()=>{
  const text = 'Session overview\r\nYour session lasted 05:00.\r\n\r\nRecovery:\nTwo lines.\nAnother.'
  assert.deepEqual(parseSummary(text),[
    {heading:'Session overview',topic:'overview',blocks:[{text:'Your session lasted 05:00.'}]},
    {heading:'Recovery',topic:'recovery',blocks:[{text:'Two lines.\nAnother.'}]}
  ])
  assert.deepEqual(parseSummary('One sentence.\n\nThen another.'),[
    {heading:'Overview',topic:'overview',blocks:[{text:'One sentence.'},{text:'Then another.'}]}
  ])
})

test('untrusted titles, formatted HTML, images and links are rendered as text even without validation', t=>{
  const el = documentFixture(t), root = el('div')
  const title = '<svg onload="alert(1)">'
  const script = '<script>alert(2)</script>'
  const image = '<img src=x onerror=alert(3)>'
  const link = '[tap](javascript:alert(4))'
  renderSummary(root,'## '+title+'\n**'+script+'**\n- *'+image+'*\n- '+link)
  assert.equal(root.all('h2')[0].textContent,title)
  assert.equal(root.all('strong')[0].textContent,script)
  assert.equal(root.all('em')[0].textContent,image)
  assert.equal(root.all('li')[1].textContent,link)
  assert.equal(root.all('svg').length,1)
  for (const tag of ['script','img','a','iframe']) assert.equal(root.all(tag).length,0)
})
