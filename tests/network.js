import assert from 'node:assert/strict'
import {mkdtemp, rm} from 'node:fs/promises'
import {resolve} from 'node:path'
import {after, before, test} from 'node:test'
import {chromium} from 'playwright-core'
import {build} from 'vite'

let browser, work, script, style
const tmpdir = process.env.TMPDIR
before(async () => {
  work = await mkdtemp(resolve('tests/network-tmp-'))
  process.env.TMPDIR = work
  const result = await build({
    configFile:false, envDir:false, publicDir:false, cacheDir:work, logLevel:'error',
    build:{write:false, lib:{entry:'tests/network-fixture.js', name:'fixture', formats:['iife']}}
  })
  const output = [result].flat().flatMap(bundle => bundle.output)
  script = output.find(file => file.isEntry).code
  style = output.find(file => file.fileName.endsWith('.css')).source
  browser = await chromium.launch({
    channel:'chrome', env:{PATH:process.env.PATH, HOME:work, TMPDIR:work}
  })
})
after(async () => {
  await browser?.close()
  if (tmpdir == null) delete process.env.TMPDIR
  else process.env.TMPDIR = tmpdir
  if (work) await rm(work, {recursive:true, force:true})
})

function post(id, user_id, caption, date, visibility = 'public') {
  return {id, user_id, date, visibility, caption, mode:1, ms:60000, photo:null}
}

function database() {
  return {
    profiles:[
      {id:'a', name:'Alice', username:'alice', visibility:'public', bio:'Sunrise sessions'},
      {id:'b', name:'Bob', username:'bob', visibility:'public', bio:''}
    ],
    posts:[post('one','a','Morning steam',3), post('two','a','Evening steam',2,'followers'),
      post('three','b','After work',1)],
    likes:[], comments:[], follows:[], blocks:[], reports:[], requests:[]
  }
}

// Only the feed's PostgREST operations. SQL policies are exercised separately.
function query(db, viewer, url, method, body) {
  const {pathname, searchParams:params} = new URL(url)
  const table = pathname.split('/').at(-1)
  assert.ok(['profiles','posts','likes','comments','follows','blocks','reports'].includes(table))
  db.requests.push({viewer, method, table, params})
  if (db.fail === method+' '+table) {
    db.fail = null
    return {status:403, data:{code:'42501', message:'Simulated failure'}}
  }
  const blocked = id => db.blocks.some(b => b.user_id===viewer && b.target_id===id ||
    b.target_id===viewer && b.user_id===id)
  const visible = (id, audience) => id===viewer || (!blocked(id) && (audience==='public' ||
    audience==='followers' && db.follows.some(f => f.user_id===viewer && f.target_id===id)))
  if (method==='POST') {
    assert.equal(body.user_id, viewer)
    if (table==='comments') {
      body.id ??= 'comment'+db.comments.length
      body.created_at = db.comments.length
    } else if (db[table].some(row => row.user_id===viewer &&
        row.target_id===body.target_id && row.post_id===body.post_id)) {
      return {status:409, data:{code:'23505', message:'Duplicate'}}
    }
    db[table].push(body)
    return {status:201, data:null}
  }
  let rows = db[table].filter(row => {
    if (table==='posts') return visible(row.user_id, row.visibility)
    if (table==='profiles') return visible(row.id, row.visibility)
    if (table==='likes' || table==='comments') return !blocked(row.user_id)
    return row.user_id===viewer
  })
  for (const [key, value] of params) {
    if (['select','order','limit','offset'].includes(key)) continue
    assert.match(value, /^(eq\.|in\.\()/)
    const values = value.startsWith('eq.') ? [value.slice(3)] : value.slice(4,-1).split(',')
    rows = rows.filter(row => values.includes(row[key]))
  }
  if (method==='DELETE') {
    assert.equal(params.get('user_id'), 'eq.'+viewer)
    db[table] = db[table].filter(row => !rows.includes(row))
    return {status:200, data:null}
  }
  assert.equal(method, 'GET')
  for (const order of (params.get('order') || '').split(',').reverse()) {
    const [key, dir] = order.split('.')
    rows.sort((a,b) => a[key]===b[key] ? 0 : (a[key]>b[key] ? 1 : -1)*(dir==='desc' ? -1 : 1))
  }
  const start = Number(params.get('offset'))
  const keys = params.get('select').split(',')
  const page = rows.slice(start, start+Number(params.get('limit') || 1000))
  const data = page.map(row => Object.fromEntries(keys.map(key => [key, row[key]])))
  if (table==='posts' && params.has('visibility') && db.delayWorkouts) {
    return db.delayWorkouts.then(() => ({status:200, data}))
  }
  return {status:200, data}
}

async function session(t, db, id, width = 375) {
  const page = await browser.newPage({viewport:{width,height:850}, offline:true, serviceWorkers:'block'})
  page.setDefaultTimeout(4000)
  const errors = []
  page.on('pageerror', e => errors.push(e.message))
  t.after(async () => {
    await page.close()
    assert.deepEqual(errors, [])
  })
  await page.exposeFunction('queryFeed', (...args) => {
    try { return query(db, id, ...args) }
    catch (error) { errors.push(error.message); throw error }
  })
  const log = [{notes:'Journal only', temps:['42°C'], splits:[123]}]
  const saves = []
  await page.exposeFunction('saveJournal', journal => {
    saves.push(journal)
    if (db.save) return db.save(journal)
    db.posts = db.posts.filter(row => row.user_id!==id || journal.posts.some(p => p.id===row.id))
    return true
  })
  // As in the signed-in app, comment UUIDs use the secure-context Web Crypto API.
  await page.route('https://feed.invalid/', route=>route.fulfill({
    contentType:'text/html',body:'<main><section id="social"></section></main>'
  }))
  await page.goto('https://feed.invalid/')
  page.on('request', req => errors.push('Unexpected browser request '+req.url()))
  await page.addStyleTag({content:style})
  await page.addScriptTag({content:script})
  const feed = page.locator('#social')
  const cards = feed.getByRole('article')
  async function mount() {
    const posts = db.posts.filter(p => p.user_id===id).map(({user_id, ...item}) => item)
    await page.evaluate(args => window.fixture.mount(...args), [id,{posts,log,following:[]}])
  }
  await mount()
  return {page, feed, cards, saves, log, mount, dialog:feed.getByRole('dialog'),
    card:caption => cards.filter({hasText:caption}), journal:() => page.evaluate(() => window.journal)}
}

const button = (root, name) => root.getByRole('button', {name, exact:true})
async function click(root, name) {
  await button(root, name).click()
  await root.page().locator('.network[aria-busy]').waitFor({state:'detached'})
}

test('signed out makes no queries, failed load can be refreshed', async t => {
  const db = database()
  const guest = await session(t, db, null)
  assert.match(await guest.feed.innerText(), /Sign in/)
  assert.equal(db.requests.length, 0)
  db.fail = 'GET posts'
  const {feed, cards} = await session(t, db, 'b')
  assert.match(await feed.getByRole('status').innerText(), /Refresh to try again/)
  assert.equal(await cards.count(), 0)
  await click(feed, 'Refresh')
  assert.equal(await cards.count(), 2)
  assert.equal(await feed.getByRole('status').innerText(), '')
})

test('signed-in Discover only renders shared posts, including synced temperature and humidity', async t => {
  const db = database()
  db.posts = []
  const {feed, cards, card, journal, log, mount} = await session(t, db, 'a')
  assert.equal(await cards.count(), 0)
  assert.match(await feed.innerText(), /No workouts in your feed yet/)
  log.splice(0, log.length,
    {date:4, mode:2, ms:120000, temps:['Ice bath 8°C'], notes:'Journal only'},
    {date:2, mode:1, ms:60000, temps:['Steam room 42°C']})
  db.posts.push(post('other', 'b', 'Another account', 3),
    {...post('own', 'a', 'Already shared', 2),workout_date:2,venue_name:'Gym',temperature:'42°C',humidity_pct:90})
  db.fail = 'GET posts'
  await mount()
  assert.equal(await cards.count(), 0)
  await click(feed, 'Refresh')
  assert.equal(await cards.count(), 2)
  assert.match(await cards.last().innerText(), /Already shared/)
  assert.match(await cards.last().innerText(), /Gym · 42°C · 90% humidity/)
  assert.doesNotMatch(await feed.innerText(), /Journal only|8°C/)
  await click(feed, 'Following')
  assert.equal(await cards.count(), 0)
  db.posts.pop()
  await click(feed, 'Discover')
  assert.equal(await cards.count(), 1)
  assert.equal(await card('Steam room 42°C').count(), 0)
  assert.equal((await journal()).log.length, 2)
  assert.ok(db.requests.every(request => request.method==='GET'))
})

test('a detached feed cannot overwrite the current journal’s following list', async t => {
  const db = database()
  const {page, journal} = await session(t, db, 'b')
  await page.evaluate(async () => {
    const old = document.querySelector('#social')
    const loading = window.fixture.mount('b', window.journal)
    old.replaceWith(old.cloneNode(false))
    window.journal.following = ['newer']
    await loading
  })
  assert.deepEqual((await journal()).following, ['newer'])
})

test('Discover, profile, follow and unfollow respect independent profile and post audiences', async t => {
  const db = database()
  const {feed, cards, card, dialog, mount, journal, page} = await session(t, db, 'b')
  const morning = card('Morning steam')
  assert.equal(await card('Evening steam').count(), 0)
  assert.equal(await button(morning, 'Delete post').count(), 0)
  const photo = await page.evaluate(() => {
    const canvas = document.createElement('canvas')
    canvas.width = canvas.height = 1
    return canvas.toDataURL()
  })
  db.profiles[0].avatar = db.posts[0].photo = photo
  await click(feed, 'Following')
  assert.equal(await cards.count(), 0)
  assert.match(await feed.innerText(), /Follow someone/)
  await click(feed, 'Discover')
  assert.equal(await morning.locator('img.face').getAttribute('src'), photo)
  assert.equal(await morning.getByAltText('Workout photo').getAttribute('src'), photo)
  await click(morning, /Alice/)
  await dialog.getByText('Morning steam', {exact:true}).waitFor()
  assert.match(await dialog.innerText(), /Sunrise sessions/)
  assert.match(await dialog.innerText(), /Morning steam/)
  assert.doesNotMatch(await dialog.innerText(), /Evening steam|Journal only|42°C/)
  db.fail = 'POST follows'
  await click(dialog, 'Follow')
  assert.equal(await dialog.getByRole('alert').count(), 1)
  assert.deepEqual((await journal()).following, [])
  await click(dialog, 'Follow')
  assert.deepEqual(db.follows, [{user_id:'b', target_id:'a'}])
  assert.deepEqual((await journal()).following, ['alice'])
  db.profiles[0].visibility = 'followers'
  await mount()
  await click(feed, 'Following')
  assert.equal(await cards.count(), 2)
  assert.match(await card('Evening steam').innerText(), /Followers only/)
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth<=innerWidth))
  await click(morning, 'Share')
  const text = await dialog.getByRole('textbox').inputValue()
  assert.equal(text, 'Steam room · 01:00\nMorning steam')
  await click(dialog, 'Close')
  await click(morning, /Alice/)
  assert.equal(await dialog.getAttribute('aria-label'), 'Followers-only profile')
  await dialog.getByText('Morning steam', {exact:true}).waitFor()
  assert.doesNotMatch(await dialog.innerText(), /Evening steam/)
  await click(dialog, 'Unfollow')
  assert.equal(await cards.count(), 0)
  assert.deepEqual((await journal()).following, [])
  await click(feed, 'Discover')
  assert.match(await morning.innerText(), /Anonymous/)
  assert.equal(await morning.locator('img.face').count(), 0)
  assert.equal(await morning.getByAltText('Workout photo').getAttribute('src'), photo)
  assert.doesNotMatch(await feed.innerText(), /Alice|@alice|Evening steam/)
  db.profiles[0].visibility = 'private'
  await click(morning, 'Follow')
  assert.match(await card('Evening steam').innerText(), /Anonymous/)
  assert.equal(await button(morning, /Alice/).count(), 0)
  assert.deepEqual((await journal()).following, [])
})

test('profile actions work while public workouts are still loading', async t => {
  const db = database()
  const pending = Promise.withResolvers()
  db.delayWorkouts = pending.promise
  const {page, card, dialog} = await session(t, db, 'b')
  await button(card('Morning steam'), /Alice/).click()
  await dialog.getByText('Loading workouts…').waitFor()
  await button(dialog, 'Follow').click()
  pending.resolve()
  await page.locator('.network[aria-busy]').waitFor({state:'detached'})
  assert.deepEqual(db.follows, [{user_id:'b', target_id:'a'}])
  assert.equal(await dialog.count(), 0)
  db.fail = 'GET posts'
  await click(card('Morning steam'), /Alice/)
  await dialog.getByText(/Couldn’t load public workouts/).waitFor()
  await click(dialog, 'Close')
  await click(card('Morning steam'), /Alice/)
  await dialog.getByText('Morning steam', {exact:true}).waitFor()
})

test('two identities keep separate likes, retry comments and see each other’s changes on refresh', async t => {
  const db = database()
  const alice = await session(t, db, 'a', 1280)
  const bob = await session(t, db, 'b')
  const a = alice.card('Morning steam'), b = bob.card('Morning steam')
  assert.equal(await alice.cards.count(), 3)
  assert.equal(await bob.cards.count(), 2)
  db.fail = 'POST likes'
  await click(b, 'Like · 0')
  assert.equal(await button(b, 'Like · 0').getAttribute('aria-pressed'), 'false')
  assert.match(await bob.feed.getByRole('status').innerText(), /Refresh/)
  await click(b, 'Like · 0')
  await click(alice.feed, 'Refresh')
  await click(a, 'Like · 1')
  await bob.mount()
  assert.equal(await button(b, 'Unlike · 2').getAttribute('aria-pressed'), 'true')
  db.fail = 'DELETE likes'
  await click(b, 'Unlike · 2')
  assert.equal(await button(b, 'Unlike · 2').getAttribute('aria-pressed'), 'true')
  await click(b, 'Unlike · 2')
  assert.deepEqual(db.likes, [{post_id:'one',user_id:'a'}])
  await click(b, 'Comments · 0')
  const input = bob.dialog.getByRole('textbox')
  assert.equal(await input.getAttribute('maxlength'), '500')
  await input.fill('    ')
  await click(bob.dialog, 'Post')
  assert.equal(db.comments.length, 0)
  const comment = 'Great set <b>well done</b>'
  await input.fill('  '+comment+'  ')
  db.fail = 'POST comments'
  await click(bob.dialog, 'Post')
  assert.equal(await input.inputValue(), '  '+comment+'  ')
  assert.equal(await bob.dialog.getByRole('alert').count(), 1)
  await click(bob.dialog, 'Post')
  assert.equal(await bob.dialog.getByRole('alert').count(), 0)
  assert.equal(await input.inputValue(), '')
  assert.ok((await bob.dialog.innerText()).includes('You '+comment))
  assert.equal(db.comments.length, 1)
  await click(bob.dialog, 'Close')
  await click(alice.feed, 'Refresh')
  assert.equal(await button(a, 'Unlike · 1').count(), 1)
  await click(a, 'Comments · 1')
  assert.ok((await alice.dialog.innerText()).includes('Bob '+comment))
  await alice.dialog.getByRole('textbox').fill('Thank you')
  await click(alice.dialog, 'Post')
  await click(bob.feed, 'Refresh')
  await click(b, 'Comments · 2')
  assert.match(await bob.dialog.innerText(), /Alice Thank you/)
  assert.deepEqual(db.comments.map(c => [c.user_id,c.post_id,c.body]), [['b','one',comment],['a','one','Thank you']])
  assert.deepEqual(alice.saves.concat(bob.saves), [])
})

test('authors can delete their own comments and unblock an account across reloads', async t => {
  const db = database()
  const {feed, card, dialog, mount} = await session(t, db, 'b')
  const workout = card('Morning steam')
  await click(workout, 'Comments · 0')
  await dialog.getByRole('textbox').fill('Nice!')
  await click(dialog, 'Post')
  db.fail = 'DELETE comments'
  await click(dialog, 'Delete comment')
  assert.equal(db.comments.length,1)
  await click(dialog, 'Delete comment')
  assert.equal(db.comments.length,0)
  await click(dialog, 'Close')
  await click(workout, 'Post options')
  await click(dialog, 'Block author')
  await mount()
  assert.equal(await workout.count(),0)
  await click(feed,'Blocked')
  await click(dialog,'Unblock')
  assert.equal(db.blocks.length,0)
  assert.equal(await workout.count(),1)
  assert.equal(await button(workout, 'Comments · 0').count(),1)
})

test('failed post deletion keeps the card and journal, successful retry removes only the owned post', async t => {
  const db = database()
  const alice = await session(t, db, 'a', 1280)
  const bob = await session(t, db, 'b')
  const original = await alice.journal()
  const card = alice.card('Morning steam')
  await click(card, 'Delete post')
  await click(alice.dialog, 'Close')
  assert.equal(alice.saves.length, 0)
  await click(card, 'Delete post')
  for (const reject of [() => false, () => { throw Error('offline') }]) {
    db.save = reject
    await click(alice.dialog, 'Delete post')
    assert.equal(await alice.dialog.getByRole('alert').count(), 1)
    assert.deepEqual(await alice.journal(), original)
    assert.equal(await card.count(), 1)
    await click(bob.feed, 'Refresh')
    assert.equal(await bob.card('Morning steam').count(), 1)
  }
  db.save = null
  await click(alice.dialog, 'Delete post')
  assert.equal(await card.count(), 0)
  assert.equal(await alice.dialog.count(), 0)
  assert.match(await alice.feed.getByRole('status').innerText(), /Post removed/)
  assert.deepEqual((await alice.journal()).log, alice.log)
  assert.deepEqual(alice.saves.at(-1).posts.map(row => row.id), ['two'])
  assert.deepEqual(db.posts.map(row => row.id), ['two','three'])
  await click(bob.feed, 'Refresh')
  assert.equal(await bob.card('Morning steam').count(), 0)
})

test('a delayed delete failure restores just the deleted post, preserving newer changes', async t => {
  const db = database()
  const pending = Promise.withResolvers()
  db.save = () => pending.promise
  const {page, card, dialog, journal} = await session(t, db, 'a')
  await click(card('Morning steam'), 'Delete post')
  await button(dialog, 'Delete post').click()
  await button(dialog, 'Close').click()
  await page.evaluate(() => window.journal.posts.unshift({id:'new',date:4}))
  pending.resolve(false)
  await page.locator('.network[aria-busy]').waitFor({state:'detached'})
  assert.deepEqual((await journal()).posts.map(p => p.id), ['new','one','two'])
  assert.deepEqual(await page.evaluate(() => window.restoredPosts), ['new','one','two'])
})

test('a newly discovered own post cannot be deleted against a stale local journal', async t => {
  const db = database()
  const {feed, card, dialog, saves, journal} = await session(t, db, 'a')
  const original = await journal()
  db.posts.push(post('other','a','Shared elsewhere',4))
  await click(feed, 'Refresh')
  await click(card('Shared elsewhere'), 'Delete post')
  await click(dialog, 'Delete post')
  assert.match(await dialog.innerText(), /Reload the page/)
  assert.equal(saves.length, 0)
  assert.deepEqual(await journal(), original)
})

test('report is idempotent and blocking hides both authors and interactions across a page boundary', async t => {
  const db = database()
  db.follows.push({user_id:'b',target_id:'a'})
  for (let i=0; i<23; i++) db.posts.push(post('extra'+i,'a','Workout '+i,10+i))
  db.comments.push({id:'c',user_id:'a',post_id:'three',body:'Hidden later',created_at:1})
  db.likes.push({user_id:'a',post_id:'three'})
  const {feed, cards, card, dialog, mount, journal} = await session(t, db, 'b')
  const first = card('Workout 22')
  assert.equal(await cards.count(), 25)
  await click(feed, 'Load more')
  assert.equal(await cards.count(), 26)
  assert.equal(await button(card('After work'), 'Comments · 1').count(), 1)
  await click(first, 'Post options')
  db.fail = 'POST reports'
  await click(dialog, 'Report post')
  assert.equal(await dialog.getByRole('alert').count(), 1)
  await click(dialog, 'Report post')
  await click(first, 'Post options')
  assert.match(await dialog.innerText(), /Already reported/)
  await click(dialog, 'Close')
  await mount()
  await click(first, 'Post options')
  await click(dialog, 'Report post')
  assert.match(await feed.getByRole('status').innerText(), /Post reported/)
  assert.deepEqual(db.reports, [{user_id:'b',post_id:'extra22'}])
  await click(first, 'Post options')
  db.fail = 'POST blocks'
  await click(dialog, 'Block author')
  assert.equal(await dialog.getByRole('alert').count(), 1)
  assert.deepEqual((await journal()).following, ['alice'])
  await click(dialog, 'Block author')
  assert.deepEqual(db.blocks, [{user_id:'b',target_id:'a'}])
  assert.deepEqual(db.follows, [])
  assert.deepEqual((await journal()).following, [])
  assert.equal(await first.count(), 0)
  if (await button(feed, 'Load more').count()) await click(feed, 'Load more')
  assert.equal(await cards.count(), 1, 'blocking the first page must not skip the next author')
  assert.equal(await button(card('After work'), 'Comments · 0').count(), 1)
  assert.equal(await button(card('After work'), 'Like · 0').count(), 1)
  await click(feed, 'Refresh')
  assert.equal(await cards.count(), 1)
  const alice = await session(t, db, 'a', 1280)
  assert.equal(await alice.card('After work').count(), 0)
  assert.equal(await button(alice.feed, 'Load more').count(), 0)
})

test('a committed block stays in effect if removing the old follow fails', async t => {
  const db = database()
  db.follows.push({user_id:'b',target_id:'a'})
  const {feed, cards, card, dialog, journal} = await session(t, db, 'b')
  await click(card('Morning steam'), 'Post options')
  db.fail = 'DELETE follows'
  await click(dialog, 'Block author')
  assert.match(await feed.getByRole('status').innerText(), /Author blocked.*follow/)
  assert.equal(db.blocks.length, 1)
  assert.equal(db.follows.length, 1)
  await click(feed, 'Refresh')
  assert.equal(await cards.count(), 1)
  assert.deepEqual((await journal()).following, [])
})

test('likes and comments beyond the first 500 rows reach the card and thread', async t => {
  const db = database()
  for (let i=0; i<500; i++) {
    db.likes.push({user_id:'0'+i,post_id:'one'})
    db.comments.push({id:'c'+i,user_id:'a',post_id:'one',body:'Reply '+i,created_at:i})
  }
  db.likes.push({user_id:'b',post_id:'one'})
  db.comments.push({id:'last',user_id:'b',post_id:'one',body:'Last reply',created_at:500})
  const {card, dialog} = await session(t, db, 'b')
  const morning = card('Morning steam')
  assert.equal(await button(morning, 'Unlike · 501').getAttribute('aria-pressed'), 'true')
  await click(morning, 'Comments · 501')
  assert.match(await dialog.innerText(), /You Last reply/)
  for (const table of ['likes','comments']) {
    assert.deepEqual(db.requests.filter(r => r.table===table).map(r => r.params.get('offset')), ['0','500'])
  }
})
