import {callback} from './callback.js'

// The root remains the provider return URL. Consume callback parameters before
// loading any other assets, including when a guest journal already exists.
function openApp() {
  const query = new URLSearchParams(location.search)
  if (callback || query.get('app') === '1' || navigator.standalone ||
      matchMedia('(display-mode: standalone)').matches) return true

  try {
    return localStorage.getItem('sw.guest') === 'yes' ||
      Object.keys(localStorage).some(key => /^sb-.+-auth-token$/.test(key))
  } catch {
    return false
  }
}

async function start() {
  if (openApp()) {
    await import('./app.js')
    document.body.hidden = false
    return
  }

  // Reuse the standalone landing document without redirecting, loading the
  // account SDK or mixing the two pages' styles.
  const [{default: html}] = await Promise.all([
    import('./landing/index.html?raw'), import('./landing/landing.css')
  ])
  const page = new DOMParser().parseFromString(html, 'text/html')
  document.title = page.title
  document.body.replaceWith(page.body)
  await import('./landing/landing.js')
  // Back may restore the cached home page after a visitor started a journal.
  window.addEventListener('pageshow', event => {
    if (event.persisted && openApp()) location.reload()
  })
}

start().catch(() => {
  // A previous deployment's lazy chunks may have expired between visits.
  const message = document.createElement('p')
  message.textContent = 'SaunaWise couldn’t load. Check your connection and try again.'
  const retry = document.createElement('button')
  retry.textContent = 'Try again'
  retry.onclick = () => location.reload()
  const about = document.createElement('a')
  about.href = '/landing/'
  about.textContent = 'About SaunaWise'
  document.body.replaceChildren(message, retry, ' ', about)
  document.body.hidden = false
})
