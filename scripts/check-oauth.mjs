// Exercise the actual web build in a fresh browser. Only the public Supabase
// settings read is allowed off-site. Stop the redirect before provider consent.
import {fileURLToPath} from 'node:url'
import {chromium} from 'playwright-core'
import {projectOrigin,validPublishableKey} from '../web/provider-config.js'

export const hostedSite = 'https://sauna-wise.vercel.app/'
const localSite = 'http://127.0.0.1:4317/'

export async function checkProvider(page, site, provider) {
  const origin = new URL(site).origin
  let project, handoff
  await page.route('**/*', route => {
    const req = route.request()
    const url = new URL(req.url())
    if (url.origin === origin) return route.fallback()
    if (req.method() === 'GET' && url.pathname === '/auth/v1/settings' &&
        validPublishableKey(req.headers().apikey) && projectOrigin(url.origin, site === localSite)) {
      project = url.origin
      return route.fallback()
    }
    if (url.origin === project && url.pathname === '/auth/v1/authorize' && req.isNavigationRequest()) {
      handoff = url.searchParams
      return route.fulfill({contentType:'text/html', body:'<main id="handoff">Stopped before consent</main>'})
    }
    return route.abort()
  })
  const response = await page.goto(site, {waitUntil:'domcontentloaded'})
  if (!response?.ok() || page.url() !== site) return 'Check that the site loads without a redirect.'
  const button = page.locator('#'+provider)
  const openApp = page.locator('a[href="/?app=1"]').first()
  await button.or(openApp).waitFor()
  if (await openApp.isVisible()) await openApp.click()
  await button.waitFor()
  if (await button.isDisabled() || /not configured/i.test(await page.innerText('#authInfo'))) {
    return 'Set both VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY and rebuild the site.'
  }
  await button.click()
  const outcome = page.locator('#handoff').or(page.locator('#authInfo').filter({hasText:/not enabled|could not start/i}))
  await outcome.waitFor()
  if (!handoff) {
    return /not enabled/i.test(await outcome.innerText())
      ? 'Enable this provider in Supabase Authentication.'
      : 'Check Supabase connectivity and the public project URL and publishable key.'
  }
  if (handoff.get('provider') !== provider || handoff.get('redirect_to') !== site ||
      handoff.get('code_challenge_method') !== 's256' || !handoff.get('code_challenge')) {
    return 'Check the provider, exact return URL and PKCE challenge.'
  }
  return null
}

async function main(args) {
  if (args.some(arg => !['--google','--apple','--local'].includes(arg))) {
    console.error('Usage: pnpm check:oauth [--local] [--google] [--apple]')
    process.exitCode = 2
    return
  }
  const site = args.includes('--local') ? localSite : hostedSite
  const selected = ['google','apple'].filter(name => args.includes('--'+name))
  console.log('Checking '+site+' up to the provider handoff. Consent and account access still require a real sign-in.')
  const browser = await chromium.launch({channel:'chrome'})
  try {
    for (const provider of selected.length ? selected : ['google','apple']) {
      const page = await browser.newPage({reducedMotion:'reduce',serviceWorkers:'block'})
      page.setDefaultTimeout(15000)
      try {
        const error = await checkProvider(page, site, provider)
        console.log(provider+' · '+(error ?? 'Provider enabled, PKCE and return URL verified.'))
        if (error) process.exitCode = 1
      } catch {
        console.error(provider+' · Could not verify the sign-in screen or public settings. Check the site and network.')
        process.exitCode = 1
      } finally {
        await page.close()
      }
    }
  } finally {
    await browser.close()
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch(() => {
    console.error('Could not complete the check. Make sure Chrome is installed.')
    process.exitCode = 1
  })
}
