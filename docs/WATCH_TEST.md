# SaunaWise dry test on Apple Watch SE and Ultra

Save one **Contrast** session per available Watch. A run passes when the timer checks succeed and **exactly one** matching guest entry remains on each device after reopening both apps. The total and both stage times must match across devices.

**Stay dry at room temperature on both models.** Sauna and Ice bath are screen labels. Keep the iPhone and Watch away from heat, steam and water. [Apple advises against](https://support.apple.com/en-us/109522) any Watch in a steam room, an SE in a sauna and an Ultra in a sauna above 55°C (130°F). Never test these limits. This timer provides no safety monitoring.

## Before you have devices or an account

Run from the repository root on a Mac. If disk space is tight, use only the first check.

| Check | What it verifies |
| --- | --- |
| `./scripts/watch-preflight.sh` | Read-only, offline. Checks both Run schemes for `TimerOnly`, the `TIMER_ONLY` flag, empty or absent `CODE_SIGN_ENTITLEMENTS`, deployment targets and companion IDs. Reports free space. Uses macOS tools without launching Xcode, listing devices or querying accounts or Keychain. |
| `sh scripts/test-swift.sh transfer` | Optional Swift test with synthetic sessions. Covers timer state, message validation, replay and guest journal isolation. |
| `sh scripts/test-swift.sh handoff` | Simulates both devices, lost commands and replies, reordering, clock changes, restarts and offline finish. |
| `./scripts/check-watch.sh` | Separate unsigned builds with full Xcode and both SDKs. Checks the phone app, embedded Watch app and standalone Watch build for matching versions and IDs, WatchConnectivity linkage and absence of HealthKit. Uses temporary build space. |

The preflight cannot resolve Xcode build settings or verify SDK installation, signing or pairing. The iOS build uses [Google’s runtime](GEMMA.md). SwiftPM can download it, or run `sh scripts/prepare-gemma-runtime.sh` before opening Xcode for a local checksum-verified copy. Model files and API settings are optional. To exercise zone editing and recap choices on an installed iOS simulator run `pnpm test:iphone`. Only paired hardware can test delivery through [`transferUserInfo`](https://developer.apple.com/documentation/watchconnectivity/wcsession/transferuserinfo%28_%3A%29).

## What you need for a physical run

- **Mac** with free build space, full Xcode and iOS and watchOS support. The previous unsigned check used Xcode 27.2 and both 27.2 SDKs. Check [Apple’s macOS, SDK and device support table](https://developer.apple.com/xcode/system-requirements).
- **Apple Account** and internet access for Xcode provisioning. A free [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) allows 10 App IDs, 3 devices and 3 apps per device. Rebuild and reinstall when profiles expire after 7 days. No SaunaWise account, backend configuration or Health access is needed.
- **iPhone and personally paired SE or Ultra**, an iPhone data cable, Wi-Fi and Bluetooth. You must be able to unlock and restart both devices, trust the Mac and enable Developer Mode. Enter account details and passcodes only on your own devices.

| Run scheme | Target | Deployment target | Physical Run destination |
| --- | --- | --- | --- |
| `SaunaWiseTimer` | `SaunaWise` | iOS 17.0 | Your iPhone |
| `SaunaWiseWatchTimer` | `SaunaWiseWatch` | watchOS 10.0 | The active SE or Ultra paired to that iPhone |

Check [Apple’s pairing chart](https://support.apple.com/en-us/118490) alongside the app minimums. For the original SE, the overlap is watchOS 10 through 10.6.1. The SE 2 and original Ultra also need at least watchOS 10. SE 3 and Ultra 3 require iPhone 11 or later with iOS 26+ and watchOS 26+. Ultra 4 requires iPhone 11 or later with iOS 27+ and watchOS 27+.

## Prepare the physical pair

1. If both Watches share an iPhone, [select the test Watch](https://support.apple.com/guide/watch/pair-another-applewatch-with-your-iphone-apd9a204e8d8/watchos) in **Watch → My Watch → All Watches**. Turn off **Auto Switch** for manual selection. Check the connected icon in Watch Control Center. Keep this Watch active through the delivery check.
2. Keep the devices nearby, awake and unlocked. Enable Bluetooth and join the same Wi-Fi network. Connect the iPhone to the Mac by cable for this test. Trust your Mac when prompted.
3. Open `SaunaWise.xcodeproj`. Choose **Manage Devices** from Xcode’s run destination menu to open [Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub). Select the iPhone and click **Pair** if shown. [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) may stay hidden until pairing starts.
4. **On iPhone**, turn on **Settings → Privacy & Security → Developer Mode**. Read the security warning and tap **Restart**. After restart, unlock, tap **Enable** and enter the passcode.
5. **On the Watch**, follow any pairing prompts. If needed, use **+ → Pair Nearby Device** in Device Hub. In the Watch’s own **Settings → Privacy & Security**, enable **Developer Mode** and tap **Restart**. After restart tap **Turn On**, then **Trust** if asked, and confirm with the Watch passcode. Wait for Xcode to finish preparing both devices.

## Sign locally and launch

1. Add your Apple Account in **Xcode → Settings → Apple Accounts**. Use **Run** for each timer scheme. Check **Edit Scheme → Run → Info → Build Configuration → TimerOnly**.
2. In a local test copy, select the project, then each **target** in the table. Under **Signing & Capabilities**, use [automatic signing](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) with the same team on both. Use **Set Up Signing** or **Register** if prompted. Keep team and signing changes local.
3. If the phone bundle ID is unavailable, choose a unique ID. For example, a phone ID of `com.example.MySauna` goes with `com.example.MySauna.watchkitapp` on the Watch. Set the Watch’s [`INFOPLIST_KEY_WKCompanionAppBundleIdentifier`](https://developer.apple.com/documentation/bundleresources/information-property-list/wkcompanionappbundleidentifier) to the phone ID. Replace the example prefix with your own.
4. Select **SaunaWiseTimer** and the physical iPhone. Choose **Product → Run** (⌘R). Tap **Continue as guest** if prompted. A local preview message is expected without provider configuration.
5. Select **SaunaWiseWatchTimer** and the active Watch. Run again. The Watch enters guest mode automatically. Reopen SaunaWise on iPhone if Xcode stopped it. On first launch on **each** device, choose °F or °C, set the preferred session and weekly goal, then tap **Save preferences**.
6. Look for **Timer test build · Apple Health disabled** in **Insights** on iPhone and below **History** on Watch. If you see a Health permission request or **Read Apple Health**, stop and check both schemes. TimerOnly collects no pulse readings.

**Optional zone preview.** Open **Heart rate zones** on the Watch menu or in iPhone **Insights**. If the editor is empty, try a single cutoff of `84` in the draft. Under **Local preview · Synthetic**, expect Zone 1 to show 1 of 8 and Zone 2 to show 7 of 8. The last example, 84, belongs to Zone 2. Go back without saving. This uses made-up samples and checks neither sensors nor transfer.

## Run one dry session per Watch

1. Start with both timers idle. Note recent Contrast rows on the Watch and in **Insights → History** on iPhone. Use a distinct start minute for each run. Leave the iPhone timer idle throughout.
2. On Watch choose **Contrast**, set **1** round and tap **Start timer**. Read **Leave your phone outside** and tap **I understand, start timer**. Verify **Sauna** and **Stage 1 of 2**.
3. After about 10 seconds tap **Pause**. Both clocks should hold for five seconds and **Next stage** should be disabled. Tap **Resume** and check that both advance again.
4. Tap **Next stage**. Verify **Ice bath**, **Stage 2 of 2**, a fresh stage clock and a continuing total. There should be no further **Next stage** button. After another 10 seconds tap **Finish and save** once. Note the save time.
5. Record the Watch recap total and stage durations in order (flame, snowflake). Tap **Return to main menu**. Find the new row under **History** and note its start time.
6. Allow time for background delivery. In **Insights → History** on iPhone, find **Contrast** at that start time. Tap it and compare all three clocks with the Watch. Leave and reopen both apps, then count matching rows again. Record this run before switching Watches. Restore **Auto Switch** when done if you changed it.

Compare corresponding clocks across devices. Each clock drops fractional seconds independently, so the two displayed stages can add up to one second less than the total. Minute summaries can stay at zero. Older pending entries can arrive too.

Only completed Watch guest records queue for the iPhone guest journal. The phone acknowledges new and duplicate records by session ID. A single matching row verifies the visible result only. Background delivery does not sync iPhone history to the Watch, import into a signed-in journal or send records to the web. Test [live Watch control](#check-timer-handoff) separately.

## Check recovery on the same pair

1. On a test pair, disconnect the Watch from the phone, save a distinct manual Watch entry and reopen the Watch app. Verify one local row. Reconnect with both apps installed. Check for one matching phone guest row, including the duration and any temperature.
2. Repeat with the phone app in the background. As soon as the phone entry appears, reopen both apps twice. Allow time for retries, then verify one row on each device. A signed-in phone journal must never receive the guest row. Check it separately if a test profile is available.
3. Run `sh scripts/test-swift.sh transfer` for deterministic lost receipts, failed writes and duplicate deliveries. The physical steps alone cannot prove that a receipt was lost.

The Watch skips transfers already in flight. While the app can execute, it schedules a retry after 30 seconds for an error or two minutes for a successful transfer without a receipt. Repeated delays double up to one hour. Suspension can postpone retries. Relaunching rebuilds the queue from unacknowledged Watch history. The phone keeps the first saved copy per session ID and can acknowledge a replay.

Keep the same journal and pairing during these tests. Acknowledged rows stay retired on the Watch, even if the phone journal is later erased. Re-pairing or reinstalling the phone app is not a restore mechanism.

## Check timer handoff

Use both TimerOnly apps at room temperature. Keep the same Watch selected throughout each test. Record the outcome separately from the local timer run.

1. Open the Watch session menu with no timer running. In the iPhone guest **Start** tab choose **Contrast**, one round, then **Start on Apple Watch**. Confirm the warning. The Watch starts one timer and the phone shows its last confirmed stage. **Start timer** still starts a local timer when chosen instead.
2. Pause from the phone. Check the Watch clock stops. Resume on the Watch, tap **Check Watch status** on the phone and confirm **Running**. After several seconds tap **Next stage** on the phone. Expect one transition to Ice bath.
3. Disconnect the pair. Verify phone commands are disabled. Finish on the Watch and reopen both apps. Reconnect and use **Check Watch status** if the handoff still appears. Expect the phone to return to session choices and one matching history row on each device, including after background delivery and a second relaunch.
4. Repeat with a distinct session. Interrupt connectivity immediately after confirming **Start on Apple Watch** or tapping **Pause**. Reopen both apps and check status. An accepted command must take effect exactly once. A missing command must stay canceled. While the outcome is unknown, the phone must prevent another start. Verify reconnecting never starts a timer by itself.

If a reply goes missing, the phone asks for status on timeout, reconnect or return to the foreground. **Check Watch status** repeats that check without resending the command. A different Watch cannot resolve the original Watch’s pending commands. Losing or reinstalling the host before its completion reaches the phone can leave that guest timer locked. Finish and verify delivery before switching devices.

## Record the result

Copy this sheet locally. Identify hardware by model and generation only. Omit device names, serial numbers, UDIDs, team and account details, raw logs and health data.

| Observation | SE | Ultra |
| --- | --- | --- |
| Watch generation and watchOS | | |
| iPhone model and iOS | | |
| Xcode version and app build | | |
| Both guests, Health disabled on both | | |
| Optional synthetic preview result or skipped | | |
| Start and save times | | |
| Warning, pause, disabled Next stage, resume and switch passed | | |
| Watch total / Sauna / Ice bath | | |
| iPhone total / Sauna / Ice bath | | |
| Wait from save until seen on iPhone or last check | | |
| Matching rows after reopen, Watch / iPhone (expect 1 / 1) | | |
| Watch handoff, lost reply and offline finish or skipped | | |
| Result and any redacted issue | | |

Use **untested** for an unavailable pair, **pending** for a saved entry still awaiting delivery and **fail** for a broken timer, lost entry, mismatch or duplicate. Record **pass** only after the reopen check.

## Troubleshooting

- **Missing device or Developer Mode** — Check pairing in Device Hub, unlock both devices, accept trust prompts and verify iOS and watchOS support in Xcode’s **Settings → Components**. Select the Watch scheme to see Watch destinations.
- **Signing or HealthKit error** — Check both teams, IDs, profile expiry and the Run configuration. The regular `SaunaWise` and `SaunaWiseWatch` schemes use HealthKit entitlements. A Health usage description alone grants no access.
- **Version or Build warning** — Check both targets’ [build settings](https://developer.apple.com/documentation/xcode/build-settings-reference). Use the same `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` across the pair so Xcode generates `CFBundleShortVersionString` and `CFBundleVersion` in both plists.
- **Watch app missing** — Run the phone scheme first. Check the iPhone [Watch app’s Available Apps list](https://support.apple.com/en-us/guide/watch/apd99e3c6a68/watchos) and tap **Install** if offered. Recheck the companion ID, then run the Watch scheme.
- **No phone entry** — Confirm the correct Watch is active, the row exists there and the iPhone is in guest mode. Bring the devices together and reopen both apps to retry outstanding transfers. Keep both apps installed and avoid saving a second copy. Record the wait and recheck the same entry later.
