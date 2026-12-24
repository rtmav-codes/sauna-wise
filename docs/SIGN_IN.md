# SaunaWise sign-in

[Web](../web/auth.js) and [iPhone](../Apple/Welcome.swift) use **browser OAuth** through [Supabase PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow). Both share one Google **Web application** client and one Apple **Services ID** per environment. Both clients sync the signed-in account’s journal, profile and Feed with Supabase. Watch workouts sync through the paired iPhone.

**First run** — [Prepare Supabase](#prepare-supabase) and configure [Google](#google) first. You can test Google while [Apple eligibility](#apple) is pending. For simulated tests only, skip to [Test without accounts](#test-without-accounts).

**Only the Supabase project URL and publishable key go into the apps.** Provider owners enter the Google secret and Apple JWT directly in Supabase. Keep all OAuth secrets, signing keys, database passwords, `sb_secret_` and `service_role` keys out of chat, files in the repo, commands, logs, Vercel, Vite and Xcode.

## Configure a hosted test project

Use an isolated Supabase project and synthetic data for the [two-account test](SOCIAL_TEST.md). Local Vite still uses hosted Supabase. Reuse existing registrations for each environment. Keep production checks separate.

### Prepare Supabase

The target is [SaunaWise project `mqkpbgpjmdvhooxtstqz`](https://supabase.com/dashboard/project/mqkpbgpjmdvhooxtstqz). Confirm **Connect → Project URL** exactly matches `https://mqkpbgpjmdvhooxtstqz.supabase.co` before running any SQL. The checks cannot identify the dashboard project. Database setup requires no client keys or Vercel changes.

For a readiness check, run only **step 1**. For an existing installation, including the configured SaunaWise project, go directly to **step 3**. Both checks read only PostgreSQL catalogs. Use separate queries in **SQL Editor** with the project administrator role. Keep `supabase/tests` local.

1. **Before installation**, run [social_install.sql](../supabase/checks/social_install.sql). Require one row with `result = READY` and `failed_checks = none`. On `STOP`, an error or missing output, leave the database unchanged. Review the failed prerequisites below. For `existing_app_objects`, check the existing installation with step 3. Never drop existing objects to clear a failure.
2. **Only for a separately authorized first installation** on a fresh project that passed step 1, the owner runs [20261221000000_social.sql](../supabase/migrations/20261221000000_social.sql) followed by [20261224000000_thermal_sync_and_rls.sql](../supabase/migrations/20261224000000_thermal_sync_and_rls.sql), each once in full. Together they install the feed, journal, thermal fields, session and post uniqueness indexes, grants and row level security policies.
3. In a new query run only [social_preflight.sql](../supabase/checks/social_preflight.sql). Require one row with `result = PASS` and `failed_checks = none`. Otherwise [stop and review the failure](SOCIAL_TEST.md#read-only-hosted-preflight).
4. Verify [Data API settings](SOCIAL_TEST.md#data-api-settings) separately. Enable the API, expose `public`, keep `auth` and `sauna_private` unexposed and set **Max rows** to at least 500.
5. In **Authentication → Sign In / Providers**, enable [Allow new users to sign up](https://supabase.com/docs/guides/auth/general-configuration) for first-time test accounts. Leave **Allow anonymous sign-ins** off and save.

| Before-install check | What to inspect on failure |
| --- | --- |
| `api_roles` | Both API roles exist without superuser rights, RLS bypass or inherited owner privileges. `anon` must not inherit `authenticated` access. |
| `authenticated.access` | The authenticated role can use `public` and `auth` and execute `auth.uid()`. |
| `auth.users`, `auth.uid` | The installer can reference the UUID primary key `auth.users.id` and call the UUID function `auth.uid()`. |
| `create_access` | The installer can create schemas and public objects and use both `auth` and `public`. |
| `existing_app_objects` | Check for the private schema `sauna_private`, conflicting table or type names, or named indexes listed in the readiness query. |

Local tests establish compatibility with a synthetic database. The hosted catalog result and the project's Data API settings require separate verification.

### Match the two redirects

**Provider → Supabase.** In **Authentication → Sign In / Providers**, open Google and Apple and copy each **Callback URL (for OAuth)**. Use that exact HTTPS endpoint even for local and iPhone tests. For a [custom Supabase domain](https://supabase.com/docs/guides/platform/custom-domains), register its callback alongside the default before switching.

| Provider console field | SaunaWise test project |
| --- | --- |
| Google **Authorized redirect URIs** | `https://mqkpbgpjmdvhooxtstqz.supabase.co/auth/v1/callback` |
| Apple **Domains and Subdomains** | `mqkpbgpjmdvhooxtstqz.supabase.co` (callback hostname only) |
| Apple **Return URLs** | `https://mqkpbgpjmdvhooxtstqz.supabase.co/auth/v1/callback` |

**Supabase → SaunaWise.** In **Authentication → URL Configuration**, set **Site URL** to `https://sauna-wise.vercel.app/` for production or `http://127.0.0.1:4317/` for a local-only project. Under **Redirect URLs → Add URL**, enter each applicable return separately and choose **Save URLs**. Use [exact paths](https://supabase.com/docs/guides/auth/redirect-urls) without wildcards.

| Client | Supabase **Redirect URLs** | Google **Authorized JavaScript origins** |
| --- | --- | --- |
| Production web | `https://sauna-wise.vercel.app/` | `https://sauna-wise.vercel.app` |
| Local Vite | `http://127.0.0.1:4317/` | `http://127.0.0.1:4317` |
| iPhone | `codes.rtmav.saunawise://login` | None |

Web returns include the final `/`. Google origins and the iPhone return omit it. Register the iPhone URL only with Supabase. Keep the same browser profile, host and port through sign-in. Switching to `localhost` loses access to the verifier.

### Google

1. Select the [Google Cloud project for this environment](https://developers.google.com/identity/protocols/oauth2/policies). Keep testing and production separate. In **Google Auth Platform → Branding → Get started**, set **App name** to SaunaWise, choose **User support email**, select **External** for outside testers and fill **Contact Information**. Review the policy and finish [consent setup](https://developers.google.com/workspace/guides/configure-oauth-consent).
2. For **External → Testing**, use **Audience → Test users → Add users** and save the test accounts. [Basic sign-in scopes are exempt](https://support.google.com/cloud/answer/15549945?hl=en) from the test-user restriction, so this list cannot restrict access.
3. Under **Data Access → Add or remove scopes**, add `openid` manually and verify `https://www.googleapis.com/auth/userinfo.email` and `https://www.googleapis.com/auth/userinfo.profile`. Save these [three scopes](https://supabase.com/docs/guides/auth/social-sign-in/auth-google).
4. In **Clients → Create client**, choose **Web application** and name it. Enter the matching [JavaScript origin and Supabase redirect URI](#match-the-two-redirects) in their respective fields. Choose **Create**. [Google shows the client secret once](https://support.google.com/cloud/answer/15549257?hl=en).
5. In **Supabase → Authentication → Sign In / Providers → Google**, turn on **Enable Sign in with Google**. Enter the web **Client ID** in **Client IDs** and its matching **Client secret** in **Client Secret (for OAuth)**. Leave **Skip nonce checks** and **Allow users without an email** off. Save.

### Apple

1. **Check eligibility first.** [Apple requires an existing App Store app using Sign in with Apple](https://developer.apple.com/documentation/signinwithapple/configuring-your-environment-for-sign-in-with-apple) for web authentication. Have the Apple Developer Program team's Account Holder or Admin confirm the related [primary App ID](https://developer.apple.com/help/account/capabilities/about-sign-in-with-apple/) has the capability enabled. If unavailable, leave Apple disabled and mark Apple tests blocked.
2. In **Apple Developer → Certificates, Identifiers & Profiles → Identifiers → +**, select **Services ID → Continue**. Enter a description and a unique reverse-domain **Identifier** distinct from the app bundle ID. Register it.
3. Reopen the [Services ID](https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web/), select **Sign in with Apple → Configure** and choose the primary App ID. Under **Website URLs**, enter the [Supabase hostname and HTTPS return URL](#match-the-two-redirects). Choose **Done → Continue → Save**.
4. In **Keys → +**, name the key, select **Sign in with Apple → Configure**, associate the [same primary App ID](https://developer.apple.com/help/account/capabilities/create-a-sign-in-with-apple-private-key/) and register. Secure the [one-time `.p8` download](https://developer.apple.com/help/account/keys/revoke-edit-and-download-keys) outside the repository.
5. The key owner generates the [client-secret JWT](https://developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret) locally with the `.p8`, [Key ID](https://developer.apple.com/help/account/keys/get-a-key-identifier) from key details, [Team ID](https://developer.apple.com/help/glossary/team-id/) from **Membership details** and the exact Services ID. The [Supabase web OAuth guide](https://supabase.com/docs/guides/auth/social-sign-in/auth-apple) includes an in-browser generator for Chrome or Firefox. Never send the `.p8` to Supabase.
6. In **Supabase → Authentication → Sign In / Providers → Apple**, turn on **Enable Sign in with Apple**. Put the **Services ID first** in **Client IDs**. This flow needs only that ID. Enter the generated JWT in **Secret Key (for OAuth)**. Leave **Allow users without an email** off and save. Assign an owner to renew the JWT and retest before expiry (maximum six months).

**Scopes** — [Supabase Auth](https://github.com/supabase/auth/blob/master/internal/api/provider/apple.go) requests `email` and `name` and handles Apple's required [`form_post` response](https://developer.apple.com/documentation/signinwithapple/incorporating-sign-in-with-apple-into-other-platforms). No manual scope entry is needed. Apple shares a name only on initial consent. For mail to Hide My Email users, [register outbound email sources](https://developer.apple.com/help/account/capabilities/configure-private-email-relay-service/).

### Optional web email

Enable [email and password](https://supabase.com/docs/guides/auth/passwords) in **Sign In / Providers → Email**. With **Confirm email** on, keep the [default confirmation link](https://supabase.com/docs/guides/auth/auth-email-templates) and open it in the initiating browser profile. [Built-in mail delivery](https://supabase.com/docs/guides/auth/auth-smtp) is restricted to team addresses. Use custom SMTP for outside testers.

## Supply the two public values

| Client | Supabase Project URL | Supabase publishable key |
| --- | --- | --- |
| Web | `VITE_SUPABASE_URL` | `VITE_SUPABASE_PUBLISHABLE_KEY` |
| iPhone | `SUPABASE_URL` | `SUPABASE_PUBLISHABLE_KEY` |

Use the bare HTTPS origin from [Prepare Supabase](#prepare-supabase) and the same project's [publishable key](https://supabase.com/docs/guides/getting-started/api-keys) from **Connect** or **Settings → API Keys**. It begins with `sb_publishable_`. Omit the callback path, query and fragment. Legacy `anon` JWTs fail validation. Keep provider IDs in the consoles.

- **Local web** — From the repo root with Node 22.12+ and pnpm, run `pnpm install --frozen-lockfile` once. Supply both web variables in the process environment or ignored `web/.env.local`. Start or restart `pnpm dev`. Open `http://127.0.0.1:4317/` with browser storage enabled.
- **Production web** — In [Vercel project settings → Environment Variables](https://vercel.com/docs/environment-variables/managing-environment-variables), the build owner sets both web variables for **Production**. Changes take effect on a new production build. [Vite embeds them in the browser bundle](https://vite.dev/guide/env-and-mode). Check access to `https://sauna-wise.vercel.app/` separately from SaunaWise sign-in.
- **iPhone** — Set the two iPhone variables in the build environment or put the corresponding `VITE_` values in the ignored `web/.env.local`. The [iOS build phase](../scripts/embed-provider-config.sh) looks up each missing value in that file and bundles the validated pair in the app’s `Info.plist`. Rebuild and reinstall after changes. Standalone launches from the Home Screen use the bundled settings. Xcode Run environment variables override them for that launch only.

The [web authentication session](https://developer.apple.com/documentation/authenticationservices/webauthenticationsession) and the [registered URL scheme](../SaunaWise-Info.plist) feed the same pending iPhone sign-in. Only one callback can use the in-memory verifier. The app accepts a single code in the query or fragment, including a trailing slash or extra provider parameters. It rejects unexpected destinations, duplicate codes, errors and implicit tokens. If the app quits during consent, start a new attempt.

After sign-in, [Keychain storage](../Apple/AuthSession.swift) is local to the device, app bundle ID and Supabase project. The app restores the journal before checking the network and renews the session while active. With a temporary connection failure the journal stays available and the app retries. An explicit rejection of the refresh token requires another sign-in.

## Test without accounts

With both web settings unset, Google and Apple are disabled and the web journal is unavailable. The [Vite configuration](../web/vite.config.js) rejects partial settings, invalid publishable keys and private provider variable names before building. On iPhone, the currently signed-in user receives completed Watch sessions. Before sign-in the phone saves them locally for the next account to claim. On restore or sign-in it also migrates unclaimed entries from the old guest journal, excluding timers marked with the iPhone’s own host ID. Older manual entries have no device marker and can migrate too. Retrying delivery never copies a claimed entry into a different account on that phone.

Run these checks from the repo root. All use local or simulated inputs. None proves live provider consent.

| Command | What it verifies |
| --- | --- |
| `pnpm test:db` and `pnpm test:preflight` | [Disposable local PostgreSQL](SOCIAL_TEST.md#local-checks-without-accounts) verifies both migrations, policies, fresh install check and post-install checks without contacting the hosted project. |
| `pnpm check:providers` | [Offline format check](../scripts/check-provider-config.mjs). Absent pairs pass unless required. Incomplete, blank or malformed pairs fail. |
| `node --test tests/provider-config.test.js` | [Synthetic settings and redaction tests](../tests/provider-config.test.js) with Node 22.12+. |
| `pnpm test:auth` | Web SDK against intercepted responses in Chrome with dependencies installed. |
| `pnpm test:swift sync` | iPhone PostgREST requests, journal merging, queued retries and social changes with an isolated transport. |
| `pnpm test:swift auth` | iPhone callbacks, PKCE exchange, session restoration, refresh and sign-out with simulated responses. |
| `pnpm test:iphone` | Onboarding, Keychain persistence and sign-out across launches on a disposable simulator. |

Append `--web`, `--iphone` or `--both` to `pnpm check:providers` to require those settings in the current shell. Pass no values as arguments. It never loads environment files, Xcode schemes or Vercel settings. A joint check requires matching origins. Verify any differing keys belong to the same project. Exit codes are `0` for success, `1` for configuration errors and `2` for invalid arguments.

## Check a configured build

**Check the web build first.** With Chrome installed, run `pnpm check:oauth --local` while Vite runs or `pnpm check:oauth` for production. Add `--google` or `--apple` to isolate one provider. This [browser check](../scripts/check-oauth.mjs) reads public Supabase settings and verifies the outgoing provider, PKCE challenge and return URL. It stops before consent. The callback, allowlist and database still need a live test.

**Test each provider.** Try **Continue with Google** and **Continue with Apple** separately on local web, iPhone and the authorized production build. Use a Google test account and an [Apple Account with two-factor authentication](https://support.apple.com/en-us/102609). Use different verified emails for separate journals because [Supabase can link identities](https://supabase.com/docs/guides/auth/auth-identity-linking).

1. Start signed out. If needed, use **Profile → Settings → Sign out** on web. Cancel once and verify you can retry. If the iPhone says a specific provider is disabled, check that provider’s toggle in Supabase.
2. Retry and finish consent in the same browser or iPhone sheet. Check the expected provider under **Supabase → Authentication → Users**. Start over for an expired or reused code.
3. **Web** — Expect the original root with the code removed. Save test preferences, wait for **Account synced** and reload to verify persistence. If sign-in succeeds but the journal fails to load, check the preflight, Data API and connectivity, then choose **Retry loading journal**.
4. **iPhone** — Finish onboarding once. Quit the app and relaunch from the Home Screen. Check that the same journal opens without sign-in or the survey. Repeat offline, then reconnect and check [hosted summaries](SUMMARIES.md) after the original token expires.
5. Sign in to the same account on both devices. Use synthetic data and check [cross-device sync](SOCIAL_TEST.md#check-iphone-and-web-sync). Saved sessions post publicly by default unless the profile is followers-only or you select Followers on web.
6. Sign out and repeat for the other provider. Verify separate journals. Web uses [local sign-out](https://supabase.com/docs/guides/auth/signout). On iPhone use **Profile → Sign out** and relaunch to verify the login was removed. Both clients keep saved journals and leave you signed in to the provider.

## Handoff without secrets

Report the build, preflight and Data API results, Apple renewal owner and due date, and any blocked step. Mark each provider and client separately. Keep live results pending until the full return succeeds. Omit account details, keys, screenshots, redirect traces, codes and tokens.
