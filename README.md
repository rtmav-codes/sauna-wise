# SaunaWise

Personal iPhone, Apple Watch and web prototype for sauna, steam room, ice bath and Contrast sessions. iPhone and web require sign-in. Watch supports local guest sessions. Billing is disabled.

[SaunaWise](https://sauna-wise.vercel.app/) shows the landing page on your first visit. Choose **Open app** to sign in. Signed-in browsers and Home Screen launches go straight to the app. You can always [view the landing page](https://sauna-wise.vercel.app/landing/) or [open the app directly](https://sauna-wise.vercel.app/?app=1).

The landing page lives in `web/landing/`. Its three room images are original GPT-generated artwork. The Watch illustration uses the actual SwiftUI dial with an example session and synthetic heart rate. [Desktop](docs/design/landing-desktop.jpg) · [Phone](docs/design/landing-phone.jpg) · [Watch SE](docs/design/watch-se.png) · [Watch Ultra](docs/design/watch-ultra.png)

For account testing, start with the [Google and Apple setup guide](docs/SIGN_IN.md). The web build enables sign-in when both public Supabase settings are present. Run `pnpm check:oauth --google` or `pnpm check:oauth --apple` to check the deployed provider handoff up to the consent screen.

## First Apple Watch test

Start with the [physical Watch installation checklist](docs/WATCH_DEVICE_TEST.md). The [SE and Ultra walkthrough](docs/WATCH_TEST.md) covers a dry Contrast session, history transfer and troubleshooting. Test at room temperature. [Apple advises against wearing the SE in a sauna or any Apple Watch in a steam room](https://support.apple.com/en-us/109522).

1. Run `pnpm check:watch` for an offline preflight. Open `SaunaWise.xcodeproj` in Xcode. Use the same signing team for both app targets. Regenerate the project with `xcodegen generate` after changing `project.yml`.
2. Run **SaunaWiseTimer** on the paired iPhone, sign in, then run **SaunaWiseWatchTimer** on the Watch. These schemes omit HealthKit. Save preferences on each device.
3. Finish one two-stage Contrast timer on the Watch. After background delivery, check **Activities** on iPhone. Reopen both apps and look for one matching entry on each. Then check [delivery recovery](docs/WATCH_TEST.md#check-recovery-on-the-same-pair).

Open a transferred row to see the [automatic recap](docs/SUMMARIES.md). The regular Health-enabled build also shows the chart when measurements are available. If the phone was signed out, the next account to sign in claims unassigned entries. Use **Resend to iPhone** on the Watch to recover missing history after a phone replacement.

## Run the web app

With Node 22.12+ and pnpm installed, run `pnpm install --frozen-lockfile` and `pnpm dev`. Open [the local landing page](http://127.0.0.1:4317/landing/) or [the local app](http://127.0.0.1:4317/?app=1). Sign in, select a unit, favorite mode and weekly goal, then try both manual logging and a timed session. Pause and resume, reload mid-session and use **Next** to change Contrast stages.

The bottom tabs on iPhone and web are **Home**, **Feed**, **Start**, **Activities** and **Insights**. Home shows weekly progress and recent sessions. Open Activities from Home or the tab bar to browse your own workouts, newest first. Filter by Sauna, Steam, Ice or Contrast and tap a row for its full recap. Start opens the session menu. Insights shows trends and totals. Profile and notifications open from the top right.

Saving a workout automatically creates a **Feed** post. The default audience is **Public** for both private and public profiles, and **Followers** for followers-only profiles. On web, choose an audience when saving and use **Edit post** in the recap to change it or add a caption and photo. Deleting a post keeps the workout in Activities. **Share workout** in the recap can publish it again.

## Accounts and privacy

| Where | What persists |
| --- | --- |
| Watch | Completed sessions stay on the Watch and queue for the signed-in account on the paired iPhone. Acknowledgements and session IDs protect against replay. |
| iPhone | The account journal, profile, venue presets and Feed sync with Supabase. Completed iPhone sessions and Watch imports post automatically. Pending changes retry on return to the app or refresh. Cached recaps stay on the phone. Automatic AI summary requests send selected session, recovery and check-in values through SaunaWise. Keychain restores Google and Apple sessions across launches. |
| Signed-in web | The same Supabase account restores journal entries, profile settings, posts and social activity. Use **Feed → Refresh** to pull changes from other devices. Active timers stay in the browser. Automatic summaries send timing only. |

Use synthetic workouts and trusted devices. Public posts are visible to signed-in accounts. Follows take effect without approval. Profile visibility controls access to the profile row, including unit, favorite, goal and venue presets. It does not hide public posts. Posts include session type, duration, date and available venue, temperature and humidity. Notes, manual heart rate and check-ins stay out of posts. Photos, venue names, comments and captions can identify you. Wait for **Account synced** before leaving a tab. Interrupted session saves retry for the same account. Other pending edits may be lost on reload. Browser storage has a size limit.

- [Google and Apple sign-in](docs/SIGN_IN.md) covers the two public client settings, dashboard credentials, exact return URLs and live callback checks. Keep secrets out of the client and repository.
- [Supabase feed tests](docs/SOCIAL_TEST.md) cover local verification and the hosted two-account checklist. Check [installation readiness](docs/SIGN_IN.md#prepare-supabase) before applying both migrations to a fresh test project. Keep `supabase/tests` local. A hosted web build needs the public Vite variables at build time. Vercel deployment protection is separate from app sign-in.

## Health and session summaries

Use **SaunaWise** and **SaunaWiseWatch** with HealthKit provisioning. The iPhone loads available Apple Health readings when you finish a timer, receive a Watch session or open a recap. Insights compares overnight and resting trends with weekly exposure. The Watch uses a live workout for wrist-down collection and discards it when the timer ends. Raw HealthKit readings stay out of the journal and Watch transfers. Estimates and reminders cannot determine whether an exposure is safe.

The iPhone chart shows low, average and peak BPM over active time, with a separate cooldown trace when available. Estimated time in zones excludes pauses, transitions and gaps over 15 seconds. Use your age and weight estimate or edit **Heart rate zones** in **Start** or **Insights**. The Watch shows reading counts. The web timer supports temporary manual readings. See [sampling and zone checks](WEARABLES.md).

[Automatic session summaries](docs/SUMMARIES.md) use the [Go service](summary). The iPhone sends timing, selected heart rate and cooldown samples, zone estimates, thermal estimates, humidity and available workout, breathing, relative skin temperature, comfort and next-day readiness values. Web sends timing only. Names, age, weight, notes, venue, absolute temperatures, raw sleep and HRV measurements and session IDs stay out of summary requests. Successful recaps are cached locally. Watch shows calculated results.

Keep `OPENAI_API_KEY` only in the server environment on Vercel. See [hosted setup](docs/SUMMARIES.md#hosted-web-and-physical-iphone) and [local testing with synthetic sessions](docs/SUMMARIES.md#local-verification).

## Reproduce the checks

Run commands from the repository root. All use local or synthetic data.

| Command | What to expect |
| --- | --- |
| `pnpm test` and `pnpm build` | JavaScript unit tests and production web build. |
| `pnpm test:landing` | With Chrome and `pnpm dev`, check first visits, Back and Forward, failed loads, callback cleanup, touch zoom, motion preferences and four session modes at 320, 390 and 1440 px. External traffic is blocked. Set `LANDING_SHOTS` to a directory to save screenshots. |
| `pnpm browser` and `pnpm test:social` | Mobile and desktop journeys using browser fixtures. Requires Chrome. |
| `pnpm test:mobile` | Check reload, rotation, browser controls and form text sizes at 390×844 and 320×568 in both orientations. The Chrome run also checks safe areas and verifies pinch zoom stays off. See [mobile branch conflicts and production checks](docs/MOBILE_REVIEW.md). |
| `pnpm test:auth`, `pnpm test:network`, `pnpm test:ai` | Isolated Chrome checks for auth, account feed and summary behavior. No dev server required. |
| `pnpm test:zones` and `pnpm test:summary` | Isolated zone checks and a browser test of automatic generation, retry and display with a simulated API. |
| `pnpm test:go` | Server validation, session checks, rate limits, response filtering, credential isolation and a separate-module build like the Vercel function. |
| `pnpm check:providers` and `pnpm test:preflight` | Offline provider settings check and local verification of the [read-only database preflight](supabase/checks/social_preflight.sql). |
| `pnpm test:db` and `pnpm test:stack` | Disposable PostgreSQL policy checks. The second command adds two browsers, the Supabase client and PostgREST with simulated Auth. |
| `pnpm test:swift` | Swift tests on Mac for pulse tracking, zones, signed-in imports, guest transfer, timer handoff and recovery, authentication, Supabase sync and summaries. |
| `pnpm test:watch` | Unsigned generic iPhone and Watch timer builds, embedded app, icons, privacy manifests, identifiers, versions and linkage. Requires full Xcode with both SDKs. |
| `pnpm test:watch-ui` | Dry Contrast sessions on fresh Watch SE and Ultra simulators. Requires XcodeGen and the [Watch simulator models](docs/WATCH_TEST.md). |
| `pnpm test:iphone` | Signed-in Watch imports, guest timer recovery, zone editor, manual logs and automatic recaps in a disposable iPhone simulator. Requires Xcode and an installed iOS runtime. The [optional live test](docs/SUMMARIES.md#local-verification) also calls the local Go backend. |

### Mobile screenshots

Set `MOBILE_SHOTS` to a directory when running `pnpm test:mobile`. Set `MOBILE_ORIGIN` if the server uses a different port. To repeat the journeys in WebKit, set `MOBILE_WEBKIT` to the Playwright WebKit executable.

These [Safari](docs/mobile/ios-safari-390x844.png), [in-app browser](docs/mobile/ios-in-app-390x844.png) and Chrome captures predate the Activities tab. The mobile check also captures the current Activities screen when `MOBILE_SHOTS` is set.

| Viewport | Home | End of history |
| --- | --- | --- |
| 390 × 844 | [Weekly chart](docs/mobile/390x844-weekly-chart.png) | [Bottom tabs](docs/mobile/390x844-home-bottom.png) |
| 844 × 390 | [Weekly chart](docs/mobile/844x390-weekly-chart.png) | [Bottom tabs](docs/mobile/844x390-home-bottom.png) |
| 320 × 568 | [Weekly chart](docs/mobile/320x568-weekly-chart.png) | [Bottom tabs](docs/mobile/320x568-home-bottom.png) |
| 568 × 320 | [Weekly chart](docs/mobile/568x320-weekly-chart.png) | [Bottom tabs](docs/mobile/568x320-home-bottom.png) |

## Release checks

- [iPhone and Watch TestFlight preparation](docs/TESTFLIGHT.md) covers signing, app resources, matching identifiers and versions, and how to inspect the archive.
- [Landing page release checks](docs/LANDING_RELEASE.md) cover clean builds, browser history, sign-in returns and page load failures.

## Later work

The [wearable plan](WEARABLES.md) covers continuous recording, handoff testing, signed-in synchronization and sensor testing on SE and Ultra. Before release, verify delayed Health sync and recap privacy on real iPhones, validate multiuser access and moderation, plan App Store distribution and review consent before adding paid features. Keep core tracking free.
