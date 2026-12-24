import {el, icon} from './elements.js'

const tabs = {
  home:'M3 10 12 3 21 10V21H15V14H9V21H3Z',
  feed:'M3 4H21V16H10L5 20V16H3ZM7 8H17M7 12H13',
  start:'M12 4V20M4 12H20',
  activities:'M6 3h12a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2ZM8 8h.2M11.5 8h4.5M8 12h.2M11.5 12h4.5M8 16h.2M11.5 16h4.5',
  insights:'M3 19V13M9 19V5M15 19V10M21 19V3'
}

export function installNavigation(nav, historyLinks, navigate) {
  for (const [id, path] of Object.entries(tabs)) {
    const button = el('button','',icon(path),id[0].toUpperCase()+id.slice(1))
    button.id = id
    button.onclick = () => navigate(id)
    nav.append(button)
  }
  for (const link of historyLinks) link.onclick = () => navigate('activities')
  return tab => {
    for (const button of nav.children) {
      const current = tab === button.id
      button.classList.toggle('active',current)
      if (current) button.setAttribute('aria-current','page')
      else button.removeAttribute('aria-current')
    }
  }
}
