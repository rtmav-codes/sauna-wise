# Mobile branch review

The four changes share parent history through `da621d4`. The comparisons below use the requested main snapshot `002de78` and the pinned tips. They cover each pair independently. A clean text merge can still change routing or layout.

| Change | Against `002de78` | Against other mobile branches |
| --- | --- | --- |
| `mobile-ux-top` · `5d3f759` | Clean | Conflicts with `remove-guest` in `README.md`, `web/app.js`, `tests/mobile.js`. Conflicts with `no-mobile-zoom` in `web/index.html` and `tests/mobile.js`. |
| `remove-guest` · `866898b` | Conflicts in `README.md`, `web/app.js`, `web/auth.js` and six files under `tests/` — `ai-browser.js`, `browser.js`, `feed.js`, `mobile.js`, `profile.js`, `summary-browser.js`. | Only the three conflicts with `mobile-ux-top` above. |
| `swap-tabs` · `638f518` | Clean | Clean against all three. |
| `no-mobile-zoom` · `3f5af0c` | Both sides added `web/landing/index.html` and `web/landing/landing.css`. | Only the two conflicts with `mobile-ux-top` above. |

To reproduce a comparison without checking out or updating either branch, run `git merge-tree --write-tree --name-only --no-messages 002de78 866898b` with the desired pair of commits. The first line is a tree ID. Any following paths need resolution.

After the fixes on `remaining-swarm` at `6d299f8`, `swap-tabs` still merges cleanly. The other three comparisons changed.

| Tip | Changes to the conflict list against `002de78` |
| --- | --- |
| `5d3f759` | Adds `web/index.html` and `tests/mobile.js`. |
| `866898b` | Adds `docs/SIGN_IN.md`, `docs/SOCIAL_TEST.md` and `tests/auth.js`. |
| `3f5af0c` | Adds `tests/mobile.js`, `web/index.html`, `web/landing/landing.js` and `web/style.css`. Keep the new bundled gesture module and omit the old standalone script. |

## Integration notes

- **Header and tabs.** Keep the app's stylesheet import, scrolling inside `#app > main`, visual viewport updates and heading focus on onboarding. Keep `viewport-fit=cover` on both documents. The root reuses the landing body but keeps its own head. Verify the sync row still leaves room for the timer on short screens.
- **Guest removal.** This branch also removes web email sign-in. Without configured providers the journal stays closed. Preserve the native guest flow. Keep the account-scoped load, retry and both sign-out paths, then navigate to Start for a running timer or Home otherwise. Retain callback cleanup after verification, the provider return to `/` and sign-out to `/?app=1`. Remove the `sw.guest` shortcut when disabling web guest entry. Leave existing browser journals untouched. Adapt the landing and mobile tests to the account fixture and use `/?app=1` for direct sign-in.
- **Tab order.** Both the iPhone TabView and the web menu use Home → Feed → Insights → Start on `638f518`. Keep the existing tags, IDs and Start styling. Assert the order as well as the active tab. Refresh screenshots after combining the branches.
- **Zoom.** Retain the redesigned landing page and both Vite entry points. Keep focus, double-tap and pinch zoom off, preserve scrolling and the Contrast slider, and remove the older test expectation that pinch increases the scale. A classic script in `web/no-pinch.js` is missing from Vite's production output unless it is bundled or served from `web/public/`.

## Browser rehearsal

Two temporary archives of `002de78` combined the tab order and zoom changes, one with the mobile header changes as well. They retained the guest flow. Chrome 158 used touch emulation at 390×844, 320×568, 844×390 and 568×320.

| Check | Result |
| --- | --- |
| Development server | All 14 checks passed. Six full guest journeys covered both portrait sizes on each copy plus landscape on the header copy. Eight additional cases checked all four sizes on both copies. |
| Original production script location | All four gesture checks on the header copy failed. Both documents referenced a missing `/no-pinch.js`. The WebKit gesture events went uncanceled even though Chrome kept scale 1. |
| Script served from `web/public/` | All eight production cases passed. Both landing URLs, sign-in and Home kept scale 1. The synthetic gesture events were canceled. |
| Final bundled module | On two fresh copies of `6d299f8` with the same tab and header combinations, all 14 development and eight production checks passed. [The shared module](../web/gestures.js) loads from both entry points and limits gesture cancellation to touch devices. |

The journeys checked hit targets, scroll and safe areas, rotation, input focus, tab navigation, History selecting Insights and a restored timer selecting Start. The gesture checks also exercised the Contrast slider. These checks use emulation. Repeat on physical Safari with the browser bars expanded and collapsed. The account-only combination still needs a browser run after resolving its sign-in conflicts.

To check the bundled module after future edits, run `pnpm build` and `pnpm exec vite preview web --host 127.0.0.1 --port 4481 --strictPort`. In a second terminal run `LANDING_ORIGIN=http://127.0.0.1:4481 pnpm test:landing`. The test verifies both the viewport scale and cancellation of all three gesture events. Run `pnpm test:mobile` against the guest development server for the journal and form journeys.

## iPhone rehearsal

An isolated copy of `6d299f8` with the two SwiftUI tabs reordered from `638f518` passed a guest XCTest on an iPhone 16 Pro simulator running iOS 27.2. All four buttons were on screen, tappable and in the expected left-to-right order. **See all history** opened Insights, **Start a session** opened Start and relaunching with an active timer selected Start. The tab swap remains confined to the test copy and its original branch.
