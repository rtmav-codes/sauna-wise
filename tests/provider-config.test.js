import test from 'node:test'
import assert from 'node:assert/strict'
import {spawnSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'
import {publicSettings} from '../web/provider-config.js'

const script = fileURLToPath(new URL('../scripts/check-provider-config.mjs', import.meta.url))
const origin = 'https://canary.example.test'
const key = 'sb_publishable_canary-A_1'
const web = {VITE_SUPABASE_URL: origin, VITE_SUPABASE_PUBLISHABLE_KEY: key}
const iphone = {SUPABASE_URL: origin, SUPABASE_PUBLISHABLE_KEY: key}

// Never inherit the developer's environment or include captured output in assertion failures.
function run(env, status, ...args) {
  const child = spawnSync(process.execPath, [script, ...args], {env, encoding: 'utf8'})
  assert.ok(!child.error, 'Unable to run the checker')
  const output = child.stdout + child.stderr
  assert.ok(!/canary|TypeError|ERR_INVALID_URL/i.test(output), 'Unexpected input or exception in diagnostics')
  for (const value of Object.values(env)) {
    if (value.trim()) assert.ok(!output.includes(value.trim()), 'An environment value was printed')
  }
  assert.equal(child.status, status)
  return output
}

test('absent settings disable web sign-in and allow iPhone guest mode, explicit targets require their pairs', () => {
  const checklist = run({}, 0)
  assert.match(checklist, /Web settings absent\. Web sign-in disabled\./)
  assert.match(checklist, /iPhone settings absent\. Guest mode only\./)
  for (const item of ['docs/SIGN_IN.md', 'Supabase', 'Google', 'Apple']) assert.ok(checklist.includes(item))
  assert.ok(run({}, 1, '--web').includes('VITE_SUPABASE_URL'))
  assert.ok(run(web, 1, '--both').includes('SUPABASE_PUBLISHABLE_KEY'))
  assert.ok(run({}, 1, '--iphone').includes('SUPABASE_URL'))
  run({}, 2, '--canary')
  run(web, 2, '--web', 'canary')
})

test('checks each supplied pair, including partial or blank settings', () => {
  run(web, 0)
  run(iphone, 0)
  run({VITE_SUPABASE_URL: origin}, 1)
  run({SUPABASE_PUBLISHABLE_KEY: key}, 1)
  run({...web, SUPABASE_URL: ' '}, 1)
  run({...web, VITE_SUPABASE_PUBLISHABLE_KEY: '\t'}, 1)
  run({...iphone, VITE_SUPABASE_URL: 'canary'}, 0, '--iphone')
  run({...web, SUPABASE_URL: 'canary'}, 0, '--web')
})

test('normalizes origins and whitespace, catches mixed projects and flags different keys', () => {
  const both = {...web, ...iphone}
  const output = run({...both,
    SUPABASE_URL: ' https://CANARY.example.test:443/ ',
    SUPABASE_PUBLISHABLE_KEY: ' '+key+'\n'
  }, 0, '--both')
  assert.equal(output.match(/passed format checks/g)?.length, 2)
  assert.ok(!output.includes('differ'))
  assert.ok(run({...both, SUPABASE_URL: 'https://other-canary.example.test'}, 1).includes('origins differ'))
  assert.ok(run({...both, SUPABASE_PUBLISHABLE_KEY: key+'2'}, 0).includes('keys differ'))
})

test('only web allows HTTP for loopback Supabase endpoints', () => {
  for (const host of ['localhost', '127.0.0.1', '[::1]']) {
    const url = 'http://' + host + ':54321/'
    run({...web, VITE_SUPABASE_URL: url}, 0, '--web')
    run({...iphone, SUPABASE_URL: url}, 1, '--iphone')
  }
})

test('rejects malformed or non-root project URLs without exposing URL errors', () => {
  for (const url of ['canary', 'https://[canary', 'https://canary.example.test:99999',
    'http://canary.example.test', 'http://localhost.canary.example.test', 'ftp://canary.example.test',
    'https://canary:canary@example.test', 'https://@canary.example.test', origin+'/auth/v1/callback',
    origin+'/../', origin+'\\', origin+'?code=canary', origin+'#canary']) {
    const output = run({...web, VITE_SUPABASE_URL: url}, 1)
    assert.ok(output.includes('VITE_SUPABASE_URL'))
  }
})

test('rejects legacy, secret and malformed keys on both clients', () => {
  for (const bad of ['sb_secret_canary', 'eyJcanary.canary.canary', 'sb_publishable_', key+'!', key+'\ncanary']) {
    const output = run({...web, ...iphone, VITE_SUPABASE_PUBLISHABLE_KEY: bad, SUPABASE_PUBLISHABLE_KEY: bad}, 1)
    assert.equal(output.match(/PUBLISHABLE_KEY/g)?.length, 2)
  }
})

test('flags likely provider secrets in Vite by name without printing names or values', () => {
  for (const name of ['VITE_SUPABASE_SERVICE_ROLE_KEY', 'VITE_GOOGLE_CLIENT_SECRET',
    'VITE_APPLE_PRIVATE_KEY', 'VITE_SUPABASE_DB_URL', 'VITE_APPLE_P8','VITE_OPENAI_API_KEY']) {
    const output = run({...web, [name]: 'canary'}, 1)
    assert.ok(output.includes('private provider settings'))
    assert.ok(!output.includes(name))
  }
  run({...web, UNRELATED_SECRET: 'canary', VITE_GOOGLE_CLIENT_ID: 'canary'}, 0)
})

test('the web build exposes only a validated public pair or disables sign-in', () => {
  assert.equal(publicSettings({}), null)
  assert.deepEqual(publicSettings({...web, VITE_UNRELATED: 'unrelated'}), {origin, key})
  for (const env of [
    {VITE_SUPABASE_URL: origin}, {VITE_SUPABASE_PUBLISHABLE_KEY: key},
    {...web, VITE_SUPABASE_PUBLISHABLE_KEY: 'sb_secret_canary'},
    {...web, VITE_SUPABASE_URL: origin+'/auth/v1/callback'},
    {...web, VITE_GOOGLE_CLIENT_SECRET: 'canary'},
    {...web, VITE_APPLE_PRIVATE_KEY: 'canary'},
    {...web, VITE_OPENAI_API_KEY: 'canary'}
  ]) {
    assert.throws(() => publicSettings(env), error => !error.message.includes('canary'))
  }
})
