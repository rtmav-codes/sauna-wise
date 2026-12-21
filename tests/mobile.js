// Run against the guest pnpm dev server with node tests/mobile.js.
// Set MOBILE_SHOTS to a directory to save viewport screenshots.
import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { after, before, test } from 'node:test'
import { chromium } from 'playwright-core'

const origin = new URL(process.env.MOBILE_ORIGIN || 'http://127.0.0.1:4317').origin
assert.match(origin, /^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/)
const shots = process.env.MOBILE_SHOTS
let browser
before(async () => {
  if (shots) await mkdir(shots, { recursive: true })
  browser = await chromium.launch({ channel: 'chrome' })
})
after(async () => browser?.close())

// Run in the page so every measurement sees the same layout. A mobile browser
// can expand innerWidth to accommodate overflow, so compare to the device width.
function measure({ width, height, visible = [], atBottom, insets = { top: 0, bottom: 0 } }) {
  const issues = []
  const root = document.scrollingElement
  if (atBottom) window.scrollTo({ top: root.scrollHeight, behavior: 'instant' })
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
  if (atBottom) {
    if (Math.abs(root.scrollHeight - scrollY - height) > 1) issues.push('did not reach the bottom')
    if (bounds('#app > main').bottom >= nav.top) issues.push('navigation covers the end of main')
  }
  if (Math.abs(header.top) > 1 || Math.abs(nav.bottom - height) > 1)
    issues.push(`header top ${header.top}, navigation bottom ${nav.bottom}`)
  for (const id of ['bell', 'profile', 'home', 'feed', 'start', 'insights']) {
    const button = document.getElementById(id)
    const r = button.getBoundingClientRect()
    const bar = button.closest('nav') ? nav : header
    if (r.top < bar.top || r.bottom > bar.bottom || r.top <= insets.top || r.bottom >= height - insets.bottom)
      issues.push(`${id} outside safe bounds (${r.top}–${r.bottom})`)
    if (!button.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)))
      issues.push(`${id} is covered or offscreen`)
  }
  for (const selector of visible) {
    const target = bounds(selector)
    if (!target.height || target.top < header.bottom || target.bottom >= nav.top)
      issues.push(`${selector} at ${target.top}–${target.bottom} must clear bars at ${header.bottom}–${nav.top}`)
  }
  return issues
}

for (const [width, height] of [[390, 844], [320, 568]]) {
  test(`Guest phone layout at ${width}x${height}`, async t => {
    const page = await browser.newPage({
      viewport: { width, height }, isMobile: true, hasTouch: true, reducedMotion: 'reduce',
      locale: 'en-US', timezoneId: 'America/New_York'
    })
    t.after(() => page.close())
    page.setDefaultTimeout(5000)
    await page.route('**/*', route => new URL(route.request().url()).origin === origin
      ? route.continue() : route.abort())
    const cdp = await page.context().newCDPSession(page)
    const issues = []
    page.on('pageerror', e => issues.push(e.message))
    const tap = (name, root = page) => root.getByRole('button', { name, exact: true }).tap()
    const shot = async name => {
      if (!shots) return
      // Chrome briefly paints a native highlight over a tapped tab.
      await page.waitForTimeout(350)
      await page.screenshot({ path: join(shots, `${width}x${height}-${name}.png`) })
    }
    const check = async (screen, options) => {
      const problems = await page.evaluate(measure, { width, height, ...options })
      for (const problem of problems) issues.push(`${screen}: ${problem}`)
    }
    const bottom = (screen, last, insets) => check(screen, { visible: [last], atBottom: true, insets })

    await page.clock.setFixedTime(new Date('2026-12-19T14:00Z'))
    await page.goto(origin+'/?app=1')
    await page.waitForSelector('#guest')
    const viewport = await page.locator('meta[name=viewport]').getAttribute('content')
    assert.match(viewport, /maximum-scale\s*=\s*1(,|$)/)
    assert.match(viewport, /user-scalable\s*=\s*no/)
    assert.match(viewport, /viewport-fit\s*=\s*cover/)
    await check('Sign in')
    // Keep the guest choice and logo in the same shot on short screens.
    await page.locator('#guest').evaluate(el => {
      scrollBy({ top: Math.max(0, el.getBoundingClientRect().bottom + 8 - innerHeight), behavior: 'instant' })
    })
    await shot('sign-in')

    // The guest build omits email. Mount the real component without a provider
    // and exercise both form layouts without entering or submitting credentials.
    await page.evaluate(async () => {
      const { setupEmail } = await import('/email.js')
      setupEmail(document.querySelector('#signin'), {}, () => {})
    })
    await page.locator('[data-email-auth] summary').tap()
    await page.waitForSelector('#signin [name=email]')
    await page.waitForSelector('#signin [name=password]')
    await check('Email sign in')
    await tap('Create an account')
    await check('Email sign up')
    await page.locator('[data-email-auth] summary').tap()
    await tap('Continue as guest')
    await page.fill('[name=nickname]', 'Alex')
    await page.selectOption('[name=unit]', 'C')
    await page.fill('[name=goal]', '4')
    await check('Onboarding')
    await tap('Save preferences')
    await bottom('Empty Home', '#log')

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
    }
    await tap('Home')
    const weekly = ['#welcome', '#stats', '#total', '#chart', '#count']
    await check('Home', { visible: [...weekly, '#modes'] })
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

    const insets = { top: 47, bottom: 34 }
    await cdp.send('Emulation.setSafeAreaInsetsOverride', { insets })
    await tap('Home')
    await check('Weekly chart with safe areas', { visible: weekly, insets })
    await bottom('Home with safe areas', '#log .row:last-child', insets)
    await cdp.send('Emulation.setSafeAreaInsetsOverride', { insets: {} })
    await tap('Notifications')
    await check('Notifications')
    await tap('Close')
    await tap('Profile')
    await check('Profile')
    await tap('Edit profile')
    await page.fill('[name=username]', 'alex.river')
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
    await check('Start', { visible: ['#title', '#modes'] })
    await shot('start')
    await bottom('Start', '#modes button:last-child')
    await tap('Contrast')
    await bottom('Timer setup', '#actions')
    await tap('Start timer')
    await check('Timer warning')
    await tap('I understand, start timer')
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
    await tap('Share workout')
    await page.fill('[name=caption]', 'A quiet start to the weekend')
    await page.selectOption('[name=visibility]', 'followers')
    await check('Share workout')
    assert.match(await page.innerText('#composeLabel'), /local/i)
    await tap('Share to feed')

    await bottom('Feed', '#social article:last-child .actions')
    const post = page.locator('#social article').last()
    await tap(/^Comments/, post)
    await page.getByLabel('Add a local comment').fill('Great session!')
    await check('Feed comment')
    await tap('Post')
    await tap('Close')
    await tap('Share', post)
    await page.getByLabel('Workout text').waitFor()
    await check('Feed share preview')
    await tap('Close')
    await tap('Post options', post)
    await check('Post options')
    await tap('Close')
    await post.locator('.identity').tap()
    await check('Feed profile')
    await tap('Follow', page.locator('#social dialog'))
    await tap('Following')
    await bottom('Following', '#social article:last-child .actions')
    await tap('Insights')
    await page.getByLabel('Time period').selectOption('28')
    await bottom('Insights', '#log .row:last-child')
    await tap('View all →')
    await bottom('History', '#log .row:last-child')
    await tap('Home')

    await cdp.send('Input.synthesizePinchGesture', {
      x: width / 2, y: height / 2, scaleFactor: 1.5, gestureSourceType: 'touch'
    })
    if (await page.evaluate(() => visualViewport.scale !== 1)) issues.push('Pinch zoom changed the scale')
    assert.deepEqual(issues, [])
  })
}
