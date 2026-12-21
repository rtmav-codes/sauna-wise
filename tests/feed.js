import assert from 'node:assert/strict'
import { before, after, test } from 'node:test'
import { chromium } from 'playwright-core'
import { openTestSite } from './browser-site.js'

let browser
before(async () => { browser = await chromium.launch({ channel: 'chrome' }) })
after(async () => { await browser?.close() })

const button = (root, name) => root.getByRole('button', { name, exact: true })
const click = (root, name) => button(root, name).click()

function scenario(name, check) {
  for (const width of [375, 1280]) {
    test(`${name} at ${width}px`, async t => {
      // Each test gets an isolated account cache and sample feed.
      const page = await browser.newPage({ viewport: { width, height: 850 }, reducedMotion: 'reduce' })
      t.after(() => page.close())
      page.setDefaultTimeout(4000)
      const errors = []
      page.on('pageerror', error => errors.push(error.message))
      const feed = page.locator('#social')
      const cards = feed.getByRole('article')
      const maya = cards.filter({ hasText: '@maya.moves' })
      const dialog = feed.getByRole('dialog')
      async function openFeed() {
        await click(page.getByRole('navigation'), 'Feed')
        await button(feed, 'Discover').waitFor()
      }
      async function reload() {
        await page.reload()
        await openFeed()
      }

      await openTestSite(page)
      await click(page, 'Continue with Google')
      await page.selectOption('[name=unit]', 'C')
      await click(page, 'Save preferences')
      await openFeed()
      await check({ page, feed, cards, maya, dialog, reload })
      assert.deepEqual(errors, [])
    })
  }
}

scenario('Discover sample workouts and open a public profile', async ({ page, feed, cards, maya, dialog }) => {
  assert.equal(await button(feed, 'Discover').getAttribute('aria-pressed'), 'true')
  assert.match(await feed.getByRole('status').innerText(), /Local only · Sample/)
  assert.equal(await cards.count(), 3)
  for (const handle of ['@maya.moves', '@eli.north', '@nia.flow']) {
    await cards.filter({ hasText: handle }).waitFor()
  }
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'Feed overflows viewport')
  await click(maya, /Maya Chen/)
  assert.match(await dialog.innerText(), /@maya\.moves/)
  assert.match(await dialog.innerText(), /Sunday miles/)
  await click(dialog, 'Close')
})

async function emptyFollowing(feed, cards) {
  await click(feed, 'Following')
  assert.equal(await cards.count(), 0)
  await feed.getByText(/Follow someone in Discover/).waitFor()
}

scenario('Follow, filter and unfollow across reloads', async ({ feed, cards, maya, dialog, reload }) => {
  await emptyFollowing(feed, cards)
  await click(feed, 'Discover')
  await click(maya, /Maya Chen/)
  await click(dialog, 'Follow')
  await button(maya, 'Unfollow').waitFor()
  await reload()
  await click(feed, 'Following')
  assert.equal(await cards.count(), 1)
  await click(maya, 'Unfollow')
  assert.equal(await cards.count(), 0)
  await reload()
  await emptyFollowing(feed, cards)
})

scenario('Like and unlike persist with the correct count', async ({ maya, reload }) => {
  await click(maya, 'Like · 24')
  assert.equal(await button(maya, 'Unlike · 25').getAttribute('aria-pressed'), 'true')
  await reload()
  await click(maya, 'Unlike · 25')
  await reload()
  assert.equal(await button(maya, 'Like · 24').getAttribute('aria-pressed'), 'false')
})

scenario('Reject blank comments and retain posted text', async ({ maya, dialog, reload }) => {
  await click(maya, 'Comments · 0')
  const input = dialog.getByRole('textbox')
  await input.fill('   ')
  await click(dialog, 'Post')
  assert.match(await dialog.innerText(), /No comments yet/)
  const message = 'Great session <3'
  await input.fill(message)
  await click(dialog, 'Post')
  assert.equal(await input.inputValue(), '')
  assert.ok((await dialog.innerText()).includes(message))
  await click(dialog, 'Close')
  await reload()
  await click(maya, 'Comments · 1')
  assert.ok((await dialog.innerText()).includes(message))
})

scenario('Block removes a follow and unblock restores discovery only', async ({ feed, cards, maya, dialog, reload }) => {
  await click(maya, 'Follow')
  await click(maya, 'Post options')
  await click(dialog, 'Block @maya.moves')
  assert.equal(await maya.count(), 0)
  await reload()
  assert.equal(await cards.count(), 2)
  assert.equal(await maya.count(), 0)
  await click(feed, 'Unblock @maya.moves')
  await reload()
  await button(maya, 'Follow').waitFor()
  await emptyFollowing(feed, cards)
})

scenario('Report locally and undo across reloads', async ({ feed, maya, dialog, reload }) => {
  await click(maya, 'Post options')
  await click(dialog, 'Report post')
  assert.match(await feed.getByRole('status').innerText(), /Reported locally · Nothing sent/)
  await reload()
  await click(maya, 'Post options')
  await click(dialog, 'Undo report')
  await reload()
  await click(maya, 'Post options')
  await button(dialog, 'Report post').waitFor()
})
