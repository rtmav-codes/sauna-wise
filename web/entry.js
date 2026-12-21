import {callback} from './callback.js'
import './gestures.js'

// The root remains the provider return URL. Consume callback parameters before
// loading any other assets, including when a guest journal already exists.
function openApp() {
  const query = new URLSearchParams(location.search)
  if (callback || query.get('app') === '1' || navigator.standalone ||
      matchMedia('(display-mode: standalone)').matches) return true

  // Back should return to the landing page even if Open app started a journal.
  // A new visit or an explicit reload still checks the current sign-in state.
  // A jump to a landing section creates its own history entry without state.
  const traversing = performance.getEntriesByType('navigation')[0]?.type === 'back_forward'
  if (traversing && (history.state?.swLanding || location.hash)) return false

  try {
    return localStorage.getItem('sw.guest') === 'yes' ||
      Object.keys(localStorage).some(key => /^sb-.+-auth-token$/.test(key))
  } catch {
    return false
  }
}

const recovery = document.getElementById('recovery')
async function start() {
  if (openApp()) {
    const {ready} = await import('./app.js')
    recovery.remove()
    document.getElementById('intro').hidden = false
    // Show the splash while the journal opens. A rejected startup still gets recovery.
    return ready
  }

  // Reuse the standalone landing document without redirecting, loading the
  // account SDK or mixing the two pages' styles.
  const [{default: html}] = await Promise.all([
    import('./landing/index.html?raw'), import('./landing/landing.css')
  ])
  const page = new DOMParser().parseFromString(html, 'text/html')
  document.title = page.title
  document.body.replaceWith(page.body)
  history.replaceState({...history.state, swLanding: true}, '')
  await import('./landing/landing.js')
  // The browser may have tried to position the section before it was mounted.
  if (location.hash) document.getElementById(location.hash.slice(1))?.scrollIntoView({behavior: 'instant'})
}

start().catch(() => {
  recovery.style.animation = 'none'
  document.body.replaceChildren(recovery)
})
