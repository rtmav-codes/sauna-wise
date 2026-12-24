# Session summaries

Saving finishes before analysis starts. The recap immediately compares the displayed duration with earlier sessions of the same mode, using whole seconds. You can close it while the summary is being prepared. If the service is unavailable the session, timing comparison and available chart remain usable.

## Automatic recaps

| Client | What happens |
| --- | --- |
| iPhone | Saving a session, receiving a Watch completion or opening a history row loads available Health data. The active dashboard requests an AI summary after the query finishes. A Watch delivery received before sign-in is processed when a profile claims it. |
| Web | Saving or reopening a session requests a timing-based AI summary. The browser does not save temporary timer readings. Recaps can compare a synced manual heart-rate average with earlier manual averages for the same activity. |
| Watch | Shows timing comparisons and available readings. Open the transferred row in Home or Activities on iPhone for the chart and AI summary. |

On iPhone and web, the AI summary groups observations and next steps under topic icons. New recaps use Markdown headings, short paragraphs, bullets and bold highlights for key measurements and takeaways. Older plain-text summaries still open from the local cache.

The regular iPhone app checks whether HealthKit needs authorization. An empty result can mean missing samples, pending synchronization or restricted access. TimerOnly builds and entries without known measurement intervals skip HealthKit. A manually logged average can supply context when there is no heart-rate trace. The service can also summarize timing alone.

The iPhone uses active timer intervals to match Apple Health samples, including measurements synchronized from Watch. The chart shows individual measurements from one source, subtracts pauses from elapsed time and marks low, average and peak BPM. A solitary reading appears as a point. A pause or a gap over 15 seconds breaks the line. Each shorter continuous span contributes half its duration to each endpoint’s zone. Percentages use estimated covered seconds, with uncovered time left unassigned. See [zone settings and sampling](../WEARABLES.md).

Cooldown readings are kept separate from in-session averages and zones. The service receives the actual time of each selected reading near 10 and 30 minutes. Sparse data limits what can be inferred. A first recorded value may be well after entry. The recap cannot establish hydration, safety or a medical diagnosis.

The thermal strain index and fluid estimates are comparative heuristics. Their direction reflects a [small dry and steam sauna study](https://pubmed.ncbi.nlm.nih.gov/24899780/). The weights and guidance tiers are app estimates. The four-hour workout flag prompts a conditional note about [repeated cold immersion after resistance training](https://pmc.ncbi.nlm.nih.gov/articles/PMC11235606/). The interval is a product rule, and a workout category alone cannot establish whether someone lifted weights.

## Request and privacy

The [Go service](../summary) accepts POST requests to `/api/summary` with a JSON body of at most 8 KiB. It rejects unknown or duplicate fields and validates the type, range and consistency of supplied numbers. Existing timing-only requests still work.

| Fields | Meaning |
| --- | --- |
| `mode`, `durationSeconds`, optional `previousAverageSeconds` | Sauna, steam room, ice bath or contrast in lowercase. Whole seconds from 0 through 86,400. The previous average can also be null. |
| Optional `heartRate` object | Contains `sampleCount` (1–100,000), `entryBPM`, `lowBPM`, `averageBPM`, `peakBPM`, `endBPM` (20–250), and `series` of up to 48 `[elapsedSeconds, bpm]` pairs in time order. |
| `zoneCutoffs`, `zoneSeconds` | Optional paired arrays of up to nine increasing boundaries and one whole-second estimate per zone. Cutoffs use the local age and weight estimate or a manual override. |
| `recoveryBPM`, `recoverySeconds` | Optional same-source reading closest to one minute after finish, within 1–180 seconds. Requires a fresh final reading. |
| `recentCount`, `recentAverageBPM`, `recentPeakBPM` | Optional count, mean of averages and mean of peaks for up to five earlier same-mode sessions with usable samples. |
| Optional `recovery` object | Requires `heartRate`. Includes the same `peakBPM`, one or both of `tenMinuteBPM` and `thirtyMinuteBPM` paired with `tenMinuteSeconds` (300–1,199) and `thirtyMinuteSeconds` (1,200–1,800), and signed `dropBPM` from peak to the latest supplied sample. |
| Optional `metrics` object | Contains one or more groups or fields below. |
| `humidityPct`, `strainIndex`, `strainLabel` | Modeled humidity (0–100%, with water represented by 100), estimated environmental strain (0–10,000) and level (`light`, `moderate`, `high`). |
| `estimatedFluidML`, `electrolyteTier` | Estimated fluid loss (0–50,000 mL) and guidance tier (`none`, `light`, `moderate`, `heavy`). Bounds constrain data sizes and do not specify intake. |
| `workoutCategory`, `minutesSinceWorkout`, `hypertrophyAlert` | Together for workouts ending 0–240 minutes before exposure. Categories are `traditional_strength`, `functional_strength`, `core` and `hiit`. The numeric flag is 1 for ice bath or contrast, 0 otherwise. |
| `transitionLagSeconds`, `endingModality` | Contrast only. Total transition time (0–86,400 seconds) and finish (`cold`, `heat`, `warm_rest`). |
| `manualAverageBPM`, `respiratoryRate`, `skinTemperatureDeltaC` | A manual average (20–250 BPM) is used only without `heartRate`. Breathing rate (1–100 breaths/min) and sleeping wrist skin trend (±10°C versus baseline) are optional. |
| `thermalComfort`, `sleepQuality`, `soreness`, `moodEnergy` | Self-reported 1–5 ratings. Comfort refers to the session. The three next-day ratings travel together. Higher soreness means more soreness. |

Notes, venue names, mood tags, absolute temperatures, photos, names, dates, age, weight, raw sleep and HRV readings, device details and account or session IDs stay out of the summary body. Hosted clients send a Supabase access token in the Authorization header. The service verifies it against Supabase and rejects anonymous sessions. It sends only its own fixed instructions and formatted facts to OpenAI using the Responses API with `store: false`. Review [OpenAI data controls](https://developers.openai.com/api/docs/guides/your-data) when evaluating retention.

The response contains `summary` and `model`. Only the summary is displayed. The service and clients check for 160–12,000 UTF-8 bytes, at least three nonempty lines, the correct mode and clock, and the average and peak BPM when supplied. They reject raw HTML, URL markers, provider names and unsafe control characters. The clients render section headings, bullets, bold, italics and inline code without activating links or loading images. These checks cannot verify every statement. Generated text stays separate from the journal and shared posts.

Successful summaries are cached per account and workout using a SHA-256 hash of the request fields with the local session identity. The iPhone stores text in protected Application Support files excluded from backup. Web uses browser storage. Concurrent requests share the same work. Reopening or relaunching with the same inputs uses cached text. New measurements, comfort or readiness ratings, late Watch sync, changed cutoffs or an updated comparison can produce a new request. Each new generation may incur API charges.

## Hosted web and physical iPhone

1. Configure [Supabase sign-in](SIGN_IN.md) and the [Go function](../api/summary.go). Store `OPENAI_API_KEY` only in the protected Vercel server environment. Never prefix it with `VITE_` or include it in Xcode, client settings, logs or source control.
2. The function reads `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` when both server overrides are absent. Set `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` together to override the pair. Incomplete overrides disable the service.
3. Configure the [public iPhone sign-in values](SIGN_IN.md#supply-the-two-public-values). With the SaunaWise Supabase project, the app and simulator default to `https://sauna-wise.vercel.app/api/summary`. Web uses the same-origin path. For a different project use `SAUNAWISE_SUMMARY_ORIGIN` in an unshared Xcode Run scheme with that project’s trusted HTTPS origin.
4. Check a synthetic session from an authenticated account. Verify **AI summary**, close the recap and reopen it. A 401 means sign-in is required, 422 indicates rejected output, 429 indicates a quota limit and 503 indicates missing configuration.

The provider budget is 2,200 output tokens. The handler has a 60-second deadline, Vercel allows 70 seconds and clients allow 75 seconds. The process limits generation to six requests per user and 30 total per minute. Public deployment needs shared quotas across instances.

## Local verification

| Command | Checks |
| --- | --- |
| `npm test` | Web navigation, activity filters, Markdown rendering, request construction, authentication, validation and caching. |
| `npm run test:ai` and `npm run test:summary` | Chrome fixtures for automatic summaries, full sections, failed responses, retry and reload. |
| `sh scripts/test-swift.sh` | Watch import, interval matching, sparse chart data, zones, Activities filters, Markdown parsing, topic icons, Bearer handling, redirects, summary validation and cache behavior. |
| `go test ./...` | Server-side input, authentication, quotas, generated prompt and upstream response checks using test transports. |
| `pnpm test:iphone` | TimerOnly UI checks in a disposable simulator, including missing readings and a disabled service. |

For an optional live test with synthetic data, start `go run ./cmd/saunawise` with a server-only key in that process, or use `-env-file /absolute/path/to/private/.env`. Never expose this development listener. Local web development at port 4317 and a simulator explicitly configured with `SAUNAWISE_SUMMARY_ORIGIN=http://127.0.0.1:8787` use loopback without a Supabase token. The `pnpm test:summary --live` and `pnpm test:iphone --live` commands each send one synthetic session through that listener.
