import assert from 'node:assert/strict'
import test from 'node:test'
import {chromium} from 'playwright-core'
import {openTestSite} from './browser-site.js'

for (const width of [375, 1280]) {
  test(`Account profile in Chrome at ${width}px`, async t => {
    const browser = await chromium.launch({channel:'chrome'})
    t.after(() => browser.close())
    const page = await browser.newPage({viewport:{width,height:850}, reducedMotion:'reduce'})
    page.setDefaultTimeout(5000)
    const button = name => page.getByRole('button',{name,exact:true})
    const click = name => button(name).click()
    const dialog = page.locator('dialog[open]:not(#profileSheet)')
    const profile = page.locator('#account')
    const username = dialog.getByLabel('Username')
    const visibility = dialog.getByLabel('Profile visibility')
    const photo = root => root.locator('.sw-portrait img')
    const reloadProfile = async () => {
      await page.reload()
      await click('Profile')
    }

    await openTestSite(page)
    await click('Continue with Google')
    await dialog.locator('[name=unit]').selectOption('C')
    await click('Save preferences')
    await click('Notifications')
    assert.match(await dialog.innerText(), /No activity yet/)
    await click('Close')

    await click('Sauna')
    await click('Log manually')
    await dialog.getByLabel('Minutes').fill('12')
    await dialog.getByLabel('Notes').fill('Private journal entry')
    await click('Save session')
    await click('Return to main menu')
    await click('Profile')
    await profile.getByRole('button',{name:/Notifications/}).click()
    assert.match(await dialog.innerText(), /Session saved\s+Sauna · 12 min/)
    await click('Mark all as read')
    await page.reload()
    await click('Notifications')
    assert.match(await dialog.innerText(), /Session saved/)
    assert.ok(await button('All caught up').isDisabled())
    await click('Close')

    await click('Profile')
    assert.equal(await profile.locator('.sw-badge').innerText(), 'Private')
    await click('Edit profile')
    await username.fill('@invalid')
    await click('Save changes')
    assert.ok(await username.evaluate(input => !input.validity.valid))
    await username.fill('river.stone_7')
    await dialog.getByLabel('Display name').fill('River Stone')
    await dialog.getByLabel('Bio').fill('Cold dips & hot saunas')
    const png = await page.evaluate(() => {
      const canvas = document.createElement('canvas')
      const ctx = canvas.getContext('2d')
      ctx.fillStyle = 'teal'
      ctx.fillRect(0,0,canvas.width,canvas.height)
      return canvas.toDataURL().split(',')[1]
    })
    const [picker] = await Promise.all([page.waitForEvent('filechooser'), click('Choose photo')])
    await picker.setFiles({name:'portrait.png',mimeType:'image/png',buffer:Buffer.from(png,'base64')})
    const avatar = await photo(dialog).getAttribute('src')
    await click('Save changes')
    await reloadProfile()

    async function checkIdentity(root) {
      for (const text of ['River Stone','@river.stone_7','Cold dips & hot saunas']) {
        await root.getByText(text,{exact:true}).waitFor()
      }
      await photo(root).waitFor()
      await photo(root).evaluate(img => img.decode())
      assert.equal(await photo(root).getAttribute('src'), avatar)
    }
    await checkIdentity(profile)
    for (const [label,message] of [
      ['Followers', /Only followers can see this profile/],
      ['Public', /Anyone can see this profile/],
      ['Private', /Your profile is private/],
    ]) {
      await click('Settings')
      await visibility.selectOption({label})
      await click('Save visibility')
      await reloadProfile()
      assert.equal(await profile.locator('.sw-badge').innerText(), label)
      await click('Settings')
      assert.equal(await visibility.inputValue(), label.toLowerCase())
      await click('Close')
      await click('Public preview')
      await checkIdentity(dialog)
      const preview = await dialog.innerText()
      assert.match(preview, message)
      assert.match(preview, /0 public posts/)
      assert.doesNotMatch(preview, /Private journal entry/)
      await click('Close')
    }

    await click('Edit profile')
    // Fail one write and verify that dismissing the editor discards the failed edit.
    await username.fill('unsaved_handle')
    await page.evaluate(() => {
      const original = Storage.prototype.setItem
      Storage.prototype.setItem = function () {
        Storage.prototype.setItem = original
        throw new DOMException('Storage full', 'QuotaExceededError')
      }
    })
    await click('Save changes')
    assert.match(await dialog.getByRole('alert').innerText(), /Could not save/)
    await click('Close')
    await click('Edit profile')
    assert.equal(await username.inputValue(), 'river.stone_7')
    await username.fill('new_handle')
    await click('Remove')
    await click('Save changes')
    await reloadProfile()
    await profile.getByText('@new_handle',{exact:true}).waitFor()
    assert.equal(await photo(profile).count(), 0)
    assert.equal(await profile.locator('.sw-portrait').innerText(), 'RS')

    await click('Settings')
    await click('Sign out')
    await button('Continue with Google').waitFor()
    await page.reload()
    await button('Continue with Apple').waitFor()
    assert.equal(await page.locator('#guest').count(), 0)
    assert.equal(await page.locator('#app').isVisible(), false)
  })
}
