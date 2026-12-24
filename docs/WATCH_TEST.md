# SaunaWise dry test on Apple Watch SE and Ultra

For a first install, follow the [physical Watch checklist](WATCH_DEVICE_TEST.md). Use this walkthrough to check session timing, paired history and Apple Health in detail.

Save one **Contrast** session per available Watch in **TimerOnly**. A run passes when the dial and controls work and **exactly one** matching entry remains on each device after reopening both apps. The total and both stage times must match across devices. Check Apple Health separately in a regular build.

**Stay dry at room temperature on both models.** Sauna and Ice bath are screen labels. Keep the iPhone and Watch away from heat, steam and water. [Apple advises against](https://support.apple.com/en-us/109522) any Watch in a steam room, an SE in a sauna and an Ultra in a sauna above 55°C (130°F). Never test these limits. This timer provides no safety monitoring.

## Before you have devices or an account

Run from the repository root on a Mac. If disk space is tight, use only the first check.

| Check | What it verifies |
| --- | --- |
| `./scripts/watch-preflight.sh` | Read-only, offline. Checks both Run schemes for `TimerOnly`, the `TIMER_ONLY` flag, empty or absent `CODE_SIGN_ENTITLEMENTS`, deployment targets and companion IDs. Reports free space. Uses macOS tools without launching Xcode, listing devices or querying accounts or Keychain. |
| `sh scripts/test-swift.sh transfer` | Offline Swift test with synthetic sessions. Covers a paused timer restored mid-round, cumulative stage splits after resume, message validation, replay, signed-in imports, legacy guest claims and cross-account isolation. |
| `bash scripts/test-transfer-simulators.sh` | Runs the transfer tests in fresh iPhone 16 Pro and Watch SE 3 (40 mm) simulator processes. Exercises real file writes and synthetic messages, including lost receipts, retries and replacement-phone recovery. |
| `sh scripts/test-swift.sh handoff` | Simulates lost messages, restarts, a lost or replaced Watch, offline finish and late delivery during a new session. |
| `sh scripts/test-swift.sh health` | Offline Swift test of sample eligibility, one-second snapshots, 15-second Watch stalls, recovery, pause and resume boundaries, and zones. Uses synthetic data only. |
| `./scripts/check-watch.sh` | Separate unsigned builds with full Xcode and both SDKs. Checks versions, IDs, compiled icons, privacy manifests and WatchConnectivity in the phone, embedded Watch and standalone Watch apps. TimerOnly should omit HealthKit. |
| `pnpm test:watch-ui` | Runs a synthetic Contrast session in fresh SE 3 (40 mm, TimerOnly) and Ultra 4 (49 mm, regular) simulators. Checks setup, swipe and Crown paging, missing readings, pause, resume, stage switch, recap and relaunch. Requires XcodeGen, full Xcode and a watchOS runtime with both models. |

The preflight cannot resolve Xcode build settings or verify SDK installation, signing or pairing. To exercise zone editing and automatic recaps on an installed iOS simulator run `pnpm test:iphone`. Only paired hardware can test delivery through [`transferUserInfo`](https://developer.apple.com/documentation/watchconnectivity/wcsession/transferuserinfo%28_%3A%29).

## What you need for a physical run

- **Mac** with free build space, full Xcode and iOS and watchOS support. The previous unsigned check used Xcode 27.2 and both 27.2 SDKs. Check [Apple’s macOS, SDK and device support table](https://developer.apple.com/xcode/system-requirements).
- **Apple Account** and internet access for Xcode provisioning. A free [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) allows 10 App IDs, 3 devices and 3 apps per device. Rebuild and reinstall when profiles expire after 7 days. Sign in on iPhone to verify transferred sessions. TimerOnly needs no Health access.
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
4. Select **SaunaWiseTimer** and the physical iPhone. Choose **Product → Run** (⌘R). Use [a configured sign-in provider](SIGN_IN.md) and sign in to the account that should receive the sessions.
5. Select **SaunaWiseWatchTimer** and the active Watch. Run again. The Watch enters guest mode automatically. Reopen SaunaWise on iPhone if Xcode stopped it. On first launch on **each** device, choose °F or °C, set the preferred session and weekly goal, then tap **Save preferences**.
6. Look for **Timer test build · Apple Health disabled** in **Insights** on iPhone and below **History** on Watch. If you see a Health permission request or **Read Apple Health**, stop and check both schemes. TimerOnly collects no pulse readings.

**Optional zone preview.** Open **Heart rate zones** on the Watch menu or in iPhone **Insights**. If the editor is empty, try a single cutoff of `84` in the draft. Under **Local preview · Synthetic**, expect Zone 1 to show 1 of 8 and Zone 2 to show 7 of 8. The last example, 84, belongs to Zone 2. Go back without saving. This uses made-up samples and checks neither sensors nor transfer.

## Run one dry TimerOnly session per Watch

1. Start with both timers idle. Note recent Contrast rows on the Watch and in **Activities → Contrast** on iPhone. Use a distinct start minute for each run. Leave the iPhone timer idle throughout.
2. On Watch choose **Contrast**, set **1** round and tap **Start timer**. Read **Leave your phone outside** and tap **I understand, start timer**. The black dial with orange-red markings should appear at the top without scrolling. Check the centered total, **Sauna**, stage 1 of 2 and the stage clock. The TimerOnly session screen must never show a numeric pulse or a **Read heart rate** button.
3. Turn the Digital Crown down one page to **Heart Rate**. Expect **No readings yet** on an empty orange-red grid with the elapsed time advancing. Return to the dial and swipe up to check the same page. Continue down to controls or tap **Controls**. Tap the elapsed time to return directly to the dial. Tapping the dial still jumps to controls. Open **Heart rate zones**, wait a few seconds and go back. The timer should advance without showing any preview readings.
4. Tap **Pause** and confirm **Next stage** is disabled. Tap the elapsed time to return to the dial. Check that the total and stage clocks hold for five seconds. Tap the dial again, choose **Resume** and check both clocks continue from the held times, excluding the pause.
5. Tap **Next stage**. Verify **Ice bath**, stage 2 of 2 and a stage clock starting near zero. The dial and chart should now use light blue. The center total keeps counting. There should be no further **Next stage** button. Let the total cross a minute boundary and check that neither clock resets. Lower and raise your wrist, then return to the app if needed. The clocks should reflect the time away.
6. Tap **Finish and save** once. Note the save time. Record the Watch recap total and stage durations in order (flame, snowflake). Tap **Return to main menu**. Find the new row under **History** and note its start time.
7. Allow time for background delivery. In **Activities** on iPhone, find **Contrast** at that start time. Tap it and compare all three clocks with the Watch. Leave and reopen both apps, then count matching rows again. Record this run before switching Watches. Restore **Auto Switch** when done if you changed it.

Compare corresponding clocks across devices. Each clock drops fractional seconds independently, so the two displayed stages can add up to one second less than the total. Older pending entries can arrive too.

The Watch queues completed sessions for background delivery, sends immediately when reachable and shares its newest pending row in application context. The phone acknowledges saved records by session ID. The signed-in account receives them immediately. With no account active, the next account to sign in claims unassigned records. Open a row to check the [automatic iPhone recap](SUMMARIES.md). TimerOnly displays a no-data state and uses timing alone. Once the phone syncs, the workout also appears in **Activities** on web for the same account.

## Recover guest history on a replacement iPhone

1. Confirm the trusted iPhone is paired and both devices have the updated SaunaWise app. Sign in to the intended account on iPhone and check **Activities**. The Watch retries unacknowledged sessions on its own. Previously acknowledged records stay on the Watch until you choose to resend them.
2. If records are missing after replacing the iPhone or restoring its journal, choose **Resend to iPhone** above **History** on the Watch. **Cancel** leaves the queue alone. **Resend** requeues all completed guest sessions still stored on this Watch, including logged temperatures. Each resend uses a new identifier so older receipts cannot cancel it. This cannot restore sessions lost from both devices.
3. Find the session in the signed-in iPhone journal, then repeat the resend and relaunch both apps. Expect one entry per session ID, even if two sessions started in the same minute. Switch accounts on this phone and verify the claimed session stays in its original profile.

For a separate background check, launch both apps outside the debugger, put the phone app in the background and finish a dry session on the Watch. Let the Watch sleep, then reopen both apps. Retry delays start at 30 seconds after transfer failure and two minutes after a transfer with no receipt, doubling up to one hour while the app is running. Suspension can delay retries. Relaunch scans saved history again and skips transfers still queued by the system.

## Recover a guest timer after losing the Watch

This check requires the guest dashboard in a test build. The regular iPhone app requires sign-in.

1. On the paired Watch, open the session menu. From the iPhone guest **Start** tab choose **Contrast → Start on Apple Watch** and confirm. The Watch runs the timer. The phone shows its last confirmed stage. Check that **Pause**, **Resume** and **Next stage** change the same session.
2. Simulate losing the Watch by disconnecting it. Reopen the phone app. For a short interruption, reconnect and choose **Check Watch status**. If the Watch finished offline, wait for the matching entry to appear in History. A different Watch cannot confirm the original session.
3. To test permanent loss, disconnect again while the timer is active. In **Start**, choose **Disconnect Watch timer → Cancel**. Verify the handoff remains. Repeat and confirm **Disconnect**. Check that the session choices return, including after relaunch. History must be unchanged.
4. Start a local timer on the phone. The old Watch may still be running. Finish it and reconnect. Verify its completed entry appears once in the guest history and the new timer is untouched. If the Watch never returns, disconnecting leaves no workout for that unfinished session.

## Check the unsigned app resources

Both targets use the [same asset catalog](../Apple/Assets.xcassets/AppIcon.appiconset/Contents.json) with the existing SaunaWise mark. Xcode builds each platform's [icon sizes](https://developer.apple.com/documentation/xcode/configuring-your-app-icon) from the opaque 1024-pixel image. Both apps include [PrivacyInfo.xcprivacy](../Apple/PrivacyInfo.xcprivacy) for the local build, with [reason `CA92.1`](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) for app-private defaults.

Before TestFlight, review the [SDK privacy declarations](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api) separately. Review the summary data disclosure and test the protected local cache before distribution. An unsigned build leaves signing, provisioning and App Store validation untested.

## Check the layout on both Watch sizes

Start with the [current dial and chart screenshots](design/watch-ready/README.md). The 40 mm SE and 49 mm Ultra captures use synthetic readings and temperatures in a separate simulator test app. Check that both pages use the same colors and current BPM. In TimerOnly, expect a dash and an empty chart.

Compare the TimerOnly simulator screenshots for the [40 mm SE](design/watch-se.png), [49 mm Ultra](design/watch-ultra.png) and [paused Ice bath stage](design/watch-paused.png). These use synthetic local sessions. Check that only the total elapsed time in the center uses seven-segment digits. The inner marks count through each minute. The lower left shows the stage timer in Contrast and total seconds in a single-mode session. A dash under the heart means no recent pulse is available. The small **—°** at bottom right means the session has no recorded temperature.

Check that the dial markings and steam logo below the timer are light blue for Ice bath on the [SE](design/watch-se-ice-bath.png) and [Ultra](design/watch-ice-bath.png) and during the [Ice bath stage of Contrast](design/watch-contrast-ice-bath.png). These previews use synthetic pulse readings and predate the orange heart. Verify that the heart above the pulse stays orange across stages. The markings and logo should be orange-red in Sauna, Steam room and the Sauna stage of Contrast.

During a running session the heart beats and rings spread outward from the logo and fade. The beat is decorative. With **Reduce Motion** on, both marks should stay still while the timer advances.

These earlier regular-build simulator captures show the pager before requesting heart rate access. They predate the updated dial and stage colors. Check the current chart header, grid, trace and button against the active stage on the dial.

| Watch | First page | Second page |
| --- | --- | --- |
| SE 40 mm | [Dial](design/watch-heart-rate/se-dial.png) | [Heart rate](design/watch-heart-rate/se-chart.png) |
| Ultra 49 mm | [Dial](design/watch-heart-rate/ultra-dial.png) | [Heart rate](design/watch-heart-rate/ultra-chart.png) |

Use a small SE and an Ultra layout at default and larger text sizes. A simulator can help spot clipping. Check the dial against the screen edges and system time, and verify that digits, stage labels and controls stay legible. With VoiceOver, check the elapsed time, stage, pulse availability and button names. Decorative marks should be skipped.

In a separate dry **Sauna** timer, verify a single stage and no **Next stage**. Enter a test temperature in the controls. Check the number and unit at bottom right, then reopen the app and confirm they persist. Clear the field and confirm **—°** returns. The [SE](design/watch-se-temperature.png) and [Ultra](design/watch-ultra-temperature.png) layout previews use recorded test entries and synthetic pulse readings to check spacing. Pause and finish while paused. The recap should match the frozen total. Keep additional saves separate from the Contrast delivery check.

## Check Apple Health separately on hardware

Use the regular **SaunaWise** and **SaunaWiseWatch** schemes with HealthKit provisioning. Stay dry at room temperature. [The Watch workout](../WEARABLES.md) keeps collection running in the background. Offline tests and simulator layouts cannot establish sensor behavior or paired delivery.

1. Start a dry timer after a fresh launch. Try the Heart Rate read and Workouts permissions with access declined and allowed in separate runs. The timer must work either way. A completed request alone cannot establish read access. With no eligible reading, expect a blank or unavailable state and check the guidance under controls.
2. In the run with access allowed, open the chart. If Health delivers readings, verify that the first point appears on its own and later points appear without changing pages. Compare the current value with the dial and check the source and timestamp in controls. A stage change keeps the same time axis. Repeat navigation with Reduce Motion enabled.
3. Pause while a reading is visible. The current value should disappear immediately. The chart should retain earlier points and hold its elapsed time. Resume and check that the live value requires a new reading and that the line breaks at the pause.
4. Keep the Watch on your wrist. Lower your wrist and switch apps for two minutes. Check for intervening points when you return. The dashed tail shows the latest held value, and the timestamp in controls should only change for a new measurement. During a sensor gap the dial should clear after 15 seconds and the next reading should start a new line. Finish, then separately discard a timer. Verify the active workout indicator clears after both actions and no exercise entry is saved.
5. On the paired iPhone, sign in and open the saved Watch session. Check that Heart Rate access is requested automatically only if needed. Confirm the chart handles an empty result and refreshes when Apple Health synchronizes. Check low, average, peak, elapsed time, gaps, estimated zone coverage and the final OpenAI section. Reopen the same recap and verify unchanged data uses the cached text.
6. Record which cases you observed without recording bpm or other health data. Mark any unobserved fresh reading or expiry case **untested**. Health readings stay out of the Watch transfer, so compare only the clocks across devices.

## Check recovery on the same pair

1. On a test pair, disconnect the Watch from the phone, save a distinct manual Watch entry and reopen the Watch app. Verify one local row. Reconnect with both apps installed. Check for one matching row in the signed-in iPhone journal, including the duration and any temperature.
2. Repeat with the phone app in the background. As soon as the phone entry appears, reopen both apps twice. Allow time for retries, then verify one row on each device. Repeat once with the phone signed out. Sign back in and verify that the unclaimed session appears once.
3. Run `sh scripts/test-swift.sh transfer` for deterministic lost receipts, failed writes and duplicate deliveries. The physical steps alone cannot prove that a receipt was lost.

The phone keeps the first saved copy per session ID and can acknowledge a replay. Keep the pairing unchanged for this check. For an erased or replacement phone, use the [explicit resend procedure](#recover-guest-history-on-a-replacement-iphone).

## Check timer handoff

Use the iPhone guest test dashboard and a TimerOnly Watch at room temperature. Keep the same Watch selected throughout each test. Record the outcome separately from the local timer run.

1. Open the Watch session menu with no timer running. In the iPhone guest **Start** tab choose **Contrast**, one round, then **Start on Apple Watch**. Confirm the warning. The Watch starts one timer and the phone shows its last confirmed stage. **Start timer** still starts a local timer when chosen instead.
2. Pause from the phone. Check the Watch clock stops. Resume on the Watch, tap **Check Watch status** on the phone and confirm **Running**. After several seconds tap **Next stage** on the phone. Expect one transition to Ice bath.
3. Disconnect the pair. Verify phone commands are disabled. Finish on the Watch and reopen both apps. Reconnect and use **Check Watch status** if the handoff still appears. Expect the phone to return to session choices and one matching history row on each device, including after background delivery and a second relaunch.
4. Repeat with a distinct session. Interrupt connectivity immediately after confirming **Start on Apple Watch** or tapping **Pause**. Reopen both apps and check status. An accepted command must take effect exactly once. A missing command must stay canceled. While the outcome is unknown, the phone must prevent another start. Verify reconnecting never starts a timer by itself.

If a reply goes missing, the phone asks for status on timeout, reconnect or return to the foreground. **Check Watch status** repeats that check without resending the command. A different Watch cannot resolve the original Watch’s pending commands. If the host is permanently unavailable, [disconnect the lost timer](#recover-a-guest-timer-after-losing-the-watch) on the iPhone.

## Record the result

Copy this sheet locally. Identify hardware by model and generation only. Omit device names, serial numbers, UDIDs, team and account details, raw logs and health data.

| Observation | SE | Ultra |
| --- | --- | --- |
| Watch generation and watchOS | | |
| iPhone model and iOS | | |
| Xcode version and app build | | |
| iPhone signed in, Health disabled on both | | |
| Optional synthetic preview result or skipped | | |
| Start and save times | | |
| Dial at top, readable total and stage, no numeric pulse in TimerOnly | | |
| Warning, reachable controls, pause, disabled Next stage, resume and switch | | |
| Time after navigation, minute rollover and wrist wake | | |
| Watch total / Sauna / Ice bath | | |
| iPhone total / Sauna / Ice bath | | |
| Wait from save until seen on iPhone or last check | | |
| Matching rows after reopen, Watch / iPhone (expect 1 / 1) | | |
| Watch handoff, lost reply and offline finish or skipped | | |
| TimerOnly result and any redacted issue | | |
| Separate layout, VoiceOver and single-stage checks | | |
| Regular build only · missing, fresh, paused, resumed and expired pulse | | |

Use **untested** for an unavailable pair, **pending** for a saved entry still awaiting delivery and **fail** for a broken timer, lost entry, mismatch or duplicate. Record **pass** only after the reopen check.

## Troubleshooting

- **Missing device or Developer Mode** — Check pairing in Device Hub, unlock both devices, accept trust prompts and verify iOS and watchOS support in Xcode’s **Settings → Components**. Select the Watch scheme to see Watch destinations.
- **Signing or HealthKit error** — Check both teams, IDs, profile expiry and the Run configuration. The regular `SaunaWise` and `SaunaWiseWatch` schemes use HealthKit entitlements. A Health usage description alone grants no access.
- **Version or Build warning** — Check both targets’ [build settings](https://developer.apple.com/documentation/xcode/build-settings-reference). Use the same `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` across the pair so Xcode generates `CFBundleShortVersionString` and `CFBundleVersion` in both plists.
- **Watch app missing** — Run the phone scheme first. Check the iPhone [Watch app’s Available Apps list](https://support.apple.com/en-us/guide/watch/apd99e3c6a68/watchos) and tap **Install** if offered. Recheck the companion ID, then run the Watch scheme.
- **No phone entry** — Confirm the correct Watch is active, the row exists there and the intended account is signed in on iPhone. Bring the devices together and reopen both apps to retry outstanding transfers. Keep both apps installed and avoid saving a second copy. Record the wait and recheck the same entry later.
