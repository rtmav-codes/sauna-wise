# Landing page release checks

The [root entry](../web/entry.js) loads the [landing page](../web/landing/index.html) for new visitors. Check both `/` and `/landing/` as well as the direct sign-in route `/?app=1`.

## Build from tracked files

Run from the repository root in a shell without provider settings. Check the candidate revision and inspect any modified or untracked files before relying on the archive. A missing import can break the build. A missing file referenced by a public URL can survive the build and return a 404 in a browser.

```sh
git rev-parse --short HEAD
git status --short --untracked-files=all -- web
git ls-files -- web
mkdir -p .build
release=$(mktemp -d "$PWD/.build/landing.XXXXXX")
git archive HEAD -- web package.json pnpm-lock.yaml tests scripts | tar -xf - -C "$release"
(
  set -eu
  cd "$release"
  pnpm install --frozen-lockfile
  pnpm build
  pnpm test:auth
  node tests/landing-load.js
  # In a second terminal, run LANDING_ORIGIN=http://127.0.0.1:4317 pnpm test:landing
  pnpm exec vite preview web --host 127.0.0.1 --port 4317 --strictPort
)
```

Use Chrome with a fresh browser profile at `http://127.0.0.1:4317/`. Confirm the redesigned page actually appears. Check its images, fonts, styles and lazy-loaded modules after scrolling and opening each entry point. Compare the required files with `git ls-files`, [.vercelignore](../.vercelignore) and the [configured output directory](../vercel.json). Check the exact filename case. Stop on missing assets, a stale intro or a failed build. End the preview with Control-C.

## Exercise routing and recovery

| Action | Expected result |
| --- | --- |
| Open sign-in from the landing page. Use browser Back, Forward and reload. Repeat with the mobile swipe gesture. | Back restores the landing page once. Forward restores sign-in. Each address reloads its intended view, with one visible page and working controls. Verify a direct request to each path also works under the candidate's static hosting rules. Vite preview can serve the root document for unknown paths. |
| Run [the intercepted auth test](../tests/auth.js). On a configured test build, also go Back from each provider without consenting. | The sign-in controls work again, including after a page is restored from the browser cache. Retry starts only one provider flow. |
| In the clean preview open `/?error=access_denied&error_description=fixture_detail` and `/?code=a&code=b`. Check Back and Forward after each. | Sign-in stays visible with a clear error or setup message. Callback values disappear from the address and never appear in the message. No stale account or journal opens. The auth test separately checks a cached session, invalid returns and expired codes with synthetic provider responses. |
| Run [the blocked-script test](../tests/landing-load.js). Then use browser request blocking to fail only the landing page's own module or page fetch, both on initial load and on Back. Remove the block and retry. | The automated check covers a visible static shell and recovery on reload. For the redesigned page, require a usable fallback or retry action when its request fails, then exactly one working page after recovery. A blank viewport or endless splash fails. |

Record the revision, browser, failed asset paths without query strings, and pass, fail or untested for each row. Keep live callback URLs, storage and network captures out of the report.
