// Only Vite's in-memory UI test build links the local feed and journal fixture.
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
