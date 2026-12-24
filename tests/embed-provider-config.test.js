import test from 'node:test'
import assert from 'node:assert/strict'
import {spawnSync} from 'node:child_process'
import {randomUUID} from 'node:crypto'
import {existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {fileURLToPath} from 'node:url'

const script = fileURLToPath(new URL('../scripts/embed-provider-config.sh', import.meta.url))
const macOnly = {skip: process.platform !== 'darwin'}
const origin = 'https://canary.example.test'
const key = 'sb_publishable_' + randomUUID()
const iphone = {SUPABASE_URL: origin, SUPABASE_PUBLISHABLE_KEY: key}

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'SaunaWise config-'))
  t.after(() => rmSync(root, {recursive: true, force: true}))
  mkdirSync(join(root, 'web'))
  mkdirSync(join(root, 'SaunaWise.app'))
  const info = 'SaunaWise.app/Info.plist'
  const plist = join(root, info)
  function plutil(...args) {
    const child = spawnSync('/usr/bin/plutil', [...args, plist], {encoding: 'utf8'})
    assert.equal(child.status, 0, 'Unable to prepare or read the test plist')
    return child.stdout
  }
  plutil('-create', 'binary1')
  plutil('-insert', 'CFBundleName', '-string', 'SaunaWise')
  return {
    root,
    plist,
    local: join(root, 'web/.env.local'),
    read: name => plutil('-extract', name, 'raw').trimEnd(),
    run(settings = {}) {
      // Isolate the build from real settings and keep captured values out of test failures.
      const env = {SRCROOT: root, TARGET_BUILD_DIR: root, INFOPLIST_PATH: info,
        PLATFORM_NAME: 'iphonesimulator', ...settings}
      const child = spawnSync('/bin/sh', [script], {env, encoding: 'utf8'})
      assert.equal(child.status, 0)
      assert.ok(!child.stdout && !child.stderr, 'The embed script should run silently')
    }
  }
}

test('iOS builds use local public settings and replace them with build overrides', macOnly, t => {
  const {root, local, plist, read, run} = fixture(t)
  const localKey = 'sb_publishable_' + randomUUID()
  const localOrigin = 'https://local.example.test:8443'
  const privateValue = randomUUID()
  writeFileSync(local, [
    'UNRELATED=$(touch "$SRCROOT/executed")',
    '  # VITE_SUPABASE_URL=https://ignore.example.test',
    ' VITE_SUPABASE_URL = "' + localOrigin + '"  # project',
    " VITE_SUPABASE_PUBLISHABLE_KEY = '" + localKey + "'  ",
    'VITE_SUPABASE_SERVICE_ROLE_KEY=' + privateValue
  ].join('\r\n'))
  run()
  assert.ok(!existsSync(join(root, 'executed')), 'The local file must never be sourced')
  assert.ok(!readFileSync(plist).includes(privateValue), 'Unexpected private setting')
  assert.ok(read('SUPABASE_URL') === localOrigin)
  assert.ok(read('SUPABASE_PUBLISHABLE_KEY') === localKey)
  run({SUPABASE_URL: origin})
  assert.ok(read('SUPABASE_URL') === origin)
  assert.ok(read('SUPABASE_PUBLISHABLE_KEY') === localKey)
  run({...iphone, PLATFORM_NAME: 'iphoneos'})
  assert.ok(read('SUPABASE_PUBLISHABLE_KEY') === key)
  assert.equal(read('CFBundleName'), 'SaunaWise')
  run({SAUNAWISE_SKIP_PROVIDER_CONFIG: 'YES'})
  assert.ok(!readFileSync(plist).includes('SUPABASE_'), 'A test build must clear previous settings')
  run({SAUNAWISE_SKIP_PROVIDER_CONFIG: 'YES'})
  assert.ok(!readFileSync(plist).includes('SUPABASE_'), 'Test builds must ignore local settings')
})

test('missing or invalid settings and watch builds leave the plist untouched', macOnly, t => {
  const {plist, local, run} = fixture(t)
  const original = readFileSync(plist)
  function unchanged(settings) {
    run(settings)
    assert.ok(readFileSync(plist).equals(original), 'Unexpected change to the plist')
  }
  unchanged({})
  unchanged({SUPABASE_URL: origin})
  unchanged({...iphone, PLATFORM_NAME: 'watchos'})
  const settings = url => 'VITE_SUPABASE_URL=' + url + '\nVITE_SUPABASE_PUBLISHABLE_KEY=' + key
  writeFileSync(local, settings(origin + '#fragment'))
  unchanged({})
  writeFileSync(local, settings(origin))
  for (const url of ['http://canary.example.test', 'https://user@canary.example.test',
    origin + '/auth', origin + '?query', origin + '#fragment']) {
    unchanged({SUPABASE_URL: url})
  }
  for (const bad of ['sb_secret_' + randomUUID(), 'service_role', key + '!', key + '\nextra']) {
    unchanged({SUPABASE_PUBLISHABLE_KEY: bad})
  }
})
