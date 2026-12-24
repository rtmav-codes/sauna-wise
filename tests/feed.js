import assert from 'node:assert/strict'
import { before, after, test } from 'node:test'
import { chromium } from 'playwright-core'
import { journalKey, openTestSite } from './browser-site.js'

let browser
before(async () => { browser = await chromium.launch({ channel: 'chrome' }) })
after(async () => { await browser?.close() })

const button = (root, name) => root.getByRole('button', { name, exact: true })
const click = (root, name) => button(root, name).click()

function scenario(name, check) {
  for (const width of [375, 1280]) {
    test(`${name} at ${width}px`, async t => {
      const page = await browser.newPage({
        viewport: { width, height: 850 }, reducedMotion: 'reduce', locale: 'en-US', timezoneId: 'UTC'
      })
      t.after(() => page.close())
      page.setDefaultTimeout(4000)
      const errors = []
      page.on('pageerror', error => errors.push(error.message))
      const feed = page.locator('#social')
      const cards = feed.getByRole('article')
      const dialog = feed.getByRole('dialog')
      async function openFeed() {
        await click(page.getByRole('navigation'), 'Feed')
        await feed.locator('.sw-feed').waitFor()
        assert.doesNotMatch(await feed.innerText(), /sample|maya\.moves|eli\.north|nia\.flow/i)
      }
      async function reload() {
        await page.reload()
        await openFeed()
      }
      async function logWorkout() {
        await click(page, 'Steam room')
        await click(page, 'Log manually')
        await page.fill('[name=minutes]', '12')
        await page.fill('[name=t1]', '42')
        await page.fill('[name=notes]', 'Journal only')
        await click(page, 'Save session')
        await click(page, 'Return to main menu')
        await openFeed()
      }

      await page.clock.setFixedTime(new Date('2026-12-18T10:00Z'))
      await openTestSite(page)
      await click(page, 'Continue with Google')
      await page.selectOption('[name=unit]', 'C')
      await click(page, 'Save preferences')
      await check({ page, feed, cards, dialog, openFeed, logWorkout, reload })
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'Feed overflows viewport')
      assert.deepEqual(errors, [])
    })
  }
}

scenario('New accounts and running timers have an empty feed until saved', async ({ page, feed, cards, openFeed, reload }) => {
  await openFeed()
  assert.equal(await cards.count(), 0)
  assert.match(await feed.innerText(), /No workouts in your feed yet/)
  await click(page, 'Home')
  await click(page, 'Ice bath')
  await click(page, 'Start timer')
  await click(page, 'I understand, start timer')
  await page.clock.setFixedTime(new Date('2026-12-18T10:02:15Z'))
  await openFeed()
  assert.equal(await cards.count(), 0)
  await page.click('#activeRun')
  await click(page, 'Finish')
  await click(page, 'Save session')
  await click(page, 'Return to main menu')
  await openFeed()
  assert.equal(await cards.count(), 1)
  assert.match(await cards.innerText(), /Ice bath/)
  assert.match(await cards.innerText(), /02:15/)
  assert.match(await cards.innerText(), /Dec 18/)
  await reload()
  assert.equal(await cards.count(), 1)
})

scenario('Manual saves appear automatically and in workout date order after reload', async ({ page, feed, cards, logWorkout, reload }) => {
  await logWorkout()
  assert.equal(await cards.count(), 1)
  assert.match(await cards.innerText(), /Public/)
  assert.match(await cards.innerText(), /12:00/)
  assert.match(await cards.innerText(), /42°C/)
  assert.doesNotMatch(await feed.innerText(), /Journal only/)
  await click(page, 'Home')
  await page.clock.setFixedTime(new Date('2026-12-18T10:30Z'))
  await click(page, 'Sauna')
  await click(page, 'Log manually')
  await page.fill('[name=minutes]', '15')
  await click(page, 'Save session')
  await click(page, 'Return to main menu')
  await reload()
  assert.equal(await cards.count(), 2)
  assert.match(await cards.first().innerText(), /Sauna/)
  assert.match(await cards.last().innerText(), /Steam room/)
})

scenario('Delete survives reload, re-sharing from recap creates just one post', async ({ page, feed, cards, dialog, logWorkout, reload }) => {
  await logWorkout()
  await click(cards, 'Delete post')
  await click(dialog, 'Delete post')
  await reload()
  assert.equal(await cards.count(), 0)
  assert.match(await feed.innerText(), /No workouts in your feed yet/)
  await click(page, 'Home')
  await click(page, /View Steam room recap/)
  await click(page, 'Share workout')
  await page.selectOption('[name=visibility]', 'public')
  await page.fill('[name=caption]', 'Morning steam')
  await click(page, 'Share to feed')
  await cards.getByText('Morning steam').waitFor()
  await reload()
  assert.equal(await cards.count(), 1)
  assert.match(await cards.innerText(), /Morning steam/)
  assert.doesNotMatch(await cards.innerText(), /Journal only/)
  assert.match(await cards.innerText(), /42°C/)
  const journal = await page.evaluate(key => JSON.parse(localStorage.getItem(key)), journalKey)
  assert.equal(journal.posts.length, 1)
  assert.equal(journal.log.length, 1)
  assert.equal(journal.posts[0].date, journal.log[0].date)
  assert.equal(journal.hiddenPostIDs?.length ?? 0, 0)
  await cards.locator('.identity').click()
  assert.match(await dialog.innerText(), /Morning steam/)
  await click(dialog, 'Close')
  await click(cards, 'Delete post')
  await click(dialog, 'Delete post')
  await reload()
  assert.equal(await cards.count(), 0)
})

scenario('Likes and comments persist on a saved workout', async ({ cards, dialog, logWorkout, reload }) => {
  await logWorkout()
  await click(cards, 'Like · 0')
  await click(cards, 'Comments · 0')
  const input = dialog.getByRole('textbox')
  await input.fill('   ')
  await click(dialog, 'Post')
  assert.match(await dialog.innerText(), /No comments yet/)
  const message = 'Great session <3'
  await input.fill(message)
  await click(dialog, 'Post')
  assert.equal(await input.inputValue(), '')
  await click(dialog, 'Close')
  await reload()
  await click(cards, 'Unlike · 1')
  await click(cards, 'Comments · 1')
  assert.ok((await dialog.innerText()).includes(message))
  await click(dialog, 'Close')
  await reload()
  assert.equal(await button(cards, 'Like · 0').getAttribute('aria-pressed'), 'false')
})
