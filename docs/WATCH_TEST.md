# First SaunaWise test on Apple Watch SE

Save one two-stage **Contrast** session on the Watch. The test passes when the paired iPhone shows **exactly one** matching guest entry with the same total and stage times after you reopen both apps.

**Stay dry at room temperature.** Treat Sauna and Ice bath as labels. Keep both devices away from heat, steam and water. [Apple advises against wearing an SE in a sauna or any Apple Watch in a steam room](https://support.apple.com/en-us/109522). This timer provides no safety monitoring.

## Check the build on a Mac

Use full Xcode with iOS and watchOS platform support. The verified setup used Xcode 27.2 and both 27.2 SDKs. Check [Apple’s macOS and device support table](https://developer.apple.com/xcode/system-requirements) for your version.

From the repository root run `./scripts/check-watch.sh`. This step needs no account, signing, secrets or connected devices.

| Run scheme | Target | Deployment target | Physical Run destination |
| --- | --- | --- | --- |
| `SaunaWiseTimer` | `SaunaWise` | iOS 17.0 | Your iPhone |
| `SaunaWiseWatchTimer` | `SaunaWiseWatch` | watchOS 10.0 | The SE paired to that iPhone |

The script builds for both generic devices in separate temporary DerivedData directories. It checks for `TimerOnly`, `TIMER_ONLY` and empty `CODE_SIGN_ENTITLEMENTS`. It verifies the unsigned phone app, its embedded `Watch/SaunaWiseWatch.app` and the separate Watch build. Both apps must link WatchConnectivity, omit HealthKit and agree on the companion ID, version and build number. Installation and delivery still need a signed device test.

## Prepare the physical pair

1. Use an iPhone and its own paired SE meeting both minimums above. Check [Apple’s pairing chart](https://support.apple.com/en-us/118490) for your SE generation. A first-generation SE needs watchOS 10 for this app and tops out at 10.6.1. An SE 3 needs an iPhone 11 or later with iOS 26 or later.
2. Keep the Mac, unlocked iPhone and awake, unlocked Watch nearby with Bluetooth and Wi-Fi on. Use the same Wi-Fi network and connect the iPhone to the Mac with a data cable. Trust your Mac when prompted. Leave the cable connected for this test.
3. Open `SaunaWise.xcodeproj`. Choose **Manage Devices** from Xcode’s run destination menu to open [Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub). Select the iPhone and click **Pair** if shown. [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) may stay hidden until pairing starts.
4. **On iPhone**, turn on **Settings → Privacy & Security → Developer Mode**. Read the security warning and tap **Restart**. After restart, unlock, tap **Enable** and enter the passcode.
5. **On the SE**, follow any pairing prompts. If needed, use **+ → Pair Nearby Device** in Device Hub. In the Watch’s own **Settings → Privacy & Security**, enable **Developer Mode** and tap **Restart**. After restart tap **Turn On**, then **Trust** if asked, and confirm with the Watch passcode. Wait for Xcode to finish preparing both devices.

## Sign locally and launch

1. Physical installs require Apple development signing. In **Xcode → Settings → Apple Accounts**, add your Apple Account. A free [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) supports personal testing with limited capabilities. Apple limits it to 10 App IDs, 3 devices and 3 apps per device. Profiles expire after 7 days. Rebuild and reinstall both apps when they expire.
2. In a local test copy, select the project, then each **target** in the table. Under **Signing & Capabilities**, use [automatic signing](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) with the same team on both. Use **Set Up Signing** or **Register** if prompted. Keep team and signing changes local.
3. If the default phone ID `codes.rtmav.SaunaWise` is unavailable, choose a unique ID. For a phone ID of `com.example.MySauna`, use `com.example.MySauna.watchkitapp` on the Watch and set its [WKCompanionAppBundleIdentifier](https://developer.apple.com/documentation/bundleresources/information-property-list/wkcompanionappbundleidentifier) to `com.example.MySauna`. The Watch build setting is `INFOPLIST_KEY_WKCompanionAppBundleIdentifier`. Replace the example prefix with your own.
4. Select **SaunaWiseTimer** and the named iPhone. Choose **Product → Run** (⌘R). Tap **Continue as guest**. Skip provider sign-in. A local preview message is expected without credentials.
5. Select **SaunaWiseWatchTimer** and the named paired Watch. Run again. The Watch enters guest mode automatically. Reopen SaunaWise on the iPhone if Xcode stopped it. On first launch on **each** device, choose °F or °C, set the preferred session and weekly goal, then tap **Save preferences**.
6. Check **Insights** on iPhone and scroll below **History** on Watch for **Timer test build · Apple Health disabled**. Expect no Health permission prompt or pulse readings. Note existing guest entries on both devices.

## Run one dry session

1. On the Watch choose **Contrast**, set one round, then **Start timer**. Read the warning and tap **I understand, start timer**. Check **Sauna** and **Stage 1 of 2**. Leave the iPhone timer idle.
2. After about 10 seconds tap **Next stage**. Check **Ice bath**, **Stage 2 of 2** and a restarted stage clock while total time continues. Tap **Pause**, wait five seconds and verify both clocks hold. Tap **Resume** and let them advance for another 10 seconds.
3. Tap **Finish and save** once. Note the total and both stage durations on the recap. Tap **Return to main menu** and find the entry under **History** on the Watch.
4. On iPhone open **Insights → History**. Allow time for background delivery. Tap the matching Contrast entry and compare the date, total and two stage durations with the Watch. Reopen both apps and confirm that the same session still appears exactly once on each. Minute totals can stay at zero for this short test.

Only completed Watch guest sessions queue for the iPhone guest journal. Timers run independently. There is no live control, reverse history sync, signed-in import or web delivery. The phone acknowledges the session ID and ignores duplicates. Older unacknowledged saves can arrive too. Apple’s [background transfer API](https://developer.apple.com/documentation/watchconnectivity/wcsession/transferuserinfo(_:)) requires paired hardware for testing. Delivery can be delayed.

## Troubleshooting

- **Missing device or Developer Mode** — Check pairing in Device Hub, unlock both devices, accept trust prompts and verify iOS and watchOS support in Xcode’s **Settings → Components**. Select the Watch scheme to see Watch destinations.
- **Signing or HealthKit error** — Check both teams, IDs and profile expiry. Verify **Edit Scheme → Run → Info → Build Configuration → TimerOnly**. Use Run for this check. The regular `SaunaWise` and `SaunaWiseWatch` schemes use HealthKit entitlements. A Health usage description alone grants no access.
- **Version or Build warning** — Check both targets’ [build settings](https://developer.apple.com/documentation/xcode/build-settings-reference). Use the same `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` across the pair so Xcode generates `CFBundleShortVersionString` and `CFBundleVersion` in both plists.
- **Watch app missing** — Run the phone scheme first. Check the iPhone [Watch app’s Available Apps list](https://support.apple.com/en-us/guide/watch/apd99e3c6a68/watchos) and tap **Install** if offered. Recheck the companion ID, then run the Watch scheme.
- **No phone entry** — Confirm the Watch saved it and the iPhone is in guest mode. Bring the devices together and foreground both apps again to retry outstanding transfers. Avoid deleting either app or saving a second copy. If still pending, record the OS and Xcode versions, save time, durations, wait time and any error text without personal identifiers.
