// Read the generated Release project without resolving packages or contacting Apple.
import {execFileSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'

const project = 'SaunaWise.xcodeproj'
const cwd = fileURLToPath(new URL('../', import.meta.url))
const run = (tool, ...args) => execFileSync('/usr/bin/' + tool, args, {
  cwd, encoding:'utf8', stdio:['ignore', 'pipe', 'pipe']
}).trim()
const plist = path => JSON.parse(run('plutil', '-convert', 'json', '-o', '-', path))

function check(ok, message) {
  if (!ok) {
    console.error('BLOCKED · ' + message)
    process.exitCode = 1
  }
}

function inspect() {
  const {objects, rootObject} = plist(project + '/project.pbxproj')
  const root = objects[rootObject]
  const resolve = ids => ids.map(id => objects[id])
  const release = obj => resolve(objects[obj.buildConfigurationList].buildConfigurations)
    .find(config => config.name === 'Release').buildSettings
  const settings = target => ({...release(root), ...release(target)})
  const target = name => resolve(root.targets).find(t => t.name === name && t.isa === 'PBXNativeTarget')
  const phone = target('SaunaWise')
  const watch = target('SaunaWiseWatch')
  const ios = settings(phone)
  const wrist = settings(watch)
  const scheme = project + '/xcshareddata/xcschemes/SaunaWise.xcscheme'
  const archive = "/Scheme/BuildAction/BuildActionEntries/BuildActionEntry[@buildForArchiving='YES']/BuildableReference"
  const xpath = query => run('xmllint', '--nonet', '--xpath', query, scheme)
  check(xpath('string(/Scheme/ArchiveAction/@buildConfiguration)') === 'Release' &&
    objects[xpath(`string(${archive}[@BlueprintName='SaunaWise']/@BlueprintIdentifier)`)] === phone,
    'The shared SaunaWise scheme must archive the iPhone app in Release.')
  check(resolve(phone.dependencies).some(dep => objects[dep.target] === watch) &&
    resolve(phone.buildPhases).some(phase => phase.isa === 'PBXCopyFilesBuildPhase' &&
      phase.dstPath === '$(CONTENTS_FOLDER_PATH)/Watch' &&
      resolve(phase.files).some(file => file.fileRef === watch.productReference)),
    'Check the Watch target dependency and Embed Watch Content phase.')
  check(ios.SDKROOT === 'iphoneos' && wrist.SDKROOT === 'watchos' &&
    wrist.INFOPLIST_KEY_WKApplication === 'YES' && wrist.SKIP_INSTALL === 'YES' && ios.SKIP_INSTALL !== 'YES',
    'Check the platform settings and install only the containing app at the archive root.')
  check(ios.PRODUCT_BUNDLE_IDENTIFIER && wrist.PRODUCT_BUNDLE_IDENTIFIER === ios.PRODUCT_BUNDLE_IDENTIFIER + '.watchkitapp' &&
    wrist.INFOPLIST_KEY_WKCompanionAppBundleIdentifier === ios.PRODUCT_BUNDLE_IDENTIFIER,
    'Check the Release bundle IDs and Watch companion ID.')
  check(ios.MARKETING_VERSION && ios.MARKETING_VERSION === wrist.MARKETING_VERSION &&
    ios.CURRENT_PROJECT_VERSION && ios.CURRENT_PROJECT_VERSION === wrist.CURRENT_PROJECT_VERSION,
    'Use matching Release version and build numbers.')
  check(ios.DEVELOPMENT_TEAM && ios.DEVELOPMENT_TEAM === wrist.DEVELOPMENT_TEAM,
    'Set the same Apple Developer Program team on both targets in the local release project.')

  for (const app of [phone, watch]) {
    const config = settings(app)
    console.log(`${app.name} · ${config.PRODUCT_BUNDLE_IDENTIFIER} · ${config.MARKETING_VERSION} (${config.CURRENT_PROJECT_VERSION})`)
    check(config.INFOPLIST_KEY_NSHealthShareUsageDescription && config.CODE_SIGN_ENTITLEMENTS &&
      plist(config.CODE_SIGN_ENTITLEMENTS)['com.apple.developer.healthkit'] === true,
      app.name + ' needs the read-only Health purpose string and HealthKit entitlement.')
    const resources = resolve(app.buildPhases).filter(phase => phase.isa === 'PBXResourcesBuildPhase')
      .flatMap(phase => resolve(phase.files).map(file => objects[file.fileRef]?.path ?? ''))
    check(config.ASSETCATALOG_COMPILER_APPICON_NAME && resources.some(path => /\.(xcassets|icon)$/.test(path)),
      app.name + ' needs an icon source in its resources. Verify the compiled icon in the archive.')
    check(resources.some(path => /(^|\/)PrivacyInfo\.xcprivacy$/.test(path)),
      app.name + ' needs a privacy manifest covering UserDefaults.')
  }
  if (process.argv[2] === '--identities') {
    const total = run('security', 'find-identity', '-v', '-p', 'codesigning').match(/(\d+) valid identities found/)
    if (!total) throw new Error()
    console.log('Valid local code-signing identities · ' + total[1])
    check(Number(total[1]) > 0, 'No valid signing identity is available for the local signed archive.')
  }
  console.log('Review signing, provisioning, icons, privacy declarations and App Store Connect using docs/TESTFLIGHT.md.')
}

if (process.argv.length > 3 || (process.argv.length === 3 && process.argv[2] !== '--identities')) {
  console.error('Usage: node scripts/check-testflight.mjs [--identities]')
  process.exitCode = 2
} else {
  try {
    inspect()
  } catch {
    console.error('Could not inspect the macOS project files or requested local signing identity count.')
    process.exitCode = 2
  }
}
