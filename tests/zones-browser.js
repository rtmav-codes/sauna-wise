// Run with node tests/zones-browser.js. No server, app journal or network required.
import assert from 'node:assert/strict'
import {fileURLToPath} from 'node:url'
import {chromium} from 'playwright-core'

const browser = await chromium.launch({channel:'chrome', args:[
  '--disable-component-update', '--disable-background-networking', '--disable-sync',
  '--host-resolver-rules=MAP * ~NOTFOUND'
]})
try {
  const page = await browser.newPage({offline:true, serviceWorkers:'block', viewport:{width:320,height:780}})
  page.setDefaultTimeout(4000)
  const errors = []
  page.on('pageerror', error => errors.push(error.message))
  const origin = 'http://127.0.0.1'
  await page.route('**/*', route => {
    const url = new URL(route.request().url())
    if (url.href === origin + '/') return route.fulfill({contentType:'text/html', body:`
      <!doctype html><meta charset="utf-8"><link rel="icon" href="data:,">
      <link rel="stylesheet" href="style.css"><link rel="stylesheet" href="zones.css">
      <main><div class="grid"><article></article><article id="tracking"><div id="zones"></div></article></div></main>
      <script type="module">
        import {renderZones} from './zones.js'
        window.state = {storageKey:'saunawise.v1', run:{start:Date.now(), splits:[]}, mode:0}
        window.render = () => renderZones(document.querySelector('#zones'), state)
        render()
      </script>`})
    if (url.origin === origin && ['/style.css','/zones.css','/zones.js'].includes(url.pathname)) {
      return route.fulfill({path:fileURLToPath(new URL('../web' + url.pathname, import.meta.url))})
    }
    errors.push('Unexpected request')
    return route.abort()
  })
  await page.clock.install({time:new Date('2026-01-01T12:00:00Z')})
  await page.clock.pauseAt(new Date('2026-01-01T12:00:10Z'))
  await page.goto(origin)
  const summary = page.locator('summary')
  const bounds = page.getByLabel('Zone boundaries (bpm)')
  const reading = page.getByLabel('Manual reading (bpm)')
  const status = page.getByRole('status')
  const alert = page.getByRole('alert')
  const click = name => page.getByRole('button', {name, exact:true}).click()
  const stored = () => page.evaluate(() => ({...localStorage}))
  const point = async value => {
    await reading.fill(value)
    await click('Show zone')
  }
  const fits = async () => {
    for (const width of [320, 768, 1280]) {
      await page.setViewportSize({width, height:780})
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), String(width))
      assert.ok(await summary.evaluate(node =>
        node.querySelector('span').getBoundingClientRect().bottom <= node.getBoundingClientRect().bottom))
    }
  }

  assert.ok(await bounds.isHidden())
  await summary.press('Enter')
  assert.equal(await bounds.inputValue(), '')
  assert.ok(await reading.isHidden())
  await bounds.fill('20, 10')
  await click('Save zones')
  assert.match(await alert.innerText(), /low to high/)
  assert.deepEqual(await stored(), {})
  await fits()
  await bounds.fill('10, 20.5')
  await bounds.press('Enter')
  assert.ok(await reading.isVisible())
  const guest = {'zones.saunawise.v1':'[10,20.5]'}
  assert.deepEqual(await stored(), guest)
  await point('0')
  assert.match(await alert.innerText(), /positive/)
  const original = await page.evaluate(() => JSON.stringify(state))
  await point('13.37')
  assert.match(await status.innerText(), /Zone 2 of 3.*10 to under 20\.5 bpm.*Manual · 13\.37 bpm at/s)
  assert.equal(await reading.inputValue(), '')
  await fits()
  await page.evaluate(() => render())
  await page.clock.fastForward(30_000)
  await point('20.5')
  await page.clock.fastForward(59_999)
  assert.match(await status.innerText(), /Zone 3 of 3/)
  await page.clock.fastForward(1)
  assert.match(await status.innerText(), /^Reading expired/)
  assert.deepEqual(await stored(), guest)
  assert.equal(await page.evaluate(() => sessionStorage.length), 0)
  assert.equal(await page.evaluate(() => JSON.stringify(state)), original)

  // Mutate the same run object as the app does on pause, resume and Contrast splits.
  await point('13.37')
  await reading.fill('11')
  await page.evaluate(() => { state.run.start = null; render() })
  assert.ok(await reading.isHidden())
  assert.equal(await reading.inputValue(), '')
  assert.match(await status.innerText(), /^Resume the timer/)
  await reading.evaluate(input => { input.value = '13.37'; input.form.requestSubmit() })
  assert.doesNotMatch(await status.innerText(), /13\.37/)
  await page.evaluate(() => { state.run.start = Date.now(); render() })
  assert.equal(await reading.inputValue(), '')
  assert.equal(await status.innerText(), '')
  await point('13.37')
  await page.evaluate(() => { state.mode = 3; render() })
  await summary.click()
  assert.equal(await status.innerText(), '')
  await point('13.37')
  await page.evaluate(() => { state.run.splits.push(1000); render() })
  assert.equal(await status.innerText(), '')
  await point('13.37')
  await page.evaluate(() => { state.run = {start:state.run.start, splits:[1000]}; render() })
  await summary.click()
  assert.equal(await status.innerText(), '')
  await point('13.37')
  await page.clock.setSystemTime(new Date('2026-01-01T12:05:00Z'))
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
  assert.match(await status.innerText(), /^Reading expired/)

  await point('13.37')
  await page.evaluate(() => { state.storageKey = 'saunawise.v1.other'; render() })
  await summary.click()
  assert.equal(await bounds.inputValue(), '')
  assert.doesNotMatch(await page.locator('#zones').textContent(), /13\.37/)
  await bounds.fill('30')
  await click('Save zones')
  await point('13.37')
  assert.match(await status.innerText(), /Zone 1 of 2/)
  // A valid but unsaved edit must not affect classification or outlive the profile.
  const profiles = {...guest, 'zones.saunawise.v1.other':'[30]'}
  await click('Edit zones')
  await bounds.fill('10, 12')
  await click('Cancel')
  await point('13.37')
  assert.match(await status.innerText(), /Zone 1 of 2/)
  await click('Edit zones')
  await bounds.fill('10, 12')
  await page.evaluate(() => { state.storageKey = 'saunawise.v1'; render() })
  await summary.click()
  assert.equal(await status.innerText(), '')
  await point('13.37')
  assert.match(await status.innerText(), /Zone 2 of 3/)
  await click('Edit zones')
  await bounds.fill('30')
  await page.reload()
  await summary.click()
  assert.equal(await status.innerText(), '')
  await point('13.37')
  assert.match(await status.innerText(), /Zone 2 of 3/)
  assert.deepEqual(await stored(), profiles)
  await page.evaluate(() => { state.storageKey = 'saunawise.v1.other'; render() })
  await summary.click()
  assert.equal(await status.innerText(), '')
  await click('Edit zones')
  assert.equal(await bounds.inputValue(), '30')
  await bounds.fill('30,30')
  await click('Save zones')
  assert.deepEqual(await stored(), profiles)
  await click('Cancel')
  await page.evaluate(() => {
    const remove = Storage.prototype.removeItem
    Storage.prototype.removeItem = () => {
      Storage.prototype.removeItem = remove
      throw new Error('blocked')
    }
  })
  await click('Clear zones')
  assert.match(await alert.innerText(), /Could not clear/)
  assert.deepEqual(await stored(), profiles)
  await click('Clear zones')
  assert.deepEqual(await stored(), guest)
  assert.ok(await reading.isHidden())
  await page.reload()
  await summary.click()
  assert.equal(await status.innerText(), '')
  await point('13.37')
  assert.match(await status.innerText(), /Zone 2 of 3/)
  await page.evaluate(() => { state.storageKey = 'saunawise.v1.other'; render() })
  await summary.click()
  assert.ok(await reading.isHidden())
  assert.equal(await bounds.inputValue(), '')
  await page.evaluate(() => { state.storageKey = 'saunawise.v1'; render() })
  await summary.click()
  await point('13.37')
  await page.evaluate(() => window.dispatchEvent(new Event('pagehide')))
  assert.equal(await status.innerText(), '')
  await point('13.37')
  await page.evaluate(() => {
    const key = 'zones.saunawise.v1'
    localStorage.removeItem(key)
    window.dispatchEvent(new StorageEvent('storage', {key}))
  })
  assert.ok(await reading.isHidden())
  assert.doesNotMatch(await page.locator('#zones').textContent(), /13\.37/)
  await page.evaluate(() => { state.run = null; render() })
  assert.equal(await page.locator('#zones').textContent(), '')

  await page.evaluate(() => localStorage.setItem('zones.saunawise.v1', '[10,10]'))
  await page.reload()
  await summary.click()
  assert.match(await alert.innerText(), /Could not load/)
  assert.ok(await reading.isHidden())
  await click('Clear zones')
  assert.deepEqual(await stored(), {})
  await page.evaluate(() => { Storage.prototype.setItem = () => { throw new Error('quota') } })
  await bounds.fill('10')
  await click('Save zones')
  assert.match(await alert.innerText(), /Could not save/)
  assert.ok(await reading.isHidden())
  assert.deepEqual(errors, [])
  console.log('Manual zones passed in offline Chrome')
} finally {
  await browser.close()
}
