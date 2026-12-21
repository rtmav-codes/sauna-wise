// Offline only. Keep diagnostics independent of supplied values and URL parser errors.
function projectOrigin(raw, web) {
  // Inspect the input before URL normalization can hide userinfo or a path like /../.
  if (!/^https?:\/\/[^/?#@\\\s%*]+\/?$/.test(raw)) return null
  const url = URL.parse(raw)
  if (!url) return null
  const loopback = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)
  return url.protocol === 'https:' || (web && loopback) ? url.origin : null
}

function fail(message) {
  console.error(message)
  process.exitCode = 1
}

// Inspect only the names of extra settings. Never echo arbitrary names or values.
function riskyViteName(name) {
  if (/^VITE_.*OPENAI.*(KEY|TOKEN|SECRET)/i.test(name)) return true
  if (!/^VITE_(SUPABASE|GOOGLE|APPLE)_/i.test(name)) return false
  return /_(SECRET|SERVICE_ROLE|PRIVATE_KEY|SIGNING_KEY|P8|ACCESS_TOKEN|PASSWORD|DB_URL|DATABASE_URL|CREDENTIALS)(_|$)/i.test(name)
}

function checkPair(label, required) {
  const web = label === 'Web'
  const prefix = web ? 'VITE_SUPABASE_' : 'SUPABASE_'
  const urlName = prefix + 'URL'
  const keyName = prefix + 'PUBLISHABLE_KEY'
  const raw = process.env[urlName]?.trim()
  const key = process.env[keyName]?.trim()
  if (!required && raw === undefined && key === undefined) {
    console.log(label + ' settings absent. Guest mode only.')
    return
  }

  const origin = raw && projectOrigin(raw, web)
  const validKey = /^sb_publishable_[A-Za-z0-9_-]+$/.test(key ?? '')
  if (!raw) fail(urlName + ' is missing or blank.')
  else if (!origin) fail(urlName + ' needs a bare HTTPS project origin.' +
    (web ? ' HTTP is allowed only for local loopback.' : ''))
  if (!key) fail(keyName + ' is missing or blank.')
  else if (!validKey) fail(keyName + ' needs a current Supabase publishable key.')
  if (origin && validKey) {
    console.log(label + ' public settings passed format checks.')
    return {origin, key}
  }
}

const [target, ...extra] = process.argv.slice(2)
if (extra.length || ![undefined, '--web', '--iphone', '--both'].includes(target)) {
  console.error('Run node scripts/check-provider-config.mjs [--web | --iphone | --both]')
  process.exitCode = 2
} else {
  const required = target !== undefined
  const web = target !== '--iphone' && checkPair('Web', required)
  const iphone = target !== '--web' && checkPair('iPhone', required)
  if (web && iphone) {
    if (web.origin !== iphone.origin) fail('Project origins differ. Verify the project or check each client separately.')
    else if (web.key !== iphone.key) console.warn('Publishable keys differ. Confirm both belong to the same project.')
  }

  if (target !== '--iphone' && Object.keys(process.env).some(riskyViteName)) {
    fail('Remove suspected private provider settings from the Vite environment before building.')
  }

  console.log('Offline only. Verify these separately using docs/SIGN_IN.md')
  console.log('[ ] Supabase project, signup policy, app redirects and web database access')
  console.log('[ ] Google web client, audience, scopes and callback')
  console.log('[ ] Apple eligibility, Services ID, return URL and secret renewal date')
  console.log('[ ] Provider toggles, cancel, retry, successful return and sign-out on each client')
}
