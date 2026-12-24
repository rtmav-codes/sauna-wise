// Run with node tests/mobile.js against an isolated in-memory build with simulated sign-in.
// Set MOBILE_SHOTS to save screenshots.
// Set MOBILE_WEBKIT to the Playwright WebKit executable to repeat the journeys there.
import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { after, before, test } from 'node:test'
import { chromium, webkit } from 'playwright-core'
import { openTestSite } from './browser-site.js'

const origin = new URL(process.env.MOBILE_ORIGIN || 'http://127.0.0.1:4317').origin
assert.match(origin, /^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/)
const shots = process.env.MOBILE_SHOTS
const webkitPath = process.env.MOBILE_WEBKIT
let browser
before(async () => {
  if (shots) await mkdir(shots, { recursive: true })
  browser = webkitPath
    ? await webkit.launch({ executablePath: webkitPath })
    : await chromium.launch({ channel: 'chrome' })
})
after(async () => browser?.close())

// Run in the page so every measurement sees the same layout. A mobile browser
// can expand innerWidth to accommodate overflow, so compare to the device width.
function measure({ width, visible = [], atBottom, atTop, insets = {} }) {
  const issues = []
  const root = document.scrollingElement
  const main = document.querySelector('#app > main')
  if (atBottom) main.scrollTo({ top: main.scrollHeight, behavior: 'instant' })
  if (root.scrollWidth > width || innerWidth !== width)
    issues.push(`page width ${root.scrollWidth}, viewport ${innerWidth}, expected ${width}`)
  for (const dialog of document.querySelectorAll('dialog[open]')) {
    if (dialog.scrollWidth > dialog.clientWidth)
      issues.push(`dialog scrolls horizontally (${dialog.scrollWidth} > ${dialog.clientWidth})`)
  }
  const small = []
  for (const el of document.querySelectorAll('dialog[open], button, input, select, textarea')) {
    const rect = el.getBoundingClientRect()
    const name = el.id || el.name || el.getAttribute('aria-label') || el.localName
    if (rect.left < -0.5 || rect.right > width + 0.5) issues.push(`${name} outside viewport`)
    if (!el.matches('input, select, textarea')) continue
    // Include the hidden photo picker in the open profile editor.
    if (!rect.width && !el.closest('dialog[open]')) continue
    const size = getComputedStyle(el).fontSize
    if (parseFloat(size) < 16) small.push(`${name} (${size})`)
  }
  if (small.length) issues.push(`below 16px: ${small.join(', ')}`)
  if (!visible.length) return issues

  const bounds = selector => document.querySelector(selector).getBoundingClientRect()
  const header = bounds('#app > header')
  const nav = bounds('#app > nav')
  const content = main.getBoundingClientRect()
  const top = visualViewport.offsetTop
  const bottom = top + visualViewport.height
  const { top: safeTop = 0, bottom: safeBottom = 0, left = 0, right = 0 } = insets
  if (scrollY || main.scrollWidth > main.clientWidth)
    issues.push(`page scroll ${scrollY}, main width ${main.scrollWidth} vs ${main.clientWidth}`)
  if (atTop && main.scrollTop) issues.push(`opened scrolled by ${main.scrollTop}px`)
  if (atBottom && Math.abs(main.scrollHeight - main.scrollTop - main.clientHeight) > 1)
    issues.push('did not reach the bottom')
  if (content.top < header.bottom || content.bottom > nav.top)
    issues.push('main extends behind the header or bottom tabs')
  if (Math.abs(header.top - top) > 1 || Math.abs(nav.bottom - bottom) > 1)
    issues.push(`header top ${header.top}, navigation bottom ${nav.bottom}, visible area ${top}–${bottom}`)
  for (const id of ['bell', 'profile', 'home', 'feed', 'start', 'activities', 'insights']) {
    const button = document.getElementById(id)
    const r = button.getBoundingClientRect()
    const bar = button.closest('nav') ? nav : header
    if (r.width < 44 || r.height < 44) issues.push(`${id} touch target smaller than 44px`)
    if (r.top < bar.top || r.bottom > bar.bottom || r.top <= top + safeTop || r.bottom >= bottom - safeBottom ||
        r.left < left || r.right > width - right)
      issues.push(`${id} outside safe bounds (${r.top}–${r.bottom})`)
    if (!button.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)))
      issues.push(`${id} is covered or offscreen`)
  }
  for (const selector of visible) {
    const target = bounds(selector)
    if (!target.height || target.top < content.top || target.bottom > content.bottom)
      issues.push(`${selector} at ${target.top}–${target.bottom} outside main at ${content.top}–${content.bottom}`)
    if (target.left < left || target.right > width - right) issues.push(`${selector} outside safe width`)
  }
  return issues
}

for (const [width, height] of [[390, 844], [320, 568], [844, 390], [568, 320]]) {
  test(`Account phone layout at ${width}x${height}`, async t => {
    const page = await browser.newPage({
      viewport: { width, height }, isMobile: true, hasTouch: true, reducedMotion: 'reduce',
      locale: 'en-US', timezoneId: 'America/New_York'
    })
    t.after(() => page.close())
    page.setDefaultTimeout(5000)
    await page.route('**/*', route => new URL(route.request().url()).origin === origin
      ? route.continue() : route.abort())
    // Safe-area overrides and synthetic touch pinches require Chrome DevTools.
    const cdp = webkitPath ? null : await page.context().newCDPSession(page)
    const issues = []
    page.on('pageerror', e => issues.push(e.message))
    const tap = (name, root = page) => root.getByRole('button', { name, exact: true }).tap()
    const shot = async (name, clip) => {
      if (!shots) return
      // Chrome briefly paints a native highlight over a tapped tab.
      await page.waitForTimeout(350)
      await page.screenshot({ path: join(shots, `${width}x${height}-${name}.png`), clip })
    }
    const check = async (screen, options) => {
      const problems = await page.evaluate(measure, { width, ...options })
      for (const problem of problems) issues.push(`${screen}: ${problem}`)
    }
    const bottom = (screen, last, insets) => check(screen, { visible: [last], atBottom: true, insets })
    const activeTab = async id => {
      const selected = page.locator('#app > nav button[aria-current="page"]')
      assert.equal(await selected.getAttribute('id'), id)
    }
    const weekly = ['#welcome', '#calendar', '#greeting', '#goalRing', '#stats', '#total', '#chart', '#count']
    // Signed-in accounts have a sync row above the weekly summary.
    const home = (screen, insets) => check(screen, { visible: ['#sync', ...weekly], atTop: true, insets })

    await page.clock.setFixedTime(new Date('2026-12-19T14:00Z'))
    await openTestSite(page)
    await page.waitForSelector('#signin:not([hidden]) #google')
    assert.equal(await page.locator('#guest').count(), 0)
    assert.equal(await page.getByRole('button', { name: 'Continue as guest' }).count(), 0)
    const viewport = await page.locator('meta[name=viewport]').getAttribute('content')
    assert.match(viewport, /maximum-scale\s*=\s*1(,|$)/)
    assert.match(viewport, /user-scalable\s*=\s*no/)
    assert.match(viewport, /viewport-fit\s*=\s*cover/)
    await check('Sign in')
    // Keep the sign-in choices and logo in the same shot on short screens.
    await page.locator('#apple').evaluate(el => el.scrollIntoView({ block: 'nearest' }))
    await shot('sign-in')

    // Exercise both email form layouts without entering or submitting credentials.
    await page.waitForSelector('#signin [data-email-auth] summary')
    await page.locator('[data-email-auth] summary').tap()
    await page.waitForSelector('#signin [name=email]')
    await page.waitForSelector('#signin [name=password]')
    await check('Email sign in')
    await tap('Create an account')
    await check('Email sign up')
    await page.locator('[data-email-auth] summary').tap()
    // Hold the app partway through any entrance animation. A transformed
    // ancestor previously shifted both bars on the first frame.
    await page.emulateMedia({ reducedMotion: 'no-preference' })
    await page.addStyleTag({ content: '#app{animation-play-state:paused;animation-delay:-100ms}' })
    await tap('Continue with Google')
    assert.ok(await page.locator('#form h2').evaluate(el => document.activeElement === el),
      'Opening preferences should focus its heading without bringing up the keyboard')
    await page.fill('[name=nickname]', 'Rotem')
    await page.selectOption('[name=unit]', 'C')
    await page.fill('[name=goal]', '5')
    await check('Onboarding')
    await tap('Save preferences')
    await home('After onboarding')
    assert.deepEqual(await page.locator('#app > nav button').allTextContents(),
      ['Home', 'Feed', 'Start', 'Activities', 'Insights'])
    await activeTab('home')
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await bottom('Empty Home', '#log')
    await page.reload()
    await page.waitForSelector('#greeting')
    assert.equal(await page.innerText('#greeting'), 'Welcome, Rotem')
    await home('Reload')
    await shot('home-reload')

    // Model browser chrome moving the visible viewport independently of
    // the layout viewport, including a scroll event when the inset clears.
    if (height > width) {
      const visible = { x: 0, y: 122, width, height: height - 200 }
      await page.evaluate(({ y, height }) => {
        Object.defineProperties(visualViewport, {
          offsetTop: { value: y, configurable: true },
          height: { value: height, configurable: true }
        })
        visualViewport.dispatchEvent(new Event('resize'))
      }, visible)
      await check('Inset browser viewport', { visible: ['#sync', ...weekly.filter(s => s !== '#stats')] })
      // The sync row can push the weekly stats just past the shortened visible area.
      await page.locator('#stats').evaluate(el => el.scrollIntoView({ block: 'nearest' }))
      await page.locator('#app > main').evaluate(el => el.scrollBy({ top: 1, behavior: 'instant' }))
      await check('Inset browser viewport stats', { visible: ['#stats'] })
      await page.locator('#app > main').evaluate(el => el.scrollTo({ top: 0, behavior: 'instant' }))
      await shot('visible-viewport', visible)
      await page.evaluate(() => {
        delete visualViewport.offsetTop
        delete visualViewport.height
        visualViewport.dispatchEvent(new Event('scroll'))
      })
      await home('Restored browser viewport')
    }

    // Log a deterministic week through the UI, including a shorter cold session.
    for (const [date, mode, minutes] of [
      ['2026-12-14T12:30Z', 'Sauna', '15'],
      ['2026-12-16T23:45Z', 'Steam room', '10'],
      ['2026-12-19T14:00Z', 'Ice bath', '3']
    ]) {
      await page.clock.setFixedTime(new Date(date))
      await tap(mode)
      await tap('Log manually')
      await page.fill('[name=minutes]', minutes)
      await check(`Log ${mode}`)
      await tap('Save session')
      await check(`${mode} recap`)
      await tap('Return to main menu')
      await home(`Return from ${mode} recap`)
    }
    await tap('Home')
    await check('Home', { visible: ['#sync', ...weekly], atTop: true })
    if (height > width) {
      // Small screens can require a scroll to reach the last mode.
      await page.locator('#modes').evaluate(el => el.scrollIntoView({ block: 'nearest' }))
      await check('Home modes', { visible: ['#stats', '#modes'] })
      await page.locator('#app > main').evaluate(el => el.scrollTo({ top: 0, behavior: 'instant' }))
    }
    assert.equal(await page.locator('#chart i:visible').count(), 7)
    assert.equal(await page.innerText('#total'), '28 min')
    assert.ok(await page.locator('#chart').evaluate(chart => {
      const box = chart.getBoundingClientRect()
      return [...chart.querySelectorAll('i, span')].every(el => {
        const r = el.getBoundingClientRect()
        return r.top >= box.top && r.bottom <= box.bottom && r.left >= box.left && r.right <= box.right
      })
    }), 'Weekly bars and labels fit inside the chart')
    await shot('weekly-chart')
    await bottom('Home', '#log .row:last-child')
    await shot('home-bottom')
    // The empty journal fits on some phones. Reload a populated one too
    // so each size exercises a nonzero scroll position.
    assert.ok(await page.locator('#app > main').evaluate(el => el.scrollTop > 0))
    await page.reload()
    await page.waitForSelector('#greeting')
    await home('Reload scrolled journal')

    if (cdp) {
      const insets = height > width ? { top: 47, bottom: 34 } : { left: 47, right: 47, bottom: 21 }
      await cdp.send('Emulation.setSafeAreaInsetsOverride', { insets })
      await tap('Home')
      await home('Weekly chart with safe areas', insets)
      await shot('safe-areas')
      await bottom('Home with safe areas', '#log .row:last-child', insets)
      await cdp.send('Emulation.setSafeAreaInsetsOverride', { insets: {} })
    }
    await tap('Notifications')
    await check('Notifications')
    await tap('Close')
    await tap('Profile')
    await check('Profile')
    await tap('Edit profile')
    await page.fill('[name=username]', 'rotem.river')
    await page.fill('[name=bio]', 'Saturday morning swims')
    await check('Edit profile')
    await tap('Save changes')
    await tap('Settings')
    await page.getByLabel('Profile visibility').waitFor()
    await check('Settings')
    await tap(/^Session preferences/)
    await check('Session preferences')
    await tap('Cancel')

    await tap('Start')
    await activeTab('start')
    await check('Start', { visible: ['#title', '#modes'] })
    await shot('start')
    await bottom('Start', '#modes button:last-child')
    await tap('Contrast')
    const timer = { visible: ['#title', '#dial', '#time', '#actions'], atTop: true }
    // With the account sync row, the smallest screens scroll to reach the timer controls.
    const fitTimer = async screen => {
      await check(screen, { atTop: true })
      await page.locator('#actions').evaluate(el => el.scrollIntoView({ block: 'nearest' }))
      await page.locator('#dial').evaluate(el => el.scrollIntoView({ block: 'nearest' }))
      await page.locator('#app > main').evaluate(el => el.scrollBy({ top: 1, behavior: 'instant' }))
      await check(screen, { visible: timer.visible })
    }
    await fitTimer('Timer setup')
    await shot('timer-setup')
    await tap('Start timer')
    await check('Timer warning')
    await tap('I understand, start timer')
    await fitTimer('Running timer')
    await page.reload()
    await page.getByRole('button', { name: 'Finish', exact: true }).waitFor()
    await activeTab('start')
    await fitTimer('Restored timer')
    await page.clock.setFixedTime(new Date('2026-12-19T14:12Z'))
    await page.locator('#zones summary').tap()
    await page.fill('#zone-bounds', '85, 110')
    await bottom('Zone boundaries', '#zones form .zone-row')
    await tap('Save zones')
    await page.fill('#zone-bpm', '90')
    await bottom('Manual reading', '#zones .zone-clear')
    await tap('Show zone')
    await tap('Finish')
    await page.fill('[name=notes]', 'Morning session')
    await check('Finish session')
    await tap('Save session')
    await tap('Edit post')
    await page.fill('[name=caption]', 'A quiet start to the weekend')
    await page.selectOption('[name=visibility]', 'followers')
    await check('Edit post')
    assert.match(await page.innerText('#composeLabel'), /account/i)
    await tap('Save changes')

    await activeTab('feed')
    await bottom('Feed', '#social article:last-child .actions')
    const post = page.locator('#social article').filter({ hasText: 'A quiet start to the weekend' })
    await tap(/^Comments/, post)
    await page.getByLabel('Add a comment').fill('Great session!')
    await check('Feed comment')
    await tap('Post')
    await tap('Close')
    await tap('Share', post)
    await page.getByLabel('Workout text').waitFor()
    await check('Feed share preview')
    await tap('Close')
    await tap('Delete post', post)
    await check('Delete post')
    await tap('Close')
    await post.locator('.identity').tap()
    await check('Feed profile')
    await tap('Close')
    await tap('Insights')
    await activeTab('insights')
    await page.getByLabel('Time period').selectOption('28')
    await bottom('Insights', '#analysis article:last-child p')
    await tap('Home')
    await tap('View all →')
    await activeTab('activities')
    await check('Activities', { visible: ['#activityFilters'], atTop: true })
    assert.ok(await page.locator('#activityFilters button').evaluateAll(chips => {
      const boxes = chips.map(chip => chip.getBoundingClientRect())
      return boxes.every(box => box.width >= 44 && box.height >= 44 && box.top === boxes[0].top)
    }), 'Modality filters fit in one row with 44px touch targets')
    assert.equal(await page.locator('#activityList .viewRecap').count(), 4)
    await shot('activities')
    await bottom('Activities', '#activityList > :last-child')
    await tap('Contrast')
    await page.locator('#activityList .viewRecap').tap()
    assert.match(await page.innerText('#result'), /Contrast complete/)
    await check('Activity recap')
    await tap('Back to Activities')
    await activeTab('activities')
    assert.equal(await page.locator('#activityList .viewRecap').count(), 1)
    await tap('Home')
    await home('Return from Activities')

    for (const size of [{ width: height, height: width }, { width, height }]) {
      await page.setViewportSize(size)
      await page.waitForFunction(h => visualViewport.height === h, size.height)
      await check('After rotation', { width: size.width, visible: weekly, atTop: true })
    }
    if (cdp) {
      await cdp.send('Input.synthesizePinchGesture', {
        x: width / 2, y: height / 2, scaleFactor: 1.5, gestureSourceType: 'touch'
      })
      if (await page.evaluate(() => visualViewport.scale !== 1)) issues.push('Pinch zoom changed the scale')
      if (await page.locator('#app').evaluate(app => app.offsetHeight) !== height)
        issues.push('Layout resized while pinch zooming')
    }
    assert.deepEqual(issues, [])
  })
}
