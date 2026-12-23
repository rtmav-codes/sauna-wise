# Session summaries

A saved workout immediately shows a local comparison with earlier sessions of the same type. Both clocks use whole seconds. A first session has no previous average. Closing the recap, skipping model setup or losing the network never blocks saving.

## Choose a summary

| Where | Automatic | Optional |
| --- | --- | --- |
| iPhone | Installed Gemma first. Without Gemma, try [Apple Foundation Models](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) on an eligible iOS 26+ device. Otherwise keep the calculated result. | Import or remove Gemma in the recap. With a configured server, choose OpenAI once per request. |
| Web | Use the [Chrome Prompt API](https://developer.chrome.com/docs/ai/prompt-api) only if the English model is already available. Otherwise keep the calculated result. | Local development or a signed-in hosted user can request OpenAI. |
| Watch | Calculated comparison and available readings. | Reopen a delivered guest session on the paired phone for iPhone summary options. |

**Local Gemma** is optional. Open a saved recap → **On-device Gemma** → **Import from Files**. See [model access and practical limits](GEMMA.md) for the exact gated 304 MB file and the runtime. The importer checks size and SHA-256 on the staged copy before moving it to the app’s private Application Support folder. It marks the directory for exclusion from backups. Model weights are shared across local profiles, with a new conversation per request. **Remove model** deletes the imported copy. The original download remains in Files. An invalid or unavailable generation leaves the comparison visible.

**OpenAI** runs only after **Summarize with OpenAI → Send timing and summarize**. There is no automatic switch to cloud processing. The clients send the mode, duration in seconds and previous average in seconds if present. No notes, temperature, date, pulse, zones, photos, name or profile are included in the generation request. The backend derives the comparison and forwards a fixed prompt to [GPT-5.4 mini](https://developers.openai.com/api/docs/models/gpt-5.4-mini) using the [Responses API](https://developers.openai.com/api/docs/quickstart) with `store: false`. Hosted requests also use an account token for Supabase authentication. That token never goes to OpenAI. Review [OpenAI data controls](https://developers.openai.com/api/docs/guides/your-data) for retention of abuse monitoring logs.

All model paths check the mode, displayed times, comparison and vocabulary before showing a source label. Conservative checks may reject valid paraphrases and cannot verify every possible meaning. Generated sentences stay in the recap view. They are not journal entries, health recommendations or shared posts.

## Try the local Go backend

Use Go 1.23 or later. Start the server separately from Vite. Use **one** of these options from the repository root.

- With `OPENAI_API_KEY` supplied to the Go process, run `go run ./cmd/saunawise`.
- With an existing private environment file outside the repository, run `go run ./cmd/saunawise -env-file /absolute/path/to/private/.env`. Only the named assignment is read. The file is never sourced or copied. Keep its contents out of terminals, client settings, git and build logs.

The development server accepts direct connections on `127.0.0.1:8787` only. Keep this listener local. It has no account requirement. Never expose it as a public proxy. Stop it with Control-C after testing.

1. **Web** — In another terminal run `pnpm dev`. Open [the local app](http://127.0.0.1:4317/) in Chrome. Use guest mode, log a synthetic seven-minute sauna workout and open the OpenAI option. Verify the time shown before and after requesting a summary.
2. **iPhone Simulator** — Run `SaunaWiseTimer` with the default simulator configuration. It calls the same listener on the Mac. Choose guest mode and open the recap of a manual workout.
3. **Physical phone** — Use the hosted HTTPS endpoint below. Loopback on a phone points to the phone itself.

Each explicit live request can incur API charges. The service rejects arbitrary prompts, unknown modes, duplicate fields and timings above 24 hours. It accepts at most six requests per user and 30 total per minute per running process.

## Hosted web and physical iPhone

1. Configure [Supabase sign-in](SIGN_IN.md) first. Deploy the repo from the root with its Vite project and [Go function](../api/summary.go) at `/api/summary`. See [Vercel's Go function documentation](https://vercel.com/docs/functions/runtimes/go#file-based-go-functions).
2. Set the **server** variables `OPENAI_API_KEY`, `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` in the intended deployment environment, then redeploy. Use a protected secret setting for the OpenAI key. Never prefix it with `VITE_` or put it in Xcode, a package resource, source control or an app configuration file. Configure the web client with only the two public Supabase values from the sign-in guide.
3. In an unshared Xcode Run scheme add `SAUNAWISE_SUMMARY_ORIGIN` as the **trusted HTTPS origin** of that same deployment, without a path or credentials. Enable the two public iPhone Supabase variables from the sign-in guide. Run from Xcode. A standalone launch needs separate public configuration before distribution.
4. Sign in to the same project on web and iPhone. Verify that an explicit summary returns **AI summary · OpenAI**. The hosted Go function validates the access token against Supabase’s user endpoint and rejects anonymous users. The iPhone restores the session from Keychain and refreshes it automatically. Only hosted requests receive the access token. Try an unauthenticated request and a disabled server and verify that calculated recaps still work.

Keep public registration restricted during personal testing. For public distribution, enforce durable account quotas, billing entitlements and spending limits outside the per-process limiter. Multiple serverless instances do not share in-memory counters.

## Verification

| Command | What it checks |
| --- | --- |
| `pnpm test` and `pnpm test:ai` | Browser calculations, rejected output, source labels, timing payload, account and origin controls, and local model availability. |
| `pnpm test:swift ai` | Native model file validation using synthetic bytes, timing, consent request payload, account handling, cancellation and invalid output. |
| `pnpm test:swift ai --live` | Also probes an available Apple model on the Mac. This does not test Gemma or iPhone inference. |
| `pnpm test:iphone` | Creates a fresh iPhone 16 Pro simulator, saves a synthetic zone cutoff, logs a session and opens the recap options. Removes that simulator on exit. |
| `pnpm test:iphone --live` | With the local Go backend running, also sends one synthetic session to OpenAI and checks the label in the iPhone recap. The key stays on the server. |
| `go test ./...` | Local file selection, Go request validation, auth, limits, upstream and response checks with fake transports. No live API access. |
| `pnpm test:summary` | Requires `pnpm dev` in guest configuration. Simulates a failed server, retry and success. |
| `pnpm test:summary --live` | Requires both local servers. Sends one synthetic session through Chrome and Go to OpenAI. |

Chrome and the iPhone simulator each displayed a live OpenAI recap for a synthetic session through the local Go backend. The iOS Gemma runtime linked in device and simulator builds. The exact Gemma checkpoint still requires user acceptance, import and a device trial. Do not infer iPhone latency or available memory from a successful build.
