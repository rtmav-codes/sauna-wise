# SaunaWise

Personal prototype for iPhone, Apple Watch and the web. Each installation stores its own journal locally. No sign-in, network sync, subscription, AI processing or public sharing is active.

## Run locally

- Open SaunaWise.xcodeproj and run SaunaWise on an iPhone simulator or SaunaWiseWatch on a Watch simulator. Regenerate with `xcodegen generate` after editing project.yml. Physical devices need signing and HealthKit provisioning.
- Run `pnpm install` and `pnpm dev` with Python 3 available. Open http://127.0.0.1:4317. The web app stores data in browser local storage.
- Run `pnpm test` for timer and calendar checks. With the web server running and Chrome installed, run `node tests/browser.js` for mobile and desktop flows.

## Testing

Choose units, log a manual session, start a contrast session, pause and resume, tap Next to change stages, then save. The ring tracks seconds within each minute. Contrast starts with sauna and alternates with ice bath. Try closing and reopening during an active session.

Test SE and Ultra separately under normal conditions. Keep devices outside steam rooms and excessive heat. Use manual logging when a device stays outside. See [Apple water resistance guidance](https://support.apple.com/en-us/109522) and [temperature limits](https://support.apple.com/en-us/108766).

Apple Health access is optional and read-only. Verify both denied and granted permissions. Readings are historical and can be absent. They are not stored in the session journal. The app provides no safety monitoring.

## Planned before public release

- Pair sessions across devices, add session-specific heart rate and zones where supported, and test on SE and Ultra.
- Keep core tracking free. Add opt-in public profiles, a friends feed and consistency challenges. Keep health metrics private by default.
- Add paid AI summaries with explicit consent and reviewable data selection. Plan App Store enrollment and distribution after personal testing.

See the [wearable integration plan](WEARABLES.md) for platforms, implementation order and device verification.
