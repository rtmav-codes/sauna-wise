// Only Vite's in-memory UI test build links the sample feed and local fixtures.
// The production app always loads the verified account through Supabase.
export {renderFeed as renderNetwork} from '../web/feed.js'

export function createCloud() {
  return {
    async load(local) {
      return {mode:0,rounds:2,run:null,log:[],posts:[],following:[],...local}
    },
    save() {},
    async flush() {}
  }
}
