# Testing the SaunaWise account feed

**Without credentials**, use the [local checks](#local-checks-without-accounts) to rehearse the two-browser flow. If only those checks have run, mark the hosted run **untested**. Web and iPhone use the same account feed. Watch imports sync through iPhone.

**For a hosted run**, use two clean browser profiles on the same web build with an isolated Supabase test project. Follow [database setup](#one-time-migration), [preflight](#read-only-hosted-preflight), [Data API settings](#data-api-settings) and [sign-in](#hosted-setup-for-a-separate-manual-run), then run the [acceptance checklist](#two-account-acceptance-checklist). Use synthetic data throughout.

## Local checks without accounts

Run from the repository root. No dev server, provider credentials, devices or existing database are needed.

| Command | Prerequisites | What it checks |
| --- | --- | --- |
| `pnpm test` and `pnpm test:swift sync` | Node 22.12+ with dependencies and Swift on macOS | Exercise both clients’ row formats, session links, retries and social actions using isolated transports. |
| `pnpm test:network` | Node 22.12+, installed dependencies and Chrome | Playwright renders [the account feed](../web/network.js) in offline browser contexts. The Supabase JS client sends queries to an in-memory mock. Two identities exercise visibility, follows, likes, comments, reports, blocking, pagination, delayed requests and failed saves. |
| `pnpm test:db` | A non-root user with `initdb`, `pg_ctl` and `psql` on PATH, tested on PostgreSQL 17 | Applies both migrations and runs [policy assertions](../supabase/tests/policies.sql) as `anon` and `authenticated` with three synthetic users. Local SQL supplies stand-ins for `auth.users` and `auth.uid()`. |
| `pnpm test:preflight` | Same PostgreSQL tools as `test:db` | Tests [installation readiness and preflight](../tests/hosted-preflight.sh) for a fresh project, name conflicts, missing prerequisites, a clean installation and deliberately changed metadata. No hosted connection. |
| `pnpm test:stack` | Prerequisites for `test:network` and `test:db` plus `pg_config` and PostgREST | Runs the database checks, then invokes the [local integration harness](../tests/local-stack.mjs) against the same temporary cluster. |
| `sh scripts/test-swift.sh stack` | Same as `test:stack` plus Swift on macOS | Adds the iPhone store to the browser run. Checks that both clients can read and edit the same workouts, posts and comments through PostgREST. |

For the full test put [PostgREST](https://github.com/PostgREST/postgrest/releases) on PATH or run `POSTGREST=/absolute/path/to/postgrest pnpm test:stack`. The verified combination used PostgreSQL 17.9 and PostgREST 16.8. Both servers use private Unix sockets. Use a short checkout path if your OS reports that a socket path is too long.

In `pnpm test:stack`, two isolated Chrome sessions open `/?app=1` on an intercepted production origin. The test simulates provider settings, OAuth redirects, token exchange and identity lookup. It checks both PKCE challenges. The Supabase JS client sends database calls to local PostgREST with short-lived synthetic identities. The test covers journal retry, publish retry, profile and post visibility, follow and unfollow, likes, comments, reports, rejected deletion followed by reconnect, successful deletion, journal privacy and blocking. Run `pnpm test:landing` against the dev server separately for **Open app**, browser history and failed returns.

The [database runner](../supabase/tests/run-local.sh) disables TCP, uses a private Unix socket on port 55432 and removes the temporary cluster on exit. The [preflight test](../tests/hosted-preflight.sh) runs a copy of that runner with the same [fixture](../supabase/tests/local.sql). It checks the query in a [read-only transaction](https://www.postgresql.org/docs/17/sql-set-transaction.html) as both administrator and `anon`, then checks exact failures for deliberate changes that roll back locally. **Keep everything under `supabase/tests` and the shell test local.** Verify hosted account sharing separately.

## One-time migration

Have the owner confirm the project URL is `https://mqkpbgpjmdvhooxtstqz.supabase.co` and that it is isolated for testing. The catalog checks cannot verify the selected project.

- **First-install readiness only.** In **SQL Editor → New query**, run only [social_install.sql](../supabase/checks/social_install.sql). Require one row with `READY` and `none`. Stop here for a readiness review. On `STOP`, an error or missing output, inspect the [failed prerequisites](SIGN_IN.md#prepare-supabase) and leave the database unchanged.
- **Existing or uncertain installation.** If either migration may already have run or the check reports `existing_app_objects`, go directly to the [read-only preflight](#read-only-hosted-preflight).
- **Future first installation.** Apply [20261221000000_social.sql](../supabase/migrations/20261221000000_social.sql) before [20261224000000_thermal_sync_and_rls.sql](../supabase/migrations/20261224000000_thermal_sync_and_rls.sql) on a fresh project. The latter adds thermal fields, unique session and workout links, and the current profile and post policies. Only the owner should perform the [separate one-time installation](SIGN_IN.md#prepare-supabase) after authorization and a clean readiness check. Keep `supabase/tests` local.

## Read-only hosted preflight

1. After both migrations and **before the first sign-in**, open a separate [SQL Editor](https://supabase.com/docs/guides/database/overview) query in the same project with the default database role and search path.
2. Paste **only** [social_preflight.sql](../supabase/checks/social_preflight.sql) and run it in full. Its single `SELECT` reads only PostgreSQL catalogs. It needs no connection string, API keys or user IDs and never calls the blocking helper.
3. Require exactly one row with `result` equal to `PASS` and `failed_checks` equal to `none`. On `FAIL`, an error or missing output, stop before sign-in. Check the selected project and compare the indicated settings with both migrations. Have the owner resolve discrepancies and rerun the preflight. Avoid replaying migrations or widening grants to clear a failure.

| Failure label | What to inspect |
| --- | --- |
| `api_roles`, `authenticated.access` | Both API roles must exist without superuser or RLS bypass. Check authenticated access to `public`, `auth` and `auth.uid()`. |
| `<table>.schema`, `<table>.defaults` | The eight public tables, column order, types, nullability, primary keys and [cascading foreign keys](https://www.postgresql.org/docs/17/catalog-pg-constraint.html). Check the private profile default and generated comment ID and creation time. |
| `<table>.anon`, `<table>.authenticated` | [Effective table and column privileges](https://www.postgresql.org/docs/17/functions-info.html), including inherited grants. The `anon` role should have none. Authenticated comment inserts allow only `id`, `user_id`, `post_id` and `body`. |
| `<table>.rls`, `<table>.policies` | [Row level security](https://www.postgresql.org/docs/17/ddl-rowsecurity.html), ownership and the exact set of 17 [policies](https://www.postgresql.org/docs/17/view-pg-policies.html), including commands, roles, mode, `USING` and `WITH CHECK`. |
| `sauna_private.*` | Private schema access and `blocked(uuid)` including owner, definition, [security definer](https://www.postgresql.org/docs/17/sql-createfunction.html), empty search path and execute rights. |

The check compares PostgreSQL's rendering of policy expressions. A different server version or search path can require review even for equivalent SQL. A pass covers the listed metadata only. It leaves other constraints, indexes, triggers, other exposed objects, actual user sessions and [Data API configuration](https://supabase.com/docs/guides/api/securing-your-api) unverified.

## Data API settings

After `PASS`, open **Integrations → Data API** in the same Supabase project.

1. In **Overview**, confirm **Enable Data API** is on.
2. In **Settings → [Exposed schemas](https://supabase.com/docs/guides/api/using-custom-schemas)**, include `public`. Keep `auth` and `sauna_private` unexposed. Preserve the migrations' grants.
3. Set **Max rows** to at least 500 and save. The [feed](../web/social.js) and [journal sync](../web/cloud.js) treat shorter pages of related rows as the end. Rerun the read-only check after any grant or policy changes.

## Hosted setup for a separate manual run

This run writes test data and checks project-wide totals. Keep it off production. Before signing in, have the owner run the [counts query](#verify-report-and-deletion-totals). Expect all zeros. If rows already exist, stop and arrange an isolated run with the owner. Record the build revision and prepare two clean browser profiles with separate storage and a small synthetic PNG. Use one app tab per profile. A and B identify **accounts** throughout, including after the browser swap.

1. In **Authentication → Sign In / Providers**, turn on [Allow new users to sign up](https://supabase.com/docs/guides/auth/general-configuration) for first-time accounts. Keep **Allow anonymous sign-ins** off because [anonymous users receive the authenticated role](https://supabase.com/docs/guides/database/postgres/row-level-security).
2. Local Vite can exercise the hosted database without a deployment or changes to Vercel. Verify the [local web return and provider callbacks](SIGN_IN.md#match-the-two-redirects). Have the owner configure [the web build's public settings](SIGN_IN.md#supply-the-two-public-values) for this test project and restart `pnpm dev`.
3. In both browser profiles open `http://127.0.0.1:4317/`. Choose **Open app** on the landing page. Expect `/?app=1` and **Get started**. If sign-in is unavailable, stop and check provider configuration.
4. Choose a sign-in route below. Use different verified emails because [Supabase can link providers with the same email](https://supabase.com/docs/guides/auth/auth-identity-linking). Finish each sign-in in the browser profile that started it.
5. Confirm the return to the original root, the absence of callback parameters and **two distinct users** under **Authentication → Users**. Stop if either browser opens a guest journal or both logins resolve to the same account.

| Coverage | Sign-in route |
| --- | --- |
| Feed and both OAuth providers | After [Google](SIGN_IN.md#google) and [Apple](SIGN_IN.md#apple) setup, run [`pnpm check:oauth --local`](SIGN_IN.md#check-a-configured-build) in another terminal. It stops before consent. Choose **Continue with Google** for A and **Continue with Apple** for B. |
| Feed only | Use two different accounts with one enabled provider or [web email](SIGN_IN.md#optional-web-email). Choose **Continue with email → Sign in with email** or **Create an account → Sign up with email** and confirm in the original browser profile. Record each skipped provider as **untested**. |

## Two-account acceptance checklist

The two browsers update independently. After a profile edit or workout, close the profile or leave the recap and wait for **Account synced**. After a feed action, wait for **Updating…** to clear. Close any dialog and choose **Feed → Discover → Refresh** in the other browser to see changes. Only reload a synced tab.

### Prepare the two journals

1. In each browser choose Celsius and a weekly goal of 3, then **Save preferences**. Both journals should be empty. **Feed → Discover** should show **No workouts in your feed yet.**
2. Use **Profile → Edit profile → Save changes**. Give A the display name `Alpha`, username `qa.alpha` and bio `Alpha bio`. Give B `Bravo`, `qa.bravo` and `Bravo bio`. Confirm **Private** on both profiles and choose **Done**.
3. For each row below choose **Home → Sauna → Log manually**. Enter the values, select the listed audience under **Post to Feed** and choose **Save session**. Each save creates one post automatically. From the recap choose **Edit post**, check **ACCOUNT FEED**, enter the caption and choose **Save changes**. Attach the PNG only to `A-open` and wait for its preview.
4. For the 6-minute workout, check **Feed → Discover** and delete that post before continuing. Confirm the workout remains in **Activities**. This exercises deletion before the two-account visibility checks.

| Account | Minutes | Synthetic °C | Private notes | Audience | Caption |
| --- | ---: | ---: | --- | --- | --- |
| B | 5 | 11 | `B-note-1` | Public | `B-open` |
| A | 6 | 12 | `A-note-1` | Public | `A-remove` |
| A | 7 | 13 | `A-note-2` | Public | `A-open` |
| A | 8 | 14 | `A-note-3` | Followers | `A-circle` |

Reload both tabs. Open **Activities** from Home. A should have three rows and B one. Open the recaps to check the notes and temperatures. The 6-minute entry should offer **Share workout** and all published entries **Edit post**. Check [totals](#verify-report-and-deletion-totals) before adding any interactions.

### Check visibility and interactions

After sign-in, open the browser Network panel, clear prior traffic and choose **Feed → Discover → Refresh**. Inspect only the **Response** tab for `posts` and `profiles` reads in place. Leave headers, cookies and credentials alone. Following narrows the request to followed authors. Discover requests posts without an author filter. The app also filters locally, so **fail the step if the response includes a row the viewer should not see**, even if the card is hidden. Close the panel before switching logins.

Close the share preview, profile or comments dialog after each check. After a reload, reopen **Feed**. The **•••** button opens **Delete post** on your own card and **Post options** on another account's card.

| Step | Expected result |
| --- | --- |
| 1. Refresh B, then open **Share** on `A-open`. | Discover returns `B-open` and `A-open` only. A appears as **Anonymous** with the public caption and photo. The profile response omits A. The `A-open` card shows 13°C. The share preview omits A's identity, photo and any link. No feed post, post response or share text contains private notes, `temps` or `splits`. |
| 2. B chooses **Follow** on `A-open` and opens **Following**. | Only `A-open` and `A-circle` appear, both anonymously. The 6-minute session remains absent. B's own history still has only one entry. |
| 3. A chooses **Profile → Settings → Profile visibility → Followers → Save visibility → Done**. B refreshes and opens A's identity. | **Followers-only profile** shows Alpha, the handle and bio. **Public workouts** lists only `A-open`. Both posts remain visible in the feed. Share text still omits Alpha. |
| 4. B chooses **Unfollow** and checks Following and Discover. A then sets profile visibility to **Public**. B refreshes again. | After unfollow, `A-circle` disappears from Discover and its response, Following is empty and A becomes anonymous again. With a public profile, **Share** on `A-open` now includes Alpha, but `A-circle` stays hidden until B follows again. |
| 5. B follows A again. Both like `A-open`. B unlikes it, submits spaces in **Comments**, posts a temporary comment, deletes it using **Delete comment**, then posts `First`. A refreshes and posts `Second`. Reload both pages and reopen Feed. | Spaces add no comment. Only A has a selected like. Both see one like and two comments in order. B appears as **Anonymous** to A in the thread. Only A can delete this post. |
| 6. B chooses **Post options → Report post** on `A-open`, reloads and repeats. A opens **Delete post** on `A-open` and chooses **Close**. Check [totals](#verify-report-and-deletion-totals), then A confirms **Delete post** and checks totals again. | Both reports show **Post reported.** The app handles the duplicate. Cancel leaves one report and the post intact. Confirmation removes `A-open`, its interactions and its report. A still has three journal entries after reload. |
| 7. B chooses **Post options → Block author** on `A-circle`. Refresh both browsers. | B sees only `B-open`. A sees only `A-circle`. The deleted 6- and 7-minute posts stay hidden. Check both Discover responses and totals again. |
| 8. Both choose **Profile → Settings → Sign out**. Reload, swap logins between browsers, verify the handle under **Profile**, then check **Activities** and **Feed → Discover**. | Both profiles return to `/?app=1` with sign-in controls and no journal. After the swap, A sees three journal entries and one shared post, `A-circle`. Neither deleted post reappears in the new browser. The 6- and 7-minute recaps offer **Share workout** again. B sees one journal entry and only `B-open` in Feed. Blocking persists. |

### Check iPhone and web sync

Run this separately from the counts below using a test account with no real journal or Watch history. Configure both clients for the same test project. Use only synthetic sessions at room temperature.

1. Sign in on web and iPhone. Edit a display name and weekly goal on web. Refresh the iPhone journal or Feed and verify both settings. Change the unit on iPhone and select **Feed → Refresh** on web.
2. Save one manual session and one timed Contrast workout on web. Refresh the phone and check the dates, duration, stages, temperatures and one post per workout. Confirm notes are absent from Feed.
3. Disconnect the signed-in phone, save a session with a venue, humidity and a check-in, then reopen the app. Restore connectivity and refresh. Confirm a single matching workout and post on web. Check the venue and conditions on the post and the private check-in in the recap.
4. Import a synthetic Watch workout through the phone and resend it. Confirm the journal and Feed each show it once on both clients. Delete its post on one client, refresh the other and check that the journal entry survives.
5. Use a second account to test follows, likes, comment creation and deletion, block and unblock. Refresh after each change. On web use **Feed → Blocked → Unblock**. Check that unblocking restores public posts without restoring the follow.

### Verify report and deletion totals

For this **isolated synthetic run only**, run the following separate, read-only query as the test project administrator in SQL Editor. It counts application rows and returns no row contents. These totals check persistence and cascades. They cannot establish what a signed-in viewer can read.

```sql
select (select count(*) from public.profiles) as profiles,
       (select count(*) from public.workouts) as workouts,
       (select count(*) from public.posts) as posts,
       (select count(*) from public.likes) as likes,
       (select count(*) from public.comments) as comments,
       (select count(*) from public.reports) as reports,
       (select count(*) from public.follows) as follows,
       (select count(*) from public.blocks) as blocks;
```

| Checkpoint | Profiles | Workouts | Posts | Likes | Comments | Reports | Follows | Blocks |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Before sign-in | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| After preparing the journals | 2 | 4 | 3 | 0 | 0 | 0 | 0 | 0 |
| Step 6 after cancel | 2 | 4 | 3 | 1 | 2 | 1 | 1 | 0 |
| Step 6 after deletion | 2 | 4 | 2 | 0 | 0 | 0 | 1 | 0 |
| Step 7 after block | 2 | 4 | 2 | 0 | 0 | 0 | 0 | 1 |

### Handle failures

- For a rejected sign-in, expect a clear error, a cleaned address and no journal. Retry in the same profile. If the app shows the load recovery screen, restore connectivity and choose **Try again**. Record a blank screen or a stale journal as a failure.
- **Retry loading journal** means sign-in succeeded but the initial data load failed. Recheck the project, preflight, Data API and connectivity, then retry in the same browser.
- **Unsynced changes** or **Retry sync before opening the feed** means the tab may hold a pending write. Keep it open, restore connectivity and use **Retry** if still needed. After a publish retry, confirm exactly one matching post in Discover and one workout in the author's history. For **Username taken**, correct the username before retrying.
- If a feed action fails, close the dialog, refresh both feeds and check whether the change already landed before trying again. If either account sees a forbidden row in the UI or response, stop the run and record the failing step and table only.

## Limits to keep in mind

- Public means visible to signed-in users. Following takes effect immediately. A hidden profile can still have identifiable captions, photos and a user ID on visible posts. Visible profile rows also include unit, favorite mode, goal and venue presets. Posts can include venue, temperature and humidity. The default is Public for private and public profiles and Followers for followers-only profiles.
- The app requests only the owner's journal and projects specific fields on posts. The UI alone cannot prove that arbitrary cross-user database requests are denied. The local policy tests exercise those denials. Manual entries have no timed splits.
- Reports have no in-app moderation inbox. Blocking and removing a follow use separate writes. If the block succeeds but the follow count stays at one, record the partial failure.

## Record results and clean up

Record the build revision, browser versions, sign-in methods, preflight result, failed check labels, step outcomes, totals and any sanitized error code. Mark each step **pass**, **fail** or **untested**. Report a hosted pass only after both accounts match all eight steps and all count checkpoints. Omit URLs, email addresses, credentials, identifiers, session data, screenshots and network exports.

After syncing, sign out both browsers and clear the test site's data in both profiles. Have the owner retire the disposable accounts under the test project's cleanup procedure. If both test users are removed from Auth, rerun the counts query to confirm the migration's cascading deletes returned all eight counts to zero. Investigate residual rows with the owner and leave unrelated data intact.
