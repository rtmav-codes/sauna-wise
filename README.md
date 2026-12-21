# SaunaWise

Personal iPhone, Apple Watch and web prototype for sauna, steam room, ice bath and Contrast sessions. Guest mode works without credentials. Billing is disabled.

## First Apple Watch test

Start with the [iPhone and Watch SE walkthrough](docs/WATCH_TEST.md). It covers pairing, Developer Mode, signing, installation, a dry Contrast session and troubleshooting. Test at room temperature. [Apple advises against wearing the SE in a sauna or any Apple Watch in a steam room](https://support.apple.com/en-us/109522).

1. Open `SaunaWise.xcodeproj` in Xcode. Use the same signing team for both targets. Regenerate the project with `xcodegen generate` after changing `project.yml`.
2. Run **SaunaWiseTimer** on the paired iPhone, choose **Continue as guest**, then run **SaunaWiseWatchTimer** on the Watch. These schemes omit HealthKit. Save preferences on each device.
3. Finish one two-stage Contrast timer on the Watch. After background delivery, check **Insights → History** on iPhone. Reopen both apps and look for one matching entry on each. Active timers run independently.

## Run the web app

With Node 22.12+ and pnpm installed, run `pnpm install --frozen-lockfile` and `pnpm dev`. Open [the local web app](http://127.0.0.1:4317/). Choose **Continue as guest**, select a unit, favorite mode and weekly goal, then try both manual logging and a timed session. Pause and resume, reload mid-session and use **Next** to change Contrast stages.

Home shows weekly progress. Start opens the session menu. Insights contains history. The profile and notifications open from the top right. On the recap, **Share workout** opens a caption, optional photo and audience picker. Skipping this step keeps the entry private. Removing a post preserves the workout.

## Accounts and privacy

| Where | What persists |
| --- | --- |
| Watch | Local guest journal. Completed guest entries queue for the paired iPhone guest journal. Acknowledgements and session IDs protect against replay. |
| iPhone | Local journals by guest or signed-in user. The feed is a local preview. A provider user signs in again after relaunch. |
| Web guest | Journal, sample feed, profile, photos and interactions in this browser only. Guest records never upload automatically. |
| Signed-in web | Configured Supabase journal, profile and account feed. Explicitly shared posts appear for their audience on refresh. Active timers stay in the browser. |

Use synthetic workouts and trusted devices. Public posts are visible to signed-in accounts. Follows take effect without approval. Visible profiles include unit, favorite and goal. Comments, photos and captions can identify you. Wait for **Account synced** before leaving a tab. Failed writes may be lost on reload. Browser storage has a size limit.

- [Google and Apple sign-in](docs/SIGN_IN.md) covers the two public client settings, dashboard credentials, exact return URLs and live callback checks. Keep secrets out of the client and repository.
- [Supabase feed tests](docs/SOCIAL_TEST.md) cover local verification and the hosted two-account checklist. Apply [the migration](supabase/migrations/20261221000000_social.sql) once to a fresh test project. Keep `supabase/tests` local. A hosted web build needs the public Vite variables at build time. Vercel deployment protection is separate from app sign-in.

## Health and session summaries

Use **SaunaWise** and **SaunaWiseWatch** with HealthKit provisioning for read-only Health access. Tap **Read Apple Health** in iPhone Insights or the Watch menu. Test access granted and denied separately. The timer looks for recent readings within the current active interval. The recap can show average and peak across unpaused intervals. Heart readings stay out of the journal. The app provides no safety monitoring.

[Session summaries](docs/SUMMARIES.md) start with calculated facts. Compatible Apple devices and browsers can generate a short on-device recap when a model is available. The Watch keeps calculated results. The prompt contains mode, timing and comparison only.

## Reproduce the checks

Run commands from the repository root. All use local or synthetic data.

| Command | What to expect |
| --- | --- |
| `pnpm test` and `pnpm build` | JavaScript unit tests and production web build. |
| `pnpm browser` and `pnpm test:social` | Mobile and desktop guest journeys. Keep `pnpm dev` running with provider variables unset. Requires Chrome. |
| `pnpm test:auth`, `pnpm test:network`, `pnpm test:ai` | Isolated Chrome checks for auth, account feed and summary behavior. No dev server required. |
| `pnpm test:db` and `pnpm test:stack` | Disposable PostgreSQL policy checks. The second command adds two browsers, the Supabase client and PostgREST with simulated Auth. |
| `pnpm test:swift` | Swift tests on Mac for zones, guest transfer, authentication and summaries. Append `ai --live` to probe the installed Apple model. |
| `pnpm test:watch` | Unsigned generic iPhone and Watch timer builds, embedded app, identifiers, versions and linkage. Requires full Xcode with both SDKs. |

## Later work

The [wearable plan](WEARABLES.md) covers continuous recording, live timer handoff, signed-in synchronization, zone configuration and display, and testing on SE and Ultra. The current zone helper has synthetic tests only. Before release, validate multiuser access and moderation, plan App Store distribution and review consent before adding paid features. Keep core tracking free.
