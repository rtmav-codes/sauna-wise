# SaunaWise sign-in

**Continue as guest** works without a Supabase project. Leave the variables below unset and use `pnpm dev` at `http://127.0.0.1:4317/` or run the iPhone app. Guest journals stay local. The Watch uses guest mode and sends completed sessions to the paired iPhone guest journal.

Both clients use browser-based Google and Apple OAuth through Supabase with [PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow). Only signed-in **web** accounts sync. The iPhone selects a separate local journal by Supabase user ID, discards tokens and requires sign-in after relaunch. Signing in never imports guest sessions.

## Test without accounts

Run these checks from the repository root with dependencies installed. Neither check needs provider credentials, a device or a running server.

- `node tests/auth.js` runs the real web auth module and Supabase SDK in Chrome. Vite builds in memory with environment files disabled. The test intercepts browser requests and supplies synthetic responses.
- On a Mac with Xcode, `pnpm test:swift auth` exercises the iPhone request and callback code with a stubbed URL session. It skips the system browser UI.

## Configure a hosted test project

Use these steps only for live testing. Replace every angle-bracket placeholder. Use a dedicated test project and synthetic journals.

1. In Supabase, open **Connect** and copy the project URL, normally `https://<project-ref>.supabase.co`. Copy a **Publishable key** from **Settings → API Keys**. Both clients expect the current `sb_publishable_` format. Keep secret keys, legacy `service_role` keys, OAuth client secrets and Apple private keys out of the app, Vite variables, schemes and repository. [Supabase API key guide](https://supabase.com/docs/guides/getting-started/api-keys)
2. For web sync, apply [the social migration](../supabase/migrations/20261221000000_social.sql) once to a new project using the SQL Editor. A successful login alone does not create the journal tables or their access policies.
3. Under **Authentication → URL Configuration**, set **Site URL** to `http://127.0.0.1:4317/` for a local-only web test, or the canonical HTTPS web root for a hosted app. Under **Redirect URLs**, add and save each exact app return URL you use. Avoid wildcards. An unlisted return can land on the Site URL. [Supabase redirect rules](https://supabase.com/docs/guides/auth/redirect-urls)

| Where to register | Value |
| --- | --- |
| Supabase Redirect URLs for local web and email | `http://127.0.0.1:4317/` |
| Supabase Redirect URLs for each hosted web origin | `https://<web-host>/` |
| Supabase Redirect URLs for iPhone | `codes.rtmav.saunawise://login` |
| Google Authorized redirect URIs and Apple Return URLs | `https://<project-ref>.supabase.co/auth/v1/callback` |

4. Open **Authentication → Sign In / Providers**. Allow new users to sign up if testers will create accounts. Copy the **Callback URL** shown in the provider panel and use that exact HTTPS address in both provider consoles, including any custom auth domain. Google and Apple return to Supabase first. Supabase then returns to the app. [Supabase Auth settings](https://supabase.com/docs/guides/auth/general-configuration)

### Google

1. In **Google Cloud → Google Auth Platform**, set up **Branding** and **Audience**. Add test users for an external app in testing. In **Data Access**, include `openid`, `https://www.googleapis.com/auth/userinfo.email` and `https://www.googleapis.com/auth/userinfo.profile`.
2. Under **Clients → Create client**, select **Web application** for this browser flow on both platforms. Add `http://127.0.0.1:4317` and any hosted web origins under **Authorized JavaScript origins**, without paths or trailing slashes. Add the Supabase HTTPS callback under **Authorized redirect URIs**. Create the client. [Google origin rules](https://developers.google.com/identity/protocols/oauth2/javascript-implicit-flow#origin-validation)
3. In **Supabase → Authentication → Sign In / Providers → Google**, enable Google, enter the web **Client ID** and **Client Secret**, and save. Keep nonce checks enabled. [Supabase Google setup](https://supabase.com/docs/guides/auth/social-sign-in/auth-google)

### Apple

This step needs access to Apple's [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list) for a developer team that can enable Sign in with Apple. You can test the timer with a [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) while arranging that access.

1. In **Apple Developer → Certificates, Identifiers & Profiles → Identifiers**, enable Sign in with Apple on an eligible primary App ID. Record the Apple Developer Team ID. Create a separate **Services ID** for the web flow. Select it, enable **Sign in with Apple → Configure** and choose the primary App ID. [Apple web configuration](https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web/)
2. Under **Website URLs**, enter the Supabase callback hostname alone under **Domains and Subdomains** (normally `<project-ref>.supabase.co`). Add the full HTTPS callback under **Return URLs**. Choose **Done → Continue → Save**. For mail to Hide My Email users, register your sending sources under **Services → Sign in with Apple for Email Communication**.
3. Under **Keys**, create a [Sign in with Apple private key](https://developer.apple.com/help/account/capabilities/create-a-sign-in-with-apple-private-key/) associated with that primary App ID. Record its Key ID and store the downloaded `.p8` securely outside the repository. Use the Team ID, Key ID, Services ID and private key to generate the Apple OAuth client secret following [Supabase's Apple OAuth instructions](https://supabase.com/docs/guides/auth/social-sign-in/auth-apple#configuration-web-oauth).
4. Under **Supabase → Authentication → Sign In / Providers → Apple**, enable Apple. Put the **Services ID first** in **Client IDs**. Paste the generated client secret in **Secret Key (for OAuth)** and save. Renew the secret before it expires, at least every six months. The private key stays with the developer.

### Optional web email

Under **Sign In / Providers → Email**, enable email sign-in. With **Confirm email** on, keep the default confirmation link template and open the link in the same browser profile at the original web origin. The built-in mailer restricts delivery to project team addresses. Configure custom SMTP for outside testers. See [password authentication](https://supabase.com/docs/guides/auth/passwords) and [SMTP limits](https://supabase.com/docs/guides/auth/auth-smtp).

## Supply the two public values

| Client | Project URL variable | Publishable key variable |
| --- | --- | --- |
| Web | `VITE_SUPABASE_URL` | `VITE_SUPABASE_PUBLISHABLE_KEY` |
| iPhone | `SUPABASE_URL` | `SUPABASE_PUBLISHABLE_KEY` |

- **Web** — Put each `NAME=value` on its own line in the ignored `web/.env.local` and restart `pnpm dev`. For a hosted build, set the two web variables at build time and rebuild. [Vite embeds public variables in the client](https://vite.dev/guide/env-and-mode). Use HTTPS or the local loopback URL above. Keep browser storage enabled.
- **iPhone** — Use an unshared local copy of the SaunaWise or SaunaWiseTimer scheme. In **Edit Scheme → Run → Arguments → Environment Variables**, add and enable both iPhone variables. Use the HTTPS project origin without a path. Launch from Xcode with that scheme. Launching outside Xcode does not inherit Run variables. The active [web authentication session](https://developer.apple.com/documentation/authenticationservices/webauthenticationsession) captures scheme `codes.rtmav.saunawise` and accepts the exact `://login` return with a single code. No Info.plist URL type, external deep-link handler or build-setting change is needed for this session. Keep the browser open through the redirect.

## Check a configured build

1. Leave guest mode from Profile. On web use **Settings → Sign out**. Try each provider, cancel once, then retry. The app checks [public provider settings](https://github.com/supabase/auth/blob/master/openapi.yaml) when you tap a provider. For a disabled option, check the matching Supabase toggle and project URL.
2. Complete one flow at a time. A web callback should return to the same origin, remove the code from the address bar and open the verified user's journal. If a code expires or the browser profile changes, start again. A database load error after login points to the migration, policies or connection.
3. Sign out and try a different test account. Web sign-out uses [local scope](https://supabase.com/docs/guides/auth/signout) for that browser session. On iPhone, **Profile → Sign out** leaves the local journal. Signing out preserves saved journals and leaves the Google or Apple account itself signed in. Use a trusted test device.
