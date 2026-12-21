# Testing the SaunaWise account feed

## Local checks without accounts

Run from the repository root with dependencies installed. No dev server, provider credentials, devices or existing database are needed.

| Command | Prerequisites | What it checks |
| --- | --- | --- |
| `pnpm test:network` | Node 22.12+ and Chrome | Playwright renders [the account feed](../web/network.js) in offline browser contexts. The installed Supabase JS client sends queries to an in-memory mock. Two identities exercise visibility, follows, likes, comments, reports, blocking, pagination, delayed requests and failed saves. |
| `pnpm test:db` | A non-root user with `initdb`, `pg_ctl` and `psql` on PATH, tested on PostgreSQL 17 | Applies the migration and runs [policy assertions](../supabase/tests/policies.sql) as `anon` and `authenticated` with three synthetic users. Local SQL supplies stand-ins for `auth.users` and `auth.uid()`. |
| `pnpm test:stack` | Both sets of prerequisites plus `pg_config` and PostgREST | Runs the database checks, then invokes the [local integration harness](../tests/local-stack.mjs) against the same temporary cluster. |

For the full test put [PostgREST](https://github.com/PostgREST/postgrest/releases) on PATH or run `POSTGREST=/absolute/path/to/postgrest pnpm test:stack`. The verified combination used PostgreSQL 17.9 and PostgREST 16.8. Both servers use private Unix sockets. Use a short checkout path if your OS reports that a socket path is too long.

Two isolated Chrome sessions use the production web build and Supabase JS client. The test simulates provider settings, authorization redirects, token exchange and identity lookup. It checks both PKCE challenges. All database calls go to local PostgREST with short-lived synthetic identities. The test checks publish retry, profile and post visibility, follow and unfollow, likes, comments, reports, rejected deletion followed by reconnect, successful deletion, journal privacy and blocking. No real provider tokens or hosted database are used.

The [database runner](../supabase/tests/run-local.sh) creates a fresh directory under `supabase/tests`, disables TCP, uses a private Unix socket on port 55432 and removes the cluster on exit. **Keep everything under `supabase/tests` local.** The separate guest feed uses sample people and local storage. Passing guest tests does not verify account sharing.

## Hosted setup for a separate manual run

Use a dedicated, empty Supabase test project, two disposable test accounts and synthetic workouts. Local tests leave hosted Auth, email delivery, redirects and project configuration unverified. The [provider setup guide](SIGN_IN.md) covers Google and Apple. Two confirmed email accounts are also sufficient for the feed checklist.

1. In the Dashboard [SQL Editor](https://supabase.com/docs/guides/database/overview), apply [the social migration](../supabase/migrations/20261221000000_social.sql) once. Confirm row level security (RLS) is enabled on all eight tables in `public` — `profiles`, `workouts`, `posts`, `likes`, `comments`, `follows`, `blocks` and `reports`. Leave the migration's grants and policies in place. Administrator queries alone cannot verify the user experience. See [Data API access controls](https://supabase.com/docs/guides/api/securing-your-api).
2. Enable the Data API. In [exposed schemas](https://supabase.com/docs/guides/api/using-custom-schemas), include `public` and keep `sauna_private` and `auth` out. Allow at least 500 rows per response. The feed and [journal sync](../web/cloud.js) interpret a shorter page of related records as the end of the results.
3. Enable [email and password sign-in](https://supabase.com/docs/guides/auth/passwords). Use two confirmed accounts or [allow sign-ups](https://supabase.com/docs/guides/auth/general-configuration) for this test. Leave anonymous sign-ins off because [anonymous Supabase users also receive the authenticated role](https://supabase.com/docs/guides/database/postgres/row-level-security). For email confirmation, the [built-in SMTP service](https://supabase.com/docs/guides/auth/auth-smtp) limits delivery to team addresses and has rate limits. Use configured test SMTP for other inboxes.
4. In Auth URL Configuration, set the Site URL and allow the exact [redirect URL](https://supabase.com/docs/guides/auth/redirect-urls) for the browser build, including the trailing slash. For local Vite this is `http://127.0.0.1:4317/`. For a hosted build use its HTTPS origin followed by `/`. Open each confirmation in the browser profile that initiated [PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow).
5. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` from the project's [Connect dialog](https://supabase.com/docs/guides/getting-started/api-keys) for the test build. For local Vite use the ignored `web/.env.local` and restart `pnpm dev`. [Vite exposes these values to browsers](https://vite.dev/guide/env-and-mode). Keep secret and service-role keys out of the client.

## Two-account acceptance checklist

Use separate browser profiles for A and B. Wait for **Account synced** after journal and profile changes. After social actions wait for the feed to finish updating, then choose **Refresh** in the other profile. The feed has no live subscription.

| Step | Expected result |
| --- | --- |
| 1. Sign in separately, save preferences and set unique usernames. Keep A's profile private. Have B publish a public post. | A and B start with separate journals. Neither sees guest samples in the account feed. |
| 2. As A, save three workouts with distinct private notes and temperatures. Keep one unshared, publish one as Public with a caption and small test photo, and one as Followers. | B sees only the public post from A, labeled Anonymous. B sees its caption and photo. Neither the feed, share text nor the post response contains journal notes, readings or splits. |
| 3. As B, follow A from the public card and open Following. Change A's profile visibility to Followers, then refresh B. | Both shared workouts appear. A's name stays hidden until the profile change. The profile dialog now identifies the followers-only audience and lists only public workouts. Share text omits the restricted profile name. |
| 4. As B, unfollow A. Set A's profile to Public, then follow A again. | Unfollowing removes the restricted workout and hides the followers-only profile. The public workout remains in Discover. The public profile shows the chosen username and bio. |
| 5. Both accounts like A's public post. B unlikes it, tries a blank comment, then posts a short comment. A replies. Reload both profiles. | One like remains, selected only for A. The two comments persist in order. The blank submission created no row. Only A has the delete option. |
| 6. As B, report the public post twice across a reload. As A, cancel deletion, then confirm it. | Reporting leaves one report before deletion. Cancel keeps the post. Confirmation removes it for both accounts and preserves A's workout history. In the test Dashboard verify its likes, comments and report were removed too. |
| 7. As B, block A from the remaining Followers post. Refresh both accounts. | A disappears from B's feed and B's public post disappears from A's. Do this last because the account UI has no unblock action. |
| 8. Sign out, reload and switch identities. | Each sign-in shows only that account's private history. Record the build, browser, failing step and sanitized error, omitting credentials and session data. |

## Limits to keep in mind

- Public means visible to signed-in users. Follows take effect immediately without approval. Profile visibility and post audience are independent. A hidden profile can still have identifiable captions, photos and a user ID on visible posts. Visible profile rows also include unit, favorite mode and goal.
- Reports create database records. There is no moderation inbox in the app. Blocking and removing an existing follow use separate writes, so the block can succeed while the follow remains stored.
- An interrupted request can lose its response after a server commit. Check the other account and refresh before retrying a comment or deletion. Keep unsynced tabs open. A feed refresh reads posts, while a full account reload also reloads the journal.
