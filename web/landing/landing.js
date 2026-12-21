import '../gestures.js'

// The entry module can also mount the landing body after the document loads.
const menu = document.querySelector('.menu-toggle')
const links = document.getElementById('section-links')
const menuOpen = () => menu.getAttribute('aria-expanded') === 'true'

menu.hidden = false
menu.addEventListener('click', () => menu.setAttribute('aria-expanded', String(!menuOpen())))
document.addEventListener('click', event => {
  if (menuOpen() && !menu.contains(event.target)) menu.setAttribute('aria-expanded', 'false')
})
document.addEventListener('focusin', event => {
  if (menuOpen() && event.target !== menu && !links.contains(event.target)) {
    menu.setAttribute('aria-expanded', 'false')
  }
})
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && menuOpen()) {
    menu.setAttribute('aria-expanded', 'false')
    menu.focus()
  }
})

const tabList = document.querySelector('.tabs')
const tabs = [...tabList.querySelectorAll('[role="tab"]')]
const scenes = document.querySelector('.scenes')
const comparison = scenes.querySelector('.comparison')
const slider = comparison.querySelector('input')

function selectMode(tab) {
  const mode = tab.getAttribute('aria-controls')
  for (const item of tabs) {
    const selected = item === tab
    item.setAttribute('aria-selected', String(selected))
    item.tabIndex = selected ? 0 : -1
    document.getElementById(item.getAttribute('aria-controls')).hidden = !selected
  }
  scenes.dataset.mode = mode
  comparison.hidden = mode !== 'contrast'
}

for (const [index, tab] of tabs.entries()) {
  const panel = document.getElementById(tab.getAttribute('aria-controls'))
  panel.setAttribute('role', 'tabpanel')
  panel.setAttribute('aria-labelledby', tab.id)
  panel.tabIndex = 0
  tab.addEventListener('click', () => selectMode(tab))
  tab.addEventListener('keydown', event => {
    let next
    switch (event.key) {
      case 'ArrowLeft': next = (index + tabs.length - 1) % tabs.length; break
      case 'ArrowRight': next = (index + 1) % tabs.length; break
      case 'Home': next = 0; break
      case 'End': next = tabs.length - 1; break
      default: return
    }
    event.preventDefault()
    selectMode(tabs[next])
    tabs[next].focus()
  })
}

function splitPhotos() {
  scenes.style.setProperty('--split', slider.value + '%')
  slider.setAttribute('aria-valuetext', `${slider.value}% ice bath, ${100 - slider.value}% sauna`)
}

slider.addEventListener('input', splitPhotos)
splitPhotos()
selectMode(tabList.querySelector('[aria-selected="true"]'))
tabList.hidden = false

if (matchMedia('(prefers-reduced-motion: no-preference)').matches && 'IntersectionObserver' in window) {
  const observer = new IntersectionObserver(entries => {
    for (const entry of entries) {
      if (entry.isIntersecting) {
        entry.target.classList.add('revealed')
        observer.unobserve(entry.target)
      }
    }
  })
  for (const section of document.querySelectorAll('.section')) observer.observe(section)
}
