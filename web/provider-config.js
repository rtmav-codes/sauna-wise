// Shared by the site, its Vite build and the offline preflight. Only the
// project origin and publishable key ever belong in a client bundle.
export function projectOrigin(raw, web) {
  // Inspect the input before URL normalization can hide userinfo or a path like /../.
  if (!/^https?:\/\/[^/?#@\\\s%*]+\/?$/.test(raw)) return null
  let url
  try { url = new URL(raw) } catch { return null }
  const loopback = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)
  return url.protocol === 'https:' || (web && loopback) ? url.origin : null
}

export function validPublishableKey(value) {
  return /^sb_publishable_[A-Za-z0-9_-]+$/.test(value ?? '')
}

// Only check variable names. Diagnostics must never include a supplied value.
export function riskyViteName(name) {
  if (/^VITE_.*OPEN[_-]?AI.*(KEY|TOKEN|SECRET)/i.test(name)) return true
  if (!/^VITE_(SUPABASE|GOOGLE|APPLE)_/i.test(name)) return false
  return /_(SECRET|SERVICE_ROLE|PRIVATE_KEY|SIGNING_KEY|P8|ACCESS_TOKEN|REFRESH_TOKEN|PASSWORD|DB_URL|DATABASE_URL|CREDENTIALS)(_|$)/i.test(name)
}

export function publicSettings(env) {
  if (Object.keys(env).some(riskyViteName)) {
    throw new Error('Remove private provider settings from VITE_ variables before building.')
  }
  const raw = env.VITE_SUPABASE_URL?.trim()
  const key = env.VITE_SUPABASE_PUBLISHABLE_KEY?.trim()
  // Both absent is intentional guest mode. Partial setup must fail before
  // Vite substitutes anything, including a private key pasted by mistake.
  if (raw === undefined && key === undefined) return null
  const origin = projectOrigin(raw, true)
  if (!origin || !validPublishableKey(key)) {
    throw new Error('Set VITE_SUPABASE_URL to the project origin and VITE_SUPABASE_PUBLISHABLE_KEY to its publishable key, or remove both for guest mode.')
  }
  return {origin, key}
}
