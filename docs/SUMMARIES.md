# Testing session recaps

SaunaWise shows a calculated comparison as soon as a session is saved. It compares the whole seconds on the displayed clocks with the average of earlier sessions in the same mode. Reopening an old recap excludes later sessions. A first session has no previous average.

The app labels a recap **AI summary · On device** only after accepting a generated sentence. The prompt contains the mode, duration and calculated comparison. It excludes notes, temperatures, health readings, dates, account details and photos. A model can rephrase the facts, provided it keeps the mode, exact times in order and comparison word. A short English vocabulary limits added claims. These checks can reject a valid paraphrase and cannot verify every possible meaning.

The web app checks the [Chrome Prompt API](https://developer.chrome.com/docs/ai/prompt-api) for English text and creates a session only for `available`. It passes a 15-second abort signal to creation and prompting and destroys the session after use. On iOS 26 or later, the app checks the [on-device Apple model](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) before using a fresh [LanguageModelSession](https://developer.apple.com/documentation/foundationmodels/languagemodelsession). Watch, earlier iOS versions, unavailable models, errors and rejected output keep the calculated result. The recap code has no remote inference path.

## Run from the repository root

These checks use synthetic sessions. They require no credentials, signed apps, connected devices, model downloads or running web server.

| Command | Coverage |
| --- | --- |
| `node --test tests/ai.test.js tests/model.test.js` | Calculations, simulated Prompt API states, input privacy, output checks and session cleanup. Also included in `pnpm test`. |
| `node tests/ai-browser.js` | Fresh offline Chrome profile with component updates disabled and guest sign-in stubbed. Reports native availability and the real summary or fallback. Two separate simulated responses exercise the save screen and source labels. Requires installed Chrome and the project's Playwright dependency. |
| `pnpm test:swift ai` | Compiles the session and recap logic with Swift and checks synthetic history, simulated responses, cancellation and errors. |
| `pnpm test:swift ai --live` | Also attempts four real requests on a Mac with an already available system model. Check the printed availability and accepted count. An unavailable model skips generation. If a ready model yields no accepted summaries, the check exits unsuccessfully. |

## Local verification

On macOS 26.6.2 the installed Apple model produced four accepted summaries covering first, shorter, longer and matched sessions. The one-second difference between `02:10` and `02:09` stayed intact. This exercised the shared Swift code on a Mac. iPhone generation remains unverified.

Chrome 158.0.8127.108 exposed the API but returned `unavailable` in the isolated offline profile. The calculated fallback ran. A simulated valid response switched the save screen to the AI label. A simulated reversed comparison retained the calculated label and correct difference. Real Chrome generation remains unverified.
