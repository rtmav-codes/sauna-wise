# SaunaWise

Personal prototype for iPhone, Apple Watch and the web. Guest mode works without credentials. Completed Watch sessions queue for the paired iPhone guest journal. The authenticated web client can sync to a configured Supabase project. Native accounts remain local. Billing is not enabled.

## Run locally

- Open SaunaWise.xcodeproj and run SaunaWise on an iPhone simulator or SaunaWiseWatch on a Watch simulator. Regenerate with `xcodegen generate` after editing project.yml. Physical devices need signing and HealthKit provisioning.
- Run `pnpm install` and `pnpm dev` with Node 22.12+. Open http://127.0.0.1:4317. The web app stores data in browser local storage.
- Run `pnpm test` for timer and calendar checks. With the web server running and Chrome installed, run `pnpm browser` for the workout journey and `pnpm test:social` for mobile and desktop feed and profile flows. Use a local build without provider credentials for the guest tests.

## Social preview

Home shows weekly progress. Start opens session selection and Insights contains history. After saving a workout, choose Share workout to add a caption, optional photo and audience. Leaving the recap keeps the session private. Deleting a post leaves the journal entry intact.

In guest mode, Feed uses sample people. Likes, follows, comments, avatar changes and audience choices remain on the current device. No other users receive posts or notifications. Public and Followers demonstrate the interface only. Web reports and blocks are local simulations. Profile settings let you change preferences and sign out. Browser data and photos count toward local storage limits. The navigation bar stays at the bottom. Open the profile and notifications from the top right.

## First physical Watch test

1. Connect the paired iPhone to the Mac, unlock both devices, trust the Mac and enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) on both when prompted. Sign into Xcode with your [Apple Account](https://developer.apple.com/help/account/basics/about-your-developer-account).
2. In SaunaWise.xcodeproj choose automatic signing and the same team for SaunaWise and SaunaWiseWatch. Keep the companion bundle identifier in sync if Xcode needs unique bundle IDs.
3. Run SaunaWiseTimer on the phone and SaunaWiseWatchTimer on the paired Watch for a timer-only build without HealthKit. Choose guest on iPhone. Use the normal SaunaWise and SaunaWiseWatch schemes for Apple Health when provisioned.
4. At room temperature, start a contrast timer on Watch, advance a stage, pause, resume and finish. Check the iPhone guest history after delivery. Reopen both apps and check that the entry appears only once. Transfers use WatchConnectivity background delivery and may be delayed. The web app does not receive these records.
5. Never use the SE in a sauna or any Apple Watch in a steam room. Run a dry test away from heat and water.

## Hosted web development

Apply `supabase/migrations/20261221000000_social.sql` once to a new Supabase project. The files under `supabase/tests/` are for a disposable local PostgreSQL cluster only. Set the two public Vite variables described below for the preview environment and redeploy with `vercel deploy --target preview`. Allow the exact HTTPS callback URL in Supabase. The app uses email/password when configured and optional provider sign-in. Vercel deployment protection is separate from SaunaWise sign-in.

Use two test accounts in separate browser profiles. Set a unique username and public profile, post a captioned workout, refresh Feed from the other account, follow and comment. Check that journal notes remain private. Followers are self-selected, without approval. Public profiles expose profile preferences, including unit, favorite and goal. Keep real sensitive data out of this prototype. Wait for Account synced before closing a tab. Failed writes may be lost if the page reloads. Guest records are never automatically uploaded.

## Testing

Choose Continue as guest on iPhone or web. Watch keeps its own journal and forwards completed sessions to the paired guest journal. Choose a preferred mode, weekly goal and units, log a manual session, start a contrast session, pause and resume, tap Next to change stages, then save. The ring tracks seconds within each minute. Contrast starts with sauna and alternates with ice bath. Try closing and reopening during an active session.

Test SE and Ultra separately under normal conditions. Keep devices outside steam rooms and excessive heat. Use manual logging when a device stays outside. See [Apple water resistance guidance](https://support.apple.com/en-us/109522) and [temperature limits](https://support.apple.com/en-us/108766).

Apple Health access is optional and read-only. Verify both denied and granted permissions. Tap Read Apple Health in iPhone Insights or the Watch menu before testing. The active timer checks for authorized readings from the last minute of the current interval. The recap reports average and peak from available samples during unpaused intervals. The app does not start continuous sensor recording. Heart readings are not stored in the session journal. The app provides no safety monitoring.

## Provider sign-in for development

Guest mode retains the original local journal. For OAuth, enable Google and Apple in a Supabase project, register the project callback with each provider and allow the two exact redirects below in Supabase. See [PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow), [Google](https://supabase.com/docs/guides/auth/social-login/auth-google) and [Apple](https://supabase.com/docs/guides/auth/social-login/auth-apple).

- Web redirect is `http://127.0.0.1:4317/`. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` in `web/.env.local`, then restart Vite. Use a dedicated test project. Only public client configuration belongs in these variables.
- iPhone redirect is `codes.rtmav.saunawise://login`. Set `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` in the local Xcode Run scheme environment. Use the project origin without a trailing slash. The iPhone prototype uses the returned user ID to select a local journal and discards tokens, so provider users sign in again after relaunch.
- Keep provider secrets and service-role keys out of the app and repository. Test cancellation, sign-out, callback handling and switching accounts before distribution. Browser local storage and native preferences are for personal testing on a trusted device.

## Session recaps

The web app uses the [Chrome Prompt API](https://developer.chrome.com/docs/ai/prompt-api) when its model is already available. Compatible iPhones use [Apple Foundation Models](https://developer.apple.com/documentation/foundationmodels/languagemodelsession). Only mode, timing and session statistics go into the prompt. The Watch and devices without a ready model show calculated analysis. No remote AI service receives session data.

## Planned before public release

- Pair sessions across devices, validate live heart rate and add zones where supported, and test on SE and Ultra.
- Keep core tracking free. Validate hosted multiuser access and add moderation workflows. Add consistency challenges. Keep health metrics private by default.
- Gate premium features with explicit consent and reviewable data selection. Plan App Store enrollment and distribution after personal testing.

See the [wearable integration plan](WEARABLES.md) for platforms, implementation order and device verification.
