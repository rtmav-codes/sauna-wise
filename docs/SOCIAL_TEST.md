# Testing the SaunaWise account feed

Use a dedicated Supabase test project and **two browser profiles**. Start with the [migration](#one-time-migration) and [preflight](#read-only-hosted-preflight), verify the [Data API](#data-api-settings), then [test Google and Apple](#hosted-setup-for-a-separate-manual-run) before posting. Guest and iPhone feeds stay local.

## Local checks without accounts

Run from the repository root. No dev server, provider credentials, devices or existing database are needed.

| Command | Prerequisites | What it checks |
| --- | --- | --- |
| `pnpm test:network` | Node 22.12+, installed dependencies and Chrome | Playwright renders [the account feed](../web/network.js) in offline browser contexts. The Supabase JS client sends queries to an in-memory mock. Two identities exercise visibility, follows, likes, comments, reports, blocking, pagination, delayed requests and failed saves. |
| `pnpm test:db` | A non-root user with `initdb`, `pg_ctl` and `psql` on PATH, tested on PostgreSQL 17 | Applies the migration and runs [policy assertions](../supabase/tests/policies.sql) as `anon` and `authenticated` with three synthetic users. Local SQL supplies stand-ins for `auth.users` and `auth.uid()`. |
| `pnpm test:preflight` | Same PostgreSQL tools as `test:db`, tested on 15 and 17 | Runs [the local preflight test](../tests/hosted-preflight.sh) against a clean migration and deliberately changed metadata. No hosted connection. |
| `pnpm test:stack` | Prerequisites for `test:network` and `test:db` plus `pg_config` and PostgREST | Runs the database checks, then invokes the [local integration harness](../tests/local-stack.mjs) against the same temporary cluster. |

For the full test put [PostgREST](https://github.com/PostgREST/postgrest/releases) on PATH or run `POSTGREST=/absolute/path/to/postgrest pnpm test:stack`. The verified combination used PostgreSQL 17.9 and PostgREST 16.8. Both servers use private Unix sockets. Use a short checkout path if your OS reports that a socket path is too long.

Two isolated Chrome sessions use the production web build and Supabase JS client. The test simulates provider settings, authorization redirects, token exchange and identity lookup. It checks both PKCE challenges. All database calls go to local PostgREST with short-lived synthetic identities. The test checks publish retry, profile and post visibility, follow and unfollow, likes, comments, reports, rejected deletion followed by reconnect, successful deletion, journal privacy and blocking. No real provider tokens or hosted database are used.

The [database runner](../supabase/tests/run-local.sh) disables TCP, uses a private Unix socket on port 55432 and removes the temporary cluster on exit. The [preflight test](../tests/hosted-preflight.sh) runs a copy of that runner with the same [fixture](../supabase/tests/local.sql). It checks the query in a [read-only transaction](https://www.postgresql.org/docs/17/sql-set-transaction.html) as both administrator and `anon`, then checks exact failures for deliberate changes that roll back locally. **Keep everything under `supabase/tests` and the shell test local.** The guest feed uses sample people and local storage. Passing guest tests does not verify account sharing.

## One-time migration

This is the **same database write** as in [sign-in setup](SIGN_IN.md#prepare-supabase). If already applied, skip to the preflight. Local tests leave the hosted project untouched.

On a fresh, empty test project, the owner opens **SQL Editor → New query** and runs all of [20261221000000_social.sql](../supabase/migrations/20261221000000_social.sql) **once**, from `begin` through `commit`. This creates the eight tables, grants, helper and row level security policies. Keep `supabase/tests` local.

## Read-only hosted preflight

1. After the migration and **before the first web sign-in**, open a separate [SQL Editor](https://supabase.com/docs/guides/database/overview) query in the same project with the default database role and search path.
2. Paste **only** [social_preflight.sql](../supabase/checks/social_preflight.sql) and run it in full. Its single `SELECT` reads only PostgreSQL catalogs. It needs no connection string, API keys or user IDs and never calls the blocking helper.
3. Require exactly one row with `result` equal to `PASS` and `failed_checks` equal to `none`. On `FAIL`, an error or missing output, stop before sign-in. Check the selected project and compare the indicated settings with the migration. Have the owner resolve discrepancies and rerun the preflight. Avoid replaying the migration or widening grants to clear a failure.

| Failure label | What to inspect |
| --- | --- |
| `api_roles`, `authenticated.access` | Both API roles must exist without superuser or RLS bypass. Check authenticated access to `public`, `auth` and `auth.uid()`. |
| `<table>.schema`, `<table>.defaults` | The eight public tables, column order, types, nullability, primary keys and [cascading foreign keys](https://www.postgresql.org/docs/17/catalog-pg-constraint.html). Check the private profile default and generated comment ID and creation time. |
| `<table>.anon`, `<table>.authenticated` | [Effective table and column privileges](https://www.postgresql.org/docs/17/functions-info.html), including inherited grants. The `anon` role should have none. Authenticated comment inserts allow only `id`, `user_id`, `post_id` and `body`. |
| `<table>.rls`, `<table>.policies` | [Row level security](https://www.postgresql.org/docs/17/ddl-rowsecurity.html), ownership and the exact set of 14 [policies](https://www.postgresql.org/docs/17/view-pg-policies.html), including commands, roles, mode, `USING` and `WITH CHECK`. |
| `sauna_private.*` | Private schema access and `blocked(uuid)` including owner, definition, [security definer](https://www.postgresql.org/docs/17/sql-createfunction.html), empty search path and execute rights. |

The check compares PostgreSQL's rendering of policy expressions. A different server version or search path can require review even for equivalent SQL. A pass covers the listed metadata only. It leaves other constraints, indexes, triggers, other exposed objects, actual user sessions and [Data API configuration](https://supabase.com/docs/guides/api/securing-your-api) unverified.

## Data API settings

After `PASS`, open **Integrations → Data API** in the same Supabase project.

1. In **Overview**, confirm **Enable Data API** is on.
2. In **Settings → [Exposed schemas](https://supabase.com/docs/guides/api/using-custom-schemas)**, include `public`. Keep `auth` and `sauna_private` unexposed. Preserve the migration's grants.
3. Set **Max rows** to at least 500 and save. The [feed](../web/network.js) and [journal sync](../web/cloud.js) treat shorter pages of related rows as the end. Rerun the read-only check after any grant or policy changes.

## Hosted setup for a separate manual run

This run writes test data and checks project-wide totals. Keep it off production. Record the build revision and prepare two clean browser profiles (A and B) with separate storage and a small synthetic PNG.

1. In **Authentication → Sign In / Providers**, turn on [Allow new users to sign up](https://supabase.com/docs/guides/auth/general-configuration) for first-time accounts. Keep **Allow anonymous sign-ins** off because [anonymous users receive the authenticated role](https://supabase.com/docs/guides/database/postgres/row-level-security).
2. Set [URL Configuration and provider callbacks](SIGN_IN.md#match-the-two-redirects) for the chosen project. Local web returns to `http://127.0.0.1:4317/`. The iPhone return `codes.rtmav.saunawise://login` belongs only in Supabase. For separate production checks the origin is `https://sauna-wise.vercel.app` and the web return is `https://sauna-wise.vercel.app/`. Both providers return to Supabase first.
3. Complete the [Google](SIGN_IN.md#google) and [Apple](SIGN_IN.md#apple) console steps. Only the provider owner enters secrets in Supabase. Set [the web build's public values](SIGN_IN.md#supply-the-two-public-values) `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` from the test project.
4. For local testing, restart `pnpm dev` and run [`pnpm check:oauth --local`](SIGN_IN.md#check-a-configured-build) in another terminal. It stops before consent.
5. Choose **Continue with Google** in A and **Continue with Apple** in B. Use different verified emails because [Supabase can link providers with the same email](https://supabase.com/docs/guides/auth/auth-identity-linking). Complete consent in each original browser profile. Confirm the return to the original root and **two distinct users** under **Authentication → Users** before continuing.

For a feed-only run, [web email](SIGN_IN.md#optional-web-email) also works. Use **Continue with email → Sign in with email** or **Create an account → Sign up with email** and confirm in the original browser profile. Record any skipped OAuth provider as untested.

## Two-account acceptance checklist

Wait for **Account synced** after profile and journal changes. Wait for **Updating…** to clear after feed actions. Close any dialog and choose **Feed → Discover → Refresh** in the other browser after each change. There is no live subscription. Use a page reload to check persisted journal data.

### Prepare the two journals

1. Keep A and B signed into their respective accounts. In each browser choose Celsius and a weekly goal of 3, then **Save preferences**. Both journals and feeds should be empty with no guest samples.
2. Use **Profile → Edit profile → Save changes**. Give A the display name `Alpha`, username `qa.alpha` and bio `Alpha bio`. Give B `Bravo`, `qa.bravo` and `Bravo bio`. Confirm **Private** on both profiles.
3. For each row below choose **Home → Sauna → Log manually**, enter the values and choose **Save session**. For the unshared row use **Return to main menu**. For the others choose **Share workout**, check **ACCOUNT FEED**, select the audience explicitly and choose **Share to feed**. Attach the test PNG only to `A-open`.

| Browser | Minutes | Synthetic °C | Private notes | Audience | Caption |
| --- | ---: | ---: | --- | --- | --- |
| B | 5 | 11 | `B-note-1` | Public | `B-open` |
| A | 6 | 12 | `A-note-1` | Unshared | None |
| A | 7 | 13 | `A-note-2` | Public | `A-open` |
| A | 8 | 14 | `A-note-3` | Followers | `A-circle` |

### Check visibility and interactions

Open the browser Network panel after sign-in. Clear prior traffic, choose **Discover → Refresh** and inspect **Response** for the `posts` and `profiles` reads in place. Following narrows the request to followed authors. Discover requests posts without an author filter. The app also filters locally, so **fail the step if the response includes a row the viewer should not see**, even if the card is hidden. Close the panel before switching logins.

| Step | Expected result |
| --- | --- |
| 1. Refresh B, then open **Share** on `A-open`. | Discover returns `B-open` and `A-open` only. A appears as **Anonymous** with the public caption and photo. The profile response omits A. The share preview omits A's identity, photo and any link. No feed post, post response or share text contains private notes, `temps` or `splits`. |
| 2. B chooses **Follow** on `A-open` and opens **Following**. | Both `A-open` and `A-circle` appear anonymously. No unshared session appears. B's own history still has only one entry. |
| 3. A chooses **Profile → Settings → Profile visibility → Followers → Save visibility → Done**. B refreshes and opens A's identity. | **Followers-only profile** shows Alpha, the handle and bio. **Public workouts** lists only `A-open`. Both posts remain visible in the feed. Share text still omits Alpha. |
| 4. B chooses **Unfollow** and checks Following and Discover. A then sets profile visibility to **Public**. B refreshes again. | After unfollow, `A-circle` disappears from Discover and its response, Following is empty and A becomes anonymous again. With a public profile A is identifiable, but `A-circle` stays hidden until B follows again. |
| 5. B follows A again. Both like `A-open`. B unlikes it, submits spaces in **Comments**, then posts `First`. A refreshes and posts `Second`. Reload both pages and reopen Feed. | Only A has a selected like. Both see one like and two comments in order. Only A can delete this post. |
| 6. B chooses **Post options → Report post** on `A-open`, reloads and repeats. A opens **Delete post** and chooses **Close**. Check [totals](#verify-report-and-deletion-totals), then A confirms **Delete post** and checks totals again. | Both reports show **Post reported.** The app handles the duplicate. Cancel leaves one report and the post intact. Confirmation removes `A-open`, its interactions and its report. A still has three journal entries after reload. |
| 7. B chooses **Post options → Block author** on `A-circle`. Refresh both browsers. | B sees only `B-open`. A sees only `A-circle`. Check both Discover responses. Check totals again. Block last because the account UI has no unblock action. |
| 8. Both choose **Profile → Settings → Sign out**, reload and swap logins between browsers. Open **Home → History**. | Each sign-in shows only its own notes and readings. A has three entries and B has one. Blocking persists after sign-in. |

### Verify report and deletion totals

For this **isolated synthetic run only**, run the following separate, read-only query as the test project administrator in SQL Editor. It counts application rows and returns no row contents. These totals check persistence and cascades. They cannot establish what a signed-in viewer can read.

```sql
select (select count(*) from public.workouts) as workouts,
       (select count(*) from public.posts) as posts,
       (select count(*) from public.likes) as likes,
       (select count(*) from public.comments) as comments,
       (select count(*) from public.reports) as reports,
       (select count(*) from public.follows) as follows,
       (select count(*) from public.blocks) as blocks;
```

| Checkpoint | Workouts | Posts | Likes | Comments | Reports | Follows | Blocks |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Step 6 after cancel | 4 | 3 | 1 | 2 | 1 | 1 | 0 |
| Step 6 after deletion | 4 | 2 | 0 | 0 | 0 | 1 | 0 |
| Step 7 after block | 4 | 2 | 0 | 0 | 0 | 0 | 1 |

## Limits to keep in mind

- Public means visible to signed-in users. Following takes effect immediately. A hidden profile can still have identifiable captions, photos and a user ID on visible posts. Visible profile rows also include unit, favorite mode and goal.
- The app requests only the owner's journal and projects specific fields on posts. The UI alone cannot prove that arbitrary cross-user database requests are denied. The local policy tests exercise those denials. Manual entries have no timed splits.
- Reports have no in-app moderation inbox. Blocking and removing a follow use separate writes. If the block succeeds but the follow count stays at one, record the partial failure.
- A server write can succeed before the response is lost. Check the other browser and refresh before retrying a comment or deletion. Keep unsynced tabs open and use **Retry**.

Record the build revision, browser versions, sign-in method, preflight result and failed check labels, step outcomes, totals and any sanitized error code. Mark skipped steps **untested**. Omit URLs, email addresses, credentials, identifiers, session data, screenshots and network exports. After syncing, sign out both browsers, clear both test profiles' site data and have the owner retire the disposable accounts under the test project's cleanup procedure.
