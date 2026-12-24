# SaunaWise

Personal iPhone, Apple Watch and web prototype for sauna, steam room, ice bath and Contrast sessions. The iPhone app requires sign-in. Watch and web support local guest sessions. Billing is disabled.

[SaunaWise](https://sauna-wise.vercel.app/) shows the landing page on your first visit. Choose **Open app** to sign in or continue as a guest. Returning guests, signed-in browsers and Home Screen launches go straight to the app. You can always [view the landing page](https://sauna-wise.vercel.app/landing/) or [open the app directly](https://sauna-wise.vercel.app/?app=1).

The landing page lives in `web/landing/`. Its three room images are original GPT-generated artwork. The Watch illustration uses the actual SwiftUI dial with an example session and synthetic heart rate. [Desktop](docs/design/landing-desktop.jpg) · [Phone](docs/design/landing-phone.jpg) · [Watch SE](docs/design/watch-se.png) · [Watch Ultra](docs/design/watch-ultra.png)

For account testing, start with the [Google and Apple setup guide](docs/SIGN_IN.md). The web build enables sign-in when both public Supabase settings are present. Run `pnpm check:oauth --google` or `pnpm check:oauth --apple` to check the deployed provider handoff up to the consent screen.

## First Apple Watch test

Start with the [physical Watch installation checklist](docs/WATCH_DEVICE_TEST.md). The [SE and Ultra walkthrough](docs/WATCH_TEST.md) covers a dry Contrast session, history transfer and troubleshooting. Test at room temperature. [Apple advises against wearing the SE in a sauna or any Apple Watch in a steam room](https://support.apple.com/en-us/109522).

1. Run `pnpm check:watch` for an offline preflight. Open `SaunaWise.xcodeproj` in Xcode. The iOS build needs Google's pinned LiteRT-LM framework. If SwiftPM stalls, run `sh scripts/prepare-gemma-runtime.sh` before building. Use the same signing team for both app targets. Regenerate the project with `xcodegen generate` after changing `project.yml`.
2. Run **SaunaWiseTimer** on the paired iPhone, sign in, then run **SaunaWiseWatchTimer** on the Watch. These schemes omit HealthKit. Save preferences on each device.
3. Finish one two-stage Contrast timer on the Watch. After background delivery, check **Insights → History** on iPhone. Reopen both apps and look for one matching entry on each. Then check [delivery recovery](docs/WATCH_TEST.md#check-recovery-on-the-same-pair).

Open a transferred row to see its recap and [AI summary options](docs/SUMMARIES.md). If the phone was signed out, the next account to sign in claims unassigned entries. Use **Resend to iPhone** on the Watch to recover missing history after a phone replacement.

## Run the web app

With Node 22.12+ and pnpm installed, run `pnpm install --frozen-lockfile` and `pnpm dev`. Open [the local landing page](http://127.0.0.1:4317/landing/) or [the local app](http://127.0.0.1:4317/?app=1). Choose **Continue as guest**, select a unit, favorite mode and weekly goal, then try both manual logging and a timed session. Pause and resume, reload mid-session and use **Next** to change Contrast stages.

Home shows weekly progress. Start opens the session menu. Insights contains history. The profile and notifications open from the top right. On the recap, **Share workout** opens a caption, optional photo and audience picker. Skipping this step keeps the entry private. Removing a post preserves the workout.

## Accounts and privacy

| Where | What persists |
| --- | --- |
| Watch | Completed sessions stay on the Watch and queue for the signed-in account on the paired iPhone. Acknowledgements and session IDs protect against replay. |
| iPhone | Journals and onboarding preferences stay local to each profile. Keychain restores Google and Apple sessions across launches. The feed is a local preview. |
| Web guest | Journal, sample feed, profile, photos and interactions in this browser only. Guest records never upload automatically. |
| Signed-in web | Configured Supabase journal, profile and account feed. Explicitly shared posts appear for their audience on refresh. Active timers stay in the browser. |

Use synthetic workouts and trusted devices. Public posts are visible to signed-in accounts. Follows take effect without approval. Visible profiles include unit, favorite and goal. Comments, photos and captions can identify you. Wait for **Account synced** before leaving a tab. Failed writes may be lost on reload. Browser storage has a size limit.

- [Google and Apple sign-in](docs/SIGN_IN.md) covers the two public client settings, dashboard credentials, exact return URLs and live callback checks. Keep secrets out of the client and repository.
- [Supabase feed tests](docs/SOCIAL_TEST.md) cover local verification and the hosted two-account checklist. Check [installation readiness](docs/SIGN_IN.md#prepare-supabase) before applying the migration to a fresh test project. Keep `supabase/tests` local. A hosted web build needs the public Vite variables at build time. Vercel deployment protection is separate from app sign-in.

## Health and session summaries

Use **SaunaWise** and **SaunaWiseWatch** with HealthKit provisioning. In iPhone Insights, tap **Read Apple Health** for the recap’s average and peak across unpaused intervals. When a Watch timer starts, allow Heart Rate reads and Workouts access. The Watch uses a live workout for wrist-down collection and discards the workout when the timer ends. It checks the latest reading every second. HealthKit determines when new measurements arrive. Heart readings stay out of the journal and Watch transfers. The app provides no safety monitoring.

Open **Heart rate zones** under **Start** or **Insights** on iPhone or below the session choices on Watch. Try draft cutoffs in the synthetic preview before saving. The web timer includes a manual reading panel. Each device and profile has separate settings. Zone breakdowns count individual readings. No time in zone is inferred. See [how to test zones](WEARABLES.md).

[Session summaries](docs/SUMMARIES.md) start with calculated facts. An iPhone with an imported [Gemma 3 270M IT model](docs/GEMMA.md) tries that first. Apple and Chrome on-device models can also generate recaps. Watch keeps the calculated result.

**Optional OpenAI summaries** use the [Go backend](summary). For local testing, start the API with `go run ./cmd/saunawise -env-file /absolute/path/to/private/.env` in a separate terminal, or supply `OPENAI_API_KEY` to the server process and run `pnpm dev:api`. Never include the key in web or app settings. In the local web app or iPhone simulator open a saved recap and choose **Summarize with OpenAI**. Only that explicit request shares timing facts. For physical iPhones and the hosted web app see [hosted setup](docs/SUMMARIES.md#hosted-web-and-physical-iphone).

## Reproduce the checks

Run commands from the repository root. All use local or synthetic data.

| Command | What to expect |
| --- | --- |
| `pnpm test` and `pnpm build` | JavaScript unit tests and production web build. |
| `pnpm test:landing` | With Chrome and `pnpm dev`, check first visits, Back and Forward, failed loads, callback cleanup, touch zoom, motion preferences and four session modes at 320, 390 and 1440 px. External traffic is blocked. Set `LANDING_SHOTS` to a directory to save screenshots. |
| `pnpm browser` and `pnpm test:social` | Mobile and desktop guest journeys. Keep `pnpm dev` running with provider variables unset. Requires Chrome. |
| `pnpm test:mobile` | Check reload, rotation, browser controls and form text sizes at 390×844 and 320×568 in both orientations. The Chrome run also checks safe areas and verifies pinch zoom stays off. See [mobile branch conflicts and production checks](docs/MOBILE_REVIEW.md). |
| `pnpm test:auth`, `pnpm test:network`, `pnpm test:ai` | Isolated Chrome checks for auth, account feed and summary behavior. No dev server required. |
| `pnpm test:zones` and `pnpm test:summary` | Isolated zone checks and a browser test of cloud consent, retry and display. The second command uses `pnpm dev` with a simulated API. |
| `pnpm test:go` | Server validation, session checks, rate limits, response filtering, credential isolation and a separate-module build like the Vercel function. |
| `pnpm check:providers` and `pnpm test:preflight` | Offline provider settings check and local verification of the [read-only database preflight](supabase/checks/social_preflight.sql). |
| `pnpm test:db` and `pnpm test:stack` | Disposable PostgreSQL policy checks. The second command adds two browsers, the Supabase client and PostgREST with simulated Auth. |
| `pnpm test:swift` | Swift tests on Mac for pulse tracking, zones, signed-in imports, guest transfer, timer handoff and recovery, authentication and summaries. Append `ai --live` to probe the installed Apple model. |
| `pnpm test:watch` | Unsigned generic iPhone and Watch timer builds, embedded app, icons, privacy manifests, identifiers, versions and linkage. Requires full Xcode with both SDKs. |
| `pnpm test:watch-ui` | Dry Contrast sessions on fresh Watch SE and Ultra simulators. Requires XcodeGen and the [Watch simulator models](docs/WATCH_TEST.md). |
| `pnpm test:iphone` | Signed-in Watch imports, guest timer recovery, zone editor, manual log and summary controls in a disposable iPhone simulator. Requires Xcode and an installed iOS runtime. The [optional live test](docs/SUMMARIES.md#verification) also calls the local Go backend. |

### Mobile screenshots

Run the guest dev server and set `MOBILE_SHOTS` to a directory when running `pnpm test:mobile`. Set `MOBILE_ORIGIN` if the server uses a different port. To repeat the journeys in WebKit, set `MOBILE_WEBKIT` to the Playwright WebKit executable.

Before the tab swap, the iPhone 16e simulator showed the empty guest journal in [Safari](docs/mobile/ios-safari-390x844.png) and [an in-app browser using SafariServices](docs/mobile/ios-in-app-390x844.png). The Chrome captures below show the updated tab order with synthetic sessions.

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

The [wearable plan](WEARABLES.md) covers continuous recording, handoff testing, signed-in synchronization and sensor testing on SE and Ultra. Before release, measure local inference on real iPhones, validate multiuser access and moderation, plan App Store distribution and review consent before adding paid features. Keep core tracking free.
