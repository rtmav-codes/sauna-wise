# Install SaunaWise on your iPhone and Apple Watch

**Test dry at room temperature.** Treat session names as screen labels. Keep both devices away from heat, steam and water. [Apple advises against](https://support.apple.com/en-us/109522) wearing any Watch in a steam room, an SE in a sauna or an Ultra in a sauna above 55°C (130°F). Never test those limits. SaunaWise provides no safety monitoring.

## Check device visibility before signing

Run `xcrun devicectl list devices` and `xcrun xctrace list devices`. Look for the physical Watch separately from simulator entries. On an already paired phone, inspect the existing developer disk image without mounting or updating it with `xcrun devicectl device info ddiServices --device <iPhone-UDID> --no-auto-mount-ddis`. Replace the placeholder with the phone identifier. Check the connection and current image status before acting on an earlier mount error.

Check the watchOS version under **Settings → General → About**. For watchOS earlier than 27, keep the companion iPhone attached to the Mac by USB data cable while using Xcode. A Watch charging cable alone cannot provide that connection. For [watchOS 27 or later](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes), use **Device Hub → + → Pair Nearby Device → Apple Watch** on the same Wi-Fi network.

If the [Personal Team registration limit](https://developer.apple.com/help/account/basics/about-your-developer-account) is full, stop before signing or installing. Registrations expire after seven days. A new certificate will not free a device slot.

## Connect and sign

1. Unlock your iPhone (iOS 17+) and paired Watch (watchOS 10+). Enable Bluetooth and use the Mac’s Wi-Fi network. Connect the iPhone by data cable and tap **Trust** for your Mac.
2. Open `SaunaWise.xcodeproj` in Xcode. Choose **Manage Devices** from the run destination menu. In [Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub), select the iPhone and click **Pair** if offered. Keep the Watch awake, unlocked and near the phone.
3. Once pairing starts, enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) under **Settings → Privacy & Security** on **both devices**. Read the warning and restart each. Confirm **Enable** on iPhone and **Turn On** on Watch. Complete trust and passcode prompts. Wait for Xcode to show both as available.
4. Check **Xcode → Settings → Apple Accounts**. Select the project, then each app target (`SaunaWise` and `SaunaWiseWatch`). In **Signing & Capabilities**, use **Set Up Signing** if shown. Enable **Automatically manage signing** and choose the same **Personal Team** for both. Keep signing changes out of Git.
5. While online, follow [Xcode’s signing prompts](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) to register each device and provision both apps. If the only identity is expired and automatic signing can’t replace it, select the team in Apple Accounts and use [Manage Certificates → +](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates) to add an **Apple Development** identity on this Mac. [Personal Team profiles](https://developer.apple.com/help/account/basics/about-your-developer-account) expire after seven days. Rebuild and reinstall to renew.

## Run on the physical pair

Start with the timer row. Select the iPhone scheme and your iPhone, then **Product → Run**. Repeat with the Watch scheme and your physical Watch. Use the second row for Apple Health testing.

| Test | iPhone first | Watch second |
| --- | --- | --- |
| Timer and layout, Apple Health disabled | `SaunaWiseTimer` | `SaunaWiseWatchTimer` |
| Live chart, requires HealthKit profiles on [iOS](https://developer.apple.com/help/account/reference/supported-capabilities-ios/) and [watchOS](https://developer.apple.com/help/account/reference/supported-capabilities-watchos/) | `SaunaWise` | `SaunaWiseWatch` |

Sign in on iPhone with the account that should receive Watch sessions. Choose °F or °C and **Save preferences** on both devices.

## Check the Watch

1. Choose **Sauna → Start timer**. Read the warning and tap **I understand, start timer**. Check orange-red markings, the beating heart above BPM and seven-segment digits only on the center timer. Reduce Motion stops the decorative beat.
2. Tap the dial, enter a test temperature and tap the elapsed time to return. Check the value and unit at bottom right, or **—°** when empty.
3. Turn the Digital Crown down one page or swipe up for **Heart Rate**. In the timer build expect **No readings yet**, a dash and no Health prompt.
4. In the live build, allow Heart Rate and Workouts access when the timer starts. Check that measured points appear automatically and the chart BPM matches the dial. Lower your wrist, switch apps for two minutes, then return and check for intervening measurements. HealthKit controls sensor cadence. Mark live readings **untested** if no sample arrives.
5. Choose **Finish and save** in controls. Repeat with **Ice bath** for light blue on the dial and chart. The animated heart on the dial stays orange. **Steam room** should match Sauna. In a one-round **Contrast** session, **Next stage** should switch orange-red to light blue while total time continues.

For the paired history check and troubleshooting, see [the full dry test](WATCH_TEST.md). Record results without personal identifiers or health data.
