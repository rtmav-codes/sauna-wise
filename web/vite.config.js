import {fileURLToPath} from 'node:url'
import {defineConfig, loadEnv} from 'vite'
import {publicSettings} from './provider-config.js'

const directory = fileURLToPath(new URL('.', import.meta.url))

export default defineConfig(({mode}) => {
  const settings = publicSettings(loadEnv(mode, directory, 'VITE_'))
  // Only expose these two validated public settings, even in the dev server.
  return {
    envPrefix: [],
    build: {
      rolldownOptions: {
        input: [directory+'index.html', directory+'landing/index.html']
      }
    },
    define: {
      'import.meta.env.VITE_SUPABASE_URL': JSON.stringify(settings?.origin ?? ''),
      'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY': JSON.stringify(settings?.key ?? '')
    }
  }
})
