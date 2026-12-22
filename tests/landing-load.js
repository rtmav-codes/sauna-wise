// Run after pnpm build. Serve the production files in an isolated browser
// without a server, real callback, provider credentials or network access.
import assert from 'node:assert/strict'
import {existsSync} from 'node:fs'
import {resolve} from 'node:path'
import {chromium} from 'playwright-core'

const origin = 'https://saunawise.test'
const browser = await chromium.launch({channel:'chrome', args:['--host-resolver-rules=MAP * ~NOTFOUND']})
try {
  const page = await browser.newPage({offline:true, serviceWorkers:'block', reducedMotion:'reduce'})
  page.setDefaultTimeout(5000)
  let blocked = 0
  let failScripts = true
  const missing = []
  await page.route('**/*', route => {
    const request = route.request()
    const url = new URL(request.url())
    if (url.origin !== origin) return route.abort()
    const file = resolve('web/dist', url.pathname === '/' ? 'index.html' : '.' + url.pathname)
    if (!existsSync(file)) {
      missing.push(url.pathname)
      return route.fulfill({status:404})
    }
    if (failScripts && request.resourceType() === 'script') {
      blocked++
      return route.abort()
    }
    return route.fulfill({path:file})
  })

  await page.goto(origin + '/?error=access_denied&error_description=fixture_detail')
  assert.ok(blocked > 0, 'Expected to block the app bundle')
  const retry = page.getByRole('button', {name:'Try again', exact:true})
  await retry.waitFor({state:'visible'})
  assert.ok(await retry.evaluate(node => {
    const rect = node.getBoundingClientRect()
    return node.checkVisibility({opacityProperty:true, visibilityProperty:true}) &&
      rect.bottom > 0 && rect.top < innerHeight && rect.right > 0 && rect.left < innerWidth
  }), 'Keep the static shell visible in the viewport if JavaScript fails')
  failScripts = false
  await Promise.all([page.waitForEvent('load'), retry.click()])
  await page.getByRole('button', {name:'Continue with Google'}).waitFor()
  assert.equal(page.url(), origin + '/', 'Clear the failed callback on recovery')
  assert.doesNotMatch(await page.locator('body').innerText(), /fixture_detail/)
  assert.deepEqual(missing, [])
  console.log('The built page retained its shell and recovered the failed sign-in on reload.')
} finally {
  await browser.close()
}
