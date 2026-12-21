import {createClient} from '@supabase/supabase-js'
import '../web/style.css'
import {renderNetwork} from '../web/network.js'

// Run the installed query builder against an in-memory transport. No Auth or HTTP.
const client = createClient('https://feed.invalid', 'mock', {
  accessToken: async () => null,
  global: {
    async fetch(url, {method, body}) {
      const {status, data} = await window.queryFeed(String(url), method, body && JSON.parse(body))
      return new Response(JSON.stringify(data), {status, headers: {'Content-Type':'application/json'}})
    }
  }
})

export function mount(userId, journal) {
  window.journal = journal
  async function save(restore) {
    const saved = await window.saveJournal(journal)
    if (saved===false) {
      restore()
      window.restoredPosts = journal.posts.map(p => p.id)
    }
    return saved
  }
  return renderNetwork(document.querySelector('#social'), journal, save, client, userId)
}
