# SaunaWise sign-in

**Continue as guest** works with all four settings unset. Open `http://127.0.0.1:4317/` after `pnpm dev` or use the iPhone app. Guest journals stay local. The Watch sends completed guest sessions to the paired iPhone guest journal. Signing in never imports guest sessions.

[Web](../web/auth.js) and [iPhone](../Apple/Welcome.swift) both use browser OAuth with [Supabase PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow). One Google **Web application** client and one Apple **Services ID** cover both. Only signed-in web journals sync. The iPhone selects a local journal by Supabase user ID. When [hosted summaries](SUMMARIES.md) are configured, it holds the access token in memory until sign-out or app exit. It discards refresh tokens. Sign in again after expiry or relaunch.

## Test without accounts

From the repository root with Node 22.12+, run the [offline checker](../scripts/check-provider-config.mjs) and its [synthetic tests](../tests/provider-config.test.js). Neither needs dependencies, files containing settings, a server or a device.

```sh
node scripts/check-provider-config.mjs
node --test tests/provider-config.test.js
```

The checker uses only the process environment. It never loads environment files, reads Xcode schemes, prints values or contacts Supabase. With no flags, a completely absent pair passes as guest mode. An incomplete, blank or malformed pair fails. Append `--web`, `--iphone` or `--both` to require the selected settings in this shell. Supply no values as arguments. Exit codes are `0` for success, `1` for configuration errors and `2` for invalid arguments.

- Two configured clients must use the same normalized origin for a joint check. Check intentional aliases separately. Different publishable keys trigger a reminder to verify project ownership.
- Web checks also flag some obvious private provider variable names under `VITE_`. Review all build inputs separately. Passing checks establish format only. They cannot verify matching keys, provider settings, redirects, database access or a deployed build.
- With project dependencies and Chrome, `node tests/auth.js` exercises the web SDK against intercepted responses. On a Mac with Xcode, `pnpm test:swift auth` exercises iPhone requests and callback parsing with a stubbed session. Neither exercises provider consent.

## Configure a hosted test project

These are manual steps for authorized owners. Use an isolated test project and synthetic journals. Replace angle-bracket placeholders. Google can proceed independently while the team checks [Apple eligibility](#apple).

### Prepare Supabase

1. Choose or create the test project. In **Connect**, identify the **Project URL**, normally `https://<project-ref>.supabase.co`. In **Settings → API Keys**, choose a [publishable key](https://supabase.com/docs/guides/getting-started/api-keys) from that project. Only these two public inputs go to each app.
2. For web accounts, apply [the social migration](../supabase/migrations/20261221000000_social.sql) once in **SQL Editor** on a fresh project. Verify grants and row level security on all eight tables, enable the Data API for `public` and check the [hosted database prerequisites](SOCIAL_TEST.md). Keep `supabase/tests` local. A successful login alone cannot load a journal.
3. In **Authentication → Sign In / Providers**, set [Allow new users to sign up](https://supabase.com/docs/guides/auth/general-configuration) according to the test plan. First-time accounts need signups enabled. Keep anonymous sign-ins off. Guest mode runs locally.
4. In **Authentication → URL Configuration**, set **Site URL** to the canonical HTTPS web root or `http://127.0.0.1:4317/` for local-only testing. Add the exact returns for the clients in use to **Redirect URLs** and save. Avoid wildcards. A missing entry can cause a [fallback redirect](https://supabase.com/docs/guides/auth/redirect-urls).
5. Open each provider panel under **Sign In / Providers** and copy **Callback URL (for OAuth)**. Use that exact HTTPS URL even when Vite runs locally. For a [custom Supabase domain](https://supabase.com/docs/guides/platform/custom-domains), register its callback alongside the project callback before switching.

### Match the two redirects

Google or Apple returns to Supabase first. Supabase then sends a single-use code to the app that started sign-in.

| Console field | Exact entry |
| --- | --- |
| Supabase Redirect URLs · local web and email | `http://127.0.0.1:4317/` |
| Supabase Redirect URLs · each hosted web origin | `https://<web-host>/` |
| Supabase Redirect URLs · iPhone | `codes.rtmav.saunawise://login` with no trailing slash |
| Google Authorized JavaScript origins | `http://127.0.0.1:4317` for local web and `https://<web-host>` for each hosted origin, without trailing slashes |
| Google Authorized redirect URIs | Supabase callback, normally `https://<project-ref>.supabase.co/auth/v1/callback` |
| Apple Domains and Subdomains | Callback hostname only, normally `<project-ref>.supabase.co` |
| Apple Return URLs | Same full HTTPS Supabase callback as Google |

Keep Vite on the listed host and port. Switching between `localhost` and `127.0.0.1` changes browser storage. Register the iPhone return only with Supabase.

### Google

1. Choose the Google Cloud project. In **Google Auth Platform → Branding → Get started**, enter app name, support email, audience and developer contact, then finish [consent setup](https://developers.google.com/workspace/guides/configure-oauth-consent). For **External → Testing**, add testers in **Audience → Test users**. [Google exempts basic sign-in scopes](https://support.google.com/cloud/answer/15549945?hl=en) from the test-user restriction. Do not rely on that list to limit access.
2. Under **Data Access → Add or remove scopes**, include `openid`, `https://www.googleapis.com/auth/userinfo.email` and `https://www.googleapis.com/auth/userinfo.profile`. Save.
3. In **Clients → Create client**, select **Web application**, name the client, fill both Google fields from the table and create it. [Google shows the client secret once](https://support.google.com/cloud/answer/15549257?hl=en). Have the authorized owner enter it directly in Supabase.
4. In [Supabase → Google](https://supabase.com/docs/guides/auth/social-sign-in/auth-google), turn on **Enable Sign in with Google**. Put the web client ID in **Client IDs** and its matching secret in **Client Secret (for OAuth)**. Leave **Skip nonce checks** off and save.

### Apple

1. Confirm eligibility first. [Apple requires an existing App Store app using Sign in with Apple](https://developer.apple.com/documentation/signinwithapple/configuring-your-environment-for-sign-in-with-apple) for web authentication. Have the team's Account Holder or Admin verify the associated [primary App ID](https://developer.apple.com/help/account/capabilities/about-sign-in-with-apple/) has Sign in with Apple enabled. If unavailable, leave Apple disabled and record the blocker.
2. In **Apple Developer → Certificates, Identifiers & Profiles → Identifiers → +**, register a distinct **Services ID**. Reopen it, select **Sign in with Apple → Configure**, then choose the primary App ID. Under **Website URLs**, fill both Apple fields from the table. Choose **Done → Continue → Save**. See [Apple web configuration](https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web/).
3. In **Keys → +**, name the [Sign in with Apple key](https://developer.apple.com/help/account/capabilities/create-a-sign-in-with-apple-private-key/), select that service, associate the same primary App ID and confirm. Secure the [one-time download](https://developer.apple.com/help/account/keys/revoke-edit-and-download-keys) of the `.p8` outside the repository. Find the [Key ID](https://developer.apple.com/help/account/keys/get-a-key-identifier) in the key details and the [Team ID](https://developer.apple.com/help/glossary/team-id/) in **Membership details**.
4. The key owner generates the client-secret JWT locally using the [Supabase Apple web OAuth instructions](https://supabase.com/docs/guides/auth/social-sign-in/auth-apple). Use the Team ID, Key ID, Services ID and signing key. Keep the `.p8` with the owner. Never put it in the Dashboard.
5. In **Supabase → Apple**, turn on **Enable Sign in with Apple**. Put the **Services ID first** in **Client IDs**. This flow needs only that ID. Paste the generated JWT in **Secret Key (for OAuth)** and save. Assign an owner to replace the JWT and retest before expiry, at most six months from issuance.
6. If sending email to Hide My Email users, [register and authenticate outbound email sources](https://developer.apple.com/help/account/capabilities/configure-private-email-relay-service/) under **Services → Sign in with Apple for Email Communication**.

### Optional web email

Enable [email and password](https://supabase.com/docs/guides/auth/passwords) in **Sign In / Providers → Email**. With **Confirm email** on, keep the [default confirmation link](https://supabase.com/docs/guides/auth/auth-email-templates) and open it in the initiating browser profile. [Built-in mail delivery](https://supabase.com/docs/guides/auth/auth-smtp) is restricted to team addresses. Use custom SMTP for outside testers.

## Supply the two public values

| Client | Project origin | Publishable key |
| --- | --- | --- |
| Web | `VITE_SUPABASE_URL` | `VITE_SUPABASE_PUBLISHABLE_KEY` |
| iPhone | `SUPABASE_URL` | `SUPABASE_PUBLISHABLE_KEY` |

Use the bare HTTPS project origin with no credentials, path, query or fragment. Both clients accept an optional root slash and trim surrounding whitespace. Only web allows HTTP for a local Supabase endpoint on `localhost`, `127.0.0.1` or `[::1]`. Both require `sb_publishable_` followed by letters, digits, underscores or hyphens. Legacy `anon` JWTs fail this check.

- **Web** — Supply the two web variables to Vite at startup or build time. For local development the ignored `web/.env.local` also works. Restart `pnpm dev` after changes. Rebuild hosted clients after changes. [Vite exposes public variables in the bundle](https://vite.dev/guide/env-and-mode). Use HTTPS or the listed loopback site with browser storage enabled.
- **iPhone** — Duplicate **SaunaWise** or **SaunaWiseTimer** as an unshared local scheme. Enable both iPhone variables under **Edit Scheme → Run → Arguments → Environment Variables**. Launch from Xcode. Standalone launches do not inherit Run variables. The active [web authentication session](https://developer.apple.com/documentation/authenticationservices/webauthenticationsession) handles the callback. No shared scheme, bundle or URL type changes are needed.

## Check a configured build

1. On web use **Profile → Settings → Sign out** to leave guest mode. On iPhone use **Profile → Leave guest mode**. Try each enabled provider one at a time. Cancel once, then retry. The clients check [provider settings](https://github.com/supabase/auth/blob/master/internal/api/settings.go) on tap. If disabled, check the project and provider toggle.
2. On web expect a return to the original root, removal of the code from the address bar and a verified account. Save synthetic preferences, wait for **Account synced** and reload. If account loading fails after sign-in, check migration, Data API, policies and connectivity.
3. On iPhone keep the authentication sheet open through the return. The app expects exactly one query code on the registered URL. Extra parameters, paths or fragments fail. For an expired or reused code, restart sign-in.
4. Sign out, switch test accounts and confirm separate journals. Web uses [local sign-out](https://supabase.com/docs/guides/auth/signout). On iPhone **Profile → Sign out** leaves the local journal. Neither clears saved journals or signs you out of the provider.

## Handoff without secrets

The provider owner enters the Google client secret and generated Apple JWT directly in their respective Supabase provider panels. Keep provider IDs in the consoles. Keep all secrets, including `sb_secret_`, `service_role`, database passwords and signing keys, out of app settings, arguments, bundles, repository, logs and chat. The build owner retrieves only the two public settings from the chosen project.

Use this status note for each environment. Omit account details, keys, screenshots, redirect traces, codes and tokens. Keep live checks pending until the owner observes the full return.

| Report | Status to share |
| --- | --- |
| Target | Test environment label, build and client |
| Supabase | Signup policy, redirects, web migration and Data API checks |
| Google and Apple | Each provider's setup status, Apple renewal owner and due date |
| Verification | Offline result and separate live results per provider and client |
| Remaining work | Failed step, sanitized symptom and next owner |
