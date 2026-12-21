# SaunaWise TestFlight preparation

**Blocked before distribution.** This Mac reported zero valid local code-signing identities. Both Release targets lack a development team, native icon resources and privacy manifests. No Apple account, App ID registration, provisioning profile, App Store Connect record or prior build number has been verified. No signed archive or upload was attempted.

## Repeat the local checks

Run from the repository root on macOS with Node.js installed. The [script](../scripts/check-testflight.mjs) reads the checked-in project, shared scheme and entitlement files. The optional second command also queries Keychain and prints only the identity count.

```sh
node scripts/check-testflight.mjs
node scripts/check-testflight.mjs --identities
```

Exit `1` lists blockers and is expected for this checkout. Exit `2` means the check could not run or the arguments were invalid. Exit `0` covers only the requested checks. The script inspects direct project settings and resource references. Verify external settings, actual resource contents, identity ownership and provisioning separately. No build or network access is needed.

| Release setting | iPhone | Embedded Apple Watch |
| --- | --- | --- |
| Target | `SaunaWise` | `SaunaWiseWatch` |
| Bundle ID | `codes.rtmav.SaunaWise` | `codes.rtmav.SaunaWise.watchkitapp` |
| Deployment target | iOS 17.0 | watchOS 10.0 |
| Marketing version and build | `0.1.0` (`1`) | `0.1.0` (`1`) |
| Health access | HealthKit, read only | HealthKit, read only |

The shared [SaunaWise scheme](../SaunaWise.xcodeproj/xcshareddata/xcschemes/SaunaWise.xcscheme) archives **Release**. The phone depends on the Watch target and copies its product into `Watch/`. The Watch has `WKApplication = YES`, `WKCompanionAppBundleIdentifier = codes.rtmav.SaunaWise` and `SKIP_INSTALL = YES`. Both inherit [SaunaWise.entitlements](../SaunaWise.entitlements) and the generated `NSHealthShareUsageDescription`.

An unsigned generic iOS Release build passed locally. Both apps matched the table and linked HealthKit and WatchConnectivity. Only the phone linked LiteRT. Signing and installation still need verification.

## Resolve before archiving

1. **Account and IDs.** Have the release owner verify [Apple Developer Program membership](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases), distribution permissions and the team's ownership of both explicit bundle IDs. Confirm the [iOS app record with its Watch companion](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-watchos-app-information/) in App Store Connect. If the proposed IDs are unavailable, coordinate all three ID settings before the first upload.
2. **Signing.** In Xcode, select the same paid team under **Signing & Capabilities** for both targets. Check HealthKit on both IDs and confirm both provisioning profiles authorize the matching application identifier and entitlement. Have the team configure automatic signing or supply the appropriate approved identities, private keys and profiles through its signing process. The phone's `iPhone Developer` build setting is a selector. Check the actual signing identity separately. An authorized Organizer workflow can use [cloud-managed distribution signing](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/). Keep certificates, profiles, credentials and team-specific overrides out of Git.
3. **Version.** Compare the table with App Store Connect. Choose an unused, increasing build number for the version. Update the shared `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in [project.yml](../project.yml) together as needed. Keep the same values on both targets and verify the actual [build identifiers](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) after packaging.
4. **Resources and privacy.** Both targets name `AppIcon` but neither has a native icon source. Include approved [app icons](https://developer.apple.com/help/app-store-connect/manage-app-information/add-an-app-icon/) for both platforms. [SaunaWise.swift](../Apple/SaunaWise.swift) uses `UserDefaults.standard` on both devices. Supply `PrivacyInfo.xcprivacy` in both bundles with [the applicable UserDefaults reason](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype). Review all [required-reason APIs](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api) and audit the embedded iOS runtime separately.
5. **Build scope.** The [iPhone sign-in](../Apple/Welcome.swift) and [hosted summaries](../Apple/CloudSummary.swift) read process environment settings. TestFlight launches do not inherit Xcode Run variables. Plan a local-only beta unless the app receives reviewed public configuration for these features. Never embed server secrets or model weights.

Regenerate with `xcodegen generate` after changing shared project inputs. Recheck signing after regeneration. This Mac has Xcode 27.2 and both 27.2 SDKs. Verify [Apple's accepted toolchain](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) at release time. Resolve the pinned [iOS runtime](GEMMA.md). Run `pnpm test:swift`, `pnpm test:watch` and `pnpm test:iphone`. The latter two use TimerOnly. Repeat [dry device checks](WATCH_TEST.md) with both regular Health-enabled targets on a provisioned pair, including interrupted permission requests and offline recovery.

## Create and inspect one local archive

Only after signing and resource preparation, select **SaunaWise** and **Any iOS Device** in Xcode, confirm **Edit Scheme → Archive → Release**, then choose [Product → Archive](https://developer.apple.com/documentation/xcode/creating-an-archive-of-your-app). The command-line equivalent below assumes signing has already been configured. Use a fresh output path under ignored `DerivedData/` for each attempt.

```sh
xcodebuild -project SaunaWise.xcodeproj -scheme SaunaWise \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$PWD/DerivedData/SaunaWise.xcarchive" archive
```

Open **Window → Organizer → Archives** or inspect the archive at the chosen path. Require one top-level `Products/Applications/SaunaWise.app` containing `Watch/SaunaWiseWatch.app`. Check both signed apps, Info.plist identifiers, versions, icons, privacy declarations, profiles and HealthKit capabilities. Verify `CLiteRTLM.framework` is present only in the phone app. Keep the archive and symbols private.

**Stop before distribution.** A future [TestFlight run](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) still needs a separately authorized upload, successful processing, export compliance answers, beta test information and tester selection. External testing may require beta review.
