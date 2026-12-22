// Run pnpm test:landing against local pnpm dev. Set LANDING_SHOTS to a directory for screenshots.
import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { after, before, test } from 'node:test'
import { chromium } from 'playwright-core'

const origin = new URL(process.env.LANDING_ORIGIN || 'http://127.0.0.1:4317').origin
assert.match(origin, /^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/)
const shots = process.env.LANDING_SHOTS
let browser
before(async () => {
  if (shots) await mkdir(shots, { recursive: true })
  browser = await chromium.launch({
    channel: 'chrome',
    args: ['--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1']
  })
})
after(async () => browser?.close())

async function newPage(t, options = {}) {
  const context = await browser.newContext({
    baseURL: origin, serviceWorkers: 'block', reducedMotion: 'reduce', ...options
  })
  context.setDefaultTimeout(12000)
  const errors = []
  context.on('weberror', error => errors.push(error.error().message))
  context.on('response', response => {
    if (response.status() >= 400) errors.push(`${response.status()} ${response.url()}`)
    // A missing asset can get the SPA's index.html with status 200.
    if (response.ok() && response.request().resourceType() === 'image' &&
        !response.headers()['content-type']?.startsWith('image/')) errors.push(response.url())
  })
  context.on('requestfailed', request => {
    if (new URL(request.url()).origin !== origin) return
    const reason = request.failure().errorText
    if (reason !== 'net::ERR_ABORTED') errors.push(`${reason} ${request.url()}`)
  })
  // Even a configured build must never send a synthetic callback to a provider.
  await context.route('**/*', route => {
    const request = route.request()
    if (new URL(request.url()).origin === origin) return route.continue()
    if (!['fetch', 'xhr'].includes(request.resourceType())) errors.push('Blocked external ' + request.resourceType())
    return route.abort('blockedbyclient')
  })
  await context.routeWebSocket(url => url.origin !== origin.replace('http:', 'ws:'), socket => socket.close())
  t.after(async () => {
    await context.close()
    assert.deepEqual(errors, [])
  })
  return context.newPage()
}

const openApp = root => root.getByRole('link', { name: 'Open app', exact: true })

async function landing(page, path) {
  await page.goto(path)
  await page.getByRole('tablist', { name: 'Session modes' }).waitFor()
  const hrefs = await openApp(page).evaluateAll(links => links.map(link => link.getAttribute('href')))
  assert.ok(hrefs.length && hrefs.every(href => href === '/?app=1'), `Open app links: ${hrefs}`)
  assert.equal(await page.isVisible('#signin'), false)
}

async function signIn(page) {
  await page.locator('#signin #guest').waitFor()
}

// Also run against Vite preview. A missing production gesture handler can be
// masked by Chrome honoring the viewport even when no JavaScript runs.
test('Both landing routes, sign-in and the journal keep touch zoom off', async t => {
  const page = await newPage(t, { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })
  const cdp = await page.context().newCDPSession(page)
  async function checkGestures() {
    const viewport = await page.locator('meta[name=viewport]').getAttribute('content')
    assert.match(viewport, /maximum-scale=1,\s*user-scalable=no,\s*viewport-fit=cover/)
    for (const type of ['gesturestart', 'gesturechange', 'gestureend']) {
      const canceled = await page.evaluate(type => !document.dispatchEvent(new Event(type, {cancelable:true})), type)
      assert.ok(canceled, type + ' must be canceled on ' + new URL(page.url()).pathname)
    }
    const touch = { x: 16, y: 180, gestureSourceType: 'touch' }
    await cdp.send('Input.synthesizePinchGesture', { ...touch, x: 195, scaleFactor: 1.5 })
    assert.equal(await page.evaluate(() => visualViewport.scale), 1)
    await cdp.send('Input.synthesizeTapGesture', { ...touch, tapCount: 2 })
    assert.equal(await page.evaluate(() => visualViewport.scale), 1)
  }
  for (const path of ['/', '/landing/']) {
    await landing(page, path)
    await checkGestures()
  }
  await openApp(page.locator('.hero')).tap()
  await signIn(page)
  await checkGestures()
  await page.getByRole('button', { name: 'Continue as guest' }).tap()
  await page.selectOption('[name=unit]', 'C')
  await page.getByRole('button', { name: 'Save preferences' }).tap()
  await page.locator('#welcome').waitFor()
  await checkGestures()
})

async function directSignIn(page, suffix = '') {
  const visits = []
  page.on('request', request => {
    if (request.isNavigationRequest()) visits.push(new URL(request.url()).pathname)
  })
  await page.goto('/' + suffix)
  await signIn(page)
  assert.deepEqual(visits, ['/'])
  assert.equal(page.url(), origin + '/')
  if (suffix) {
    const outcome = suffix.startsWith('?code=')
      ? /not configured|could not finish/
      : /not configured|canceled or unsuccessful/
    assert.match(await page.innerText('#authInfo'), outcome)
  }
}

test('A new visitor can open the app and return directly to their guest journal', async t => {
  const page = await newPage(t)
  await landing(page, '/')
  await openApp(page.locator('.hero')).click()
  await signIn(page)
  await page.getByRole('button', { name: 'Continue as guest' }).click()
  await page.fill('[name=nickname]', 'Alex')
  await page.selectOption('[name=unit]', 'C')
  await page.getByRole('button', { name: 'Save preferences' }).click()
  await page.locator('#modal').waitFor({ state: 'hidden' })

  // Going back to the page the visitor opened is different from a fresh visit.
  await page.goBack()
  await openApp(page.locator('.hero')).waitFor()
  assert.equal(page.url(), origin + '/')
  await page.goForward()
  await page.locator('#welcome').waitFor()

  // A new tab shares the journal but has no app query or session storage.
  const returning = await page.context().newPage()
  await returning.goto('/')
  await returning.locator('#welcome').waitFor()
  assert.match(await returning.innerText('#greeting'), /Alex/)
  // A provider callback must still reach auth when a guest journal exists.
  await directSignIn(returning, '?code=test')
  await returning.reload()
  await signIn(returning)
  await returning.locator('#guest').click()
  await returning.reload()
  await returning.locator('#welcome').waitFor()
})

test('A failed sign-in stays on sign-in through reload and history traversal', async t => {
  const page = await newPage(t)
  await landing(page, '/')
  await page.locator('.explore').click()
  await page.waitForURL('/#modes')
  await page.evaluate(() => localStorage.setItem('sw.guest', 'yes'))
  await directSignIn(page, '?error=access_denied&state=private&code=unused#access_token=private')
  assert.deepEqual(await page.evaluate(() => history.state), { swCallback: true })
  await page.reload()
  await signIn(page)
  await page.goBack()
  await openApp(page.locator('#modes')).waitFor()
  assert.equal(page.url(), origin + '/#modes')
  await page.waitForFunction(() => document.getElementById('modes').getBoundingClientRect().top < innerHeight)
  await page.goForward()
  await signIn(page)
  assert.equal(page.url(), origin + '/')
})

for (const [name, chunk, path] of [
  ['entry', /\/(entry|assets\/index-[^/]+)\.js(\?.*)?$/, '/?error=access_denied&state=private'],
  ['app', /\/(assets\/)?app(-[^/]+)?\.js(\?.*)?$/, '/?app=1'],
  ['landing', /\/(landing\/landing|assets\/landing-[^/]+)\.js(\?.*)?$/, '/']
]) {
  test(`A failed ${name} download leaves a working retry and landing link`, async t => {
    const page = await newPage(t)
    let leaked = false
    page.on('request', request => {
      if (request.headers().referer?.includes('private')) leaked = true
    })
    // A production build may preload the chunk before importing it.
    await page.route(chunk, route => route.abort('aborted'))
    await page.goto(path)
    const about = page.getByRole('link', { name: 'About SaunaWise' })
    await about.waitFor()
    assert.equal(await about.getAttribute('href'), '/landing/')
    await page.unroute(chunk)
    await page.getByRole('button', { name: 'Try again' }).click()
    if (name === 'landing') await openApp(page.locator('.hero')).waitFor()
    else await signIn(page)
    if (name === 'entry') assert.equal(page.url(), origin + '/')
    assert.equal(leaked, false)
  })
}

test('A browser storage error after the splash leaves a working retry', async t => {
  const page = await newPage(t)
  await page.addInitScript(() => {
    if (sessionStorage.getItem('simulatedFailure')) return
    sessionStorage.setItem('simulatedFailure', 'yes')
    const read = Storage.prototype.getItem
    Storage.prototype.getItem = function (key) {
      if (key === 'sw.guest') throw new Error('Storage temporarily unavailable')
      return read.call(this, key)
    }
  })
  await page.goto('/?app=1')
  await page.getByRole('button', { name: 'Try again' }).click()
  await signIn(page)
})

test('A mock Supabase session bypasses marketing in a new tab', async t => {
  const page = await newPage(t)
  await landing(page, '/landing/')
  await page.evaluate(() => {
    // This key cannot be a hosted project's DNS label.
    localStorage.setItem('sb-landing_test_only-auth-token', JSON.stringify({ access_token: 'test' }))
  })
  await directSignIn(await page.context().newPage())
})

test('Home Screen launch with navigator.standalone bypasses marketing', async t => {
  const page = await newPage(t)
  await page.addInitScript(() => Object.defineProperty(navigator, 'standalone', { value: true }))
  await directSignIn(page)
})

test('Standalone launch opens sign-in directly', async t => {
  const page = await newPage(t)
  await page.addInitScript(() => {
    const match = window.matchMedia.bind(window)
    window.matchMedia = query => match(/display-mode\s*:\s*standalone/.test(query) ? 'all' : query)
  })
  await directSignIn(page)
})

for (const callback of ['?code=test', '?sb_flow_id=test', '?error_description=test', '#error=access_denied', '#access_token=test']) {
  test(`OAuth callback ${callback} reaches sign-in and is cleared`, async t => {
    await directSignIn(await newPage(t), callback)
  })
}

async function checkLayout(page, width) {
  const issues = await page.evaluate(async width => {
    await document.fonts.ready
    const issues = []
    const root = document.scrollingElement
    // Mobile Chrome may expand the viewport to fit overflowing content.
    if (innerWidth !== width || root.scrollWidth > width)
      issues.push(`expected ${width}, viewport ${innerWidth}, document ${root.scrollWidth}`)
    for (const control of document.querySelectorAll('a[href="/?app=1"], nav a, button')) {
      const box = control.getBoundingClientRect()
      if (box.width && (box.left < -0.5 || box.right > width + 0.5))
        issues.push(`${control.textContent.trim()} outside viewport`)
    }
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) {
      if (getComputedStyle(root).scrollBehavior === 'smooth') issues.push('smooth scrolling')
      for (const animation of document.getAnimations()) {
        if (animation.playState === 'running' && animation.effect.getComputedTiming().endTime > 1)
          issues.push(animation.animationName || animation.transitionProperty || 'running animation')
      }
    }
    return issues
  }, width)
  assert.deepEqual(issues, [])
}

async function brokenImages(page) {
  for (const image of await page.locator('img[loading="lazy"]:visible').all())
    if (!await image.evaluate(img => img.complete)) await image.scrollIntoViewIfNeeded()
  await page.waitForFunction(() => [...document.images].every(img => img.complete || !img.getClientRects().length))
  return page.locator('img:visible').evaluateAll(images =>
    images.filter(img => !img.naturalWidth).map(img => img.currentSrc || img.outerHTML))
}

async function checkNavigation(page, activate, width) {
  const menu = page.locator('nav button')
  for (const id of ['watch', 'faq', 'modes']) {
    if (await menu.isVisible()) {
      await activate(menu)
      assert.equal(await menu.getAttribute('aria-expanded'), 'true')
      await checkLayout(page, width)
    }
    await activate(page.locator(`nav a[href="#${id}"]`))
    await page.waitForFunction(id => {
      const rect = document.getElementById(id).getBoundingClientRect()
      return location.hash === '#' + id && rect.top < innerHeight && rect.bottom > 0
    }, id)
    if (await menu.isVisible()) assert.equal(await menu.getAttribute('aria-expanded'), 'false')
    if (id === 'faq') {
      await activate(page.locator('#faq summary').first())
      await page.locator('#faq details[open] p').waitFor()
    }
  }
}

// Exercise each CTA once across the fresh root and the three landing viewports.
for (const [width, height, cta] of [[1440, 900, 'header'], [390, 844, 'footer'], [320, 568, '#modes']]) {
  test(`Landing navigation, artwork and modes at ${width}x${height}`, async t => {
    const mobile = width < 600
    const activate = control => mobile ? control.tap() : control.click()
    const page = await newPage(t, {
      viewport: { width, height }, isMobile: mobile, hasTouch: mobile,
      reducedMotion: width === 320 ? 'reduce' : 'no-preference'
    })
    await landing(page, '/landing/')
    await checkLayout(page, width)
    const broken = await brokenImages(page)
    if (shots && width !== 320) {
      await page.evaluate(async () => {
        scrollTo({ top: 0, behavior: 'instant' })
        const animations = document.getAnimations().filter(a => a.effect.getComputedTiming().endTime !== Infinity)
        await Promise.allSettled(animations.map(a => a.finished))
      })
      const base = join(shots, `landing-${width}x${height}`)
      await page.screenshot({ path: base + '.png' })
      await page.screenshot({ path: base + '-full.png', fullPage: true })
    }
    await checkNavigation(page, activate, width)

    assert.equal(await page.getByRole('tab').count(), 4)
    for (const name of ['Sauna', 'Steam room', 'Ice bath', 'Contrast']) {
      const tab = page.getByRole('tab', { name, exact: true })
      await activate(tab)
      assert.equal(await page.getByRole('tab', { selected: true }).count(), 1)
      assert.equal(await tab.getAttribute('aria-selected'), 'true')
      const panel = await page.getByRole('tabpanel').getAttribute('id')
      assert.equal(panel, await tab.getAttribute('aria-controls'))
      assert.equal(await page.locator('.scenes').getAttribute('data-mode'), panel)
      assert.equal(await page.getByRole('slider').isVisible(), name === 'Contrast')
      await checkLayout(page, width)
    }
    await activate(openApp(page.locator(cta)))
    await signIn(page)
    assert.deepEqual(broken, [])
  })
}
