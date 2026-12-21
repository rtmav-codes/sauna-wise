# SaunaWise wearable integration plan

## Current Apple behavior

- Each device runs its own timer. [`GuestTransfer`](Apple/SaunaWise.swift) queues completed Watch guest sessions, including manual entries, for the paired iPhone guest journal. The phone acknowledges new and [duplicate records](Apple/Session.swift) by UUID. The Watch can resend records that lack a receipt. The transfer includes timing and any logged temperature. Heart readings stay out of the journal. There is no active timer handoff, reverse history sync, signed-in sync or web delivery on this path.
- In regular builds, [`HealthPanel`](Apple/Health.swift) requests read access when someone taps **Read Apple Health**. While the timer runs, `HeartReading` checks roughly every ten seconds for a stored reading from the last minute, limited to the current unpaused interval. `SessionPulse` reports a sample count, arithmetic mean and peak from records contained in unpaused intervals. The receiving phone queries its own Health store for the recap, so results can differ by device or change later. `TIMER_ONLY` disables these reads.
- These [HealthKit queries](https://developer.apple.com/documentation/healthkit/reading-data-from-healthkit) read snapshots. SaunaWise starts no workout, records no continuous sensor stream and provides no safety monitoring. Keep missing data labeled unavailable. [HealthKit limits what an app can infer about read permission](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data).

## Test the heart rate math locally

With Swift installed, run [`sh scripts/test-swift.sh health`](scripts/test-swift.sh) or `pnpm test:swift health` from the repository root. The script compiles [the same helper as the app](Apple/Health.swift) with [synthetic fixtures](tests/health-zones.swift) in a fresh temporary directory. It uses Foundation only and requires no device, signing identity, Health data or credentials. It exercises classification and coverage independently of the app UI and transfer logic.

`HeartRateZones` is preparation for a future opt-in recap. There is no settings screen, saved configuration or zone display yet.

- Supply at least one finite, positive, strictly increasing bpm boundary. Each boundary starts the next zone. The first zone has index zero, and classification uses unrounded bpm. Invalid settings return `nil`. There are no default boundaries or training recommendations.
- Use one deduplicated source. A point reading increments `samplesByZone` and contributes zero seconds. Supply `coveredUntil` only for an interval known to be covered in the same zone. Never infer it from the next timestamp, polling frequency or an aggregate's end date. [HealthKit heart rate samples](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/heartrate) are discrete and may [represent a series](https://developer.apple.com/documentation/healthkit/accessing-condensed-workout-samples).
- Pass active intervals to `summary(samples:during:)`. Start is inclusive and end is exclusive. Invalid readings and spans crossing an active interval boundary are skipped. Invalid or overlapping active intervals and overlapping accepted spans return `nil`. `secondsByZone` and `gaps` partition active time, excluding pauses. For example, two isolated readings ten seconds apart leave all ten seconds uncovered.

## Remaining Apple work

1. **Completed sessions.** Test [background delivery and task completion](https://developer.apple.com/documentation/watchconnectivity/transferring-data-with-watch-connectivity) during suspension, relaunch, lost receipts, retries and re-pairing. The Watch tracks delivered UUIDs locally. Define recovery when the receiving journal or pairing changes. Confirm one guest history row per session and no signed-in imports. Apple requires paired devices for [`transferUserInfo`](https://developer.apple.com/documentation/watchconnectivity/wcsession/transferuserinfo%28_%3A%29). A simulator or successful local merge cannot verify delivery.
2. **Timer handoff.** New native Contrast timers retain their planned round count across restarts. Earlier timers use local preferences. Paused timers cannot advance stages. For live handoff, persist one host, the session ID, ordered command IDs and timestamps. Map cumulative splits through active intervals before attributing readings to stages. Require a [reachable counterpart](https://developer.apple.com/documentation/watchconnectivity/wcsession/isreachable) and an acknowledged start. Reconcile pending commands after timeout, clock changes or offline finish. Never queue a delayed start.
3. **Sensor recording.** Establish whether a supported recording mode fits the activity. Keep passive timers independent of workouts. For a genuine workout feature, separately review Apple's [workout session requirements](https://developer.apple.com/documentation/healthkit/running-workout-sessions), including explicit start and stop, permissions, background operation and save or discard controls. Test interruptions, stale readings, loss of contact and recovery at room temperature. Keep manual logging available throughout.
4. **Zone recap.** Add optional user-entered boundaries per profile, a way to clear them and a policy for changes to past recaps. Preserve sample source, ID, time and unit through filtering. Resolve duplicates and overlapping sources before summarizing. Show sample counts, covered seconds and gaps separately. Leave duration unavailable for point-only data and skip time attribution for manual records without active intervals.

## Proposed user experience

1. In Profile → Devices, choose a provider, grant individual permissions and see the last sync, available metrics and whether the device supports a standalone timer, live data or imports only.
2. Choose the session, then choose a timer host. Default to this device. Offer a paired Watch only after it confirms availability. A cloud connection alone never enables a remote Start button.
3. Show the device warning on every new timed session. Always leave the phone outside. For each stage check the exact model, manufacturer guidance, temperature and immersion conditions. When suitability is unknown, offer an outside timer or manual entry. Never infer steam or sauna suitability from water resistance. Follow [Apple’s restrictions](https://support.apple.com/en-us/109522) and [temperature guidance](https://support.apple.com/en-us/108766).
4. If handing off, wait for the wearable to acknowledge the session ID. On timeout, offer retry or cancellation. Reconcile any pending start before creating another. Let the host finish offline and sync later. Warn if a disconnected phone cannot receive alerts.
5. Show measured intervals, gaps and source on the recap. Allow optional imports after the fact and keep health data out of public activity cards by default.

## Delivery order

| Phase | Devices | Integration and acceptance test |
| --- | --- | --- |
| 1 | Apple Watch SE, Series and Ultra | Verify guest delivery first. Test timer handoff, offline finish, health access and recovery separately on each supported model at room temperature. |
| 2 | Bluetooth chest straps, arm bands and optical monitors such as Polar, Wahoo and Garmin | Prototype Core Bluetooth for models exposing the [Heart Rate Service](https://www.bluetooth.com/specifications/specs/heart-rate-service-1-0/). Test reconnects, signal loss through walls and stale samples. A strap needs a compatible receiver in range. Never assume onboard storage. |
| 3 | Garmin watches, Polar, Suunto and COROS | Request [Garmin Health](https://developer.garmin.com/gc-developer-program/enterprise/health-api/), [Polar AccessLink](https://www.polar.com/accesslink-api/) and [Suunto](https://apizone.suunto.com/) access. Evaluate COROS partner access and Garmin Connect IQ separately. Start with post-sync imports. Test delayed delivery and duplicate imports from Apple Health. |
| 3 | WHOOP bands, Oura rings, Ultrahuman, RingConn, Amazfit/Zepp and Withings | Connect [WHOOP](https://developer.whoop.com/docs/developing/support/) and [Oura V2](https://cloud.ouraring.com/v2/docs) for historical context. For other vendors verify exported Apple Health records first, then assess partner access. Test overnight timestamps and missing recovery metrics. |
| 3 | Fitbit bands and Pixel Watch | Evaluate [Google Health API](https://developers.google.com/health/about) for authorized cloud imports. Test revocation and incremental sync. |
| 4 | Galaxy Watch, Galaxy Ring, Pixel Watch and other Wear OS devices | Build an Android companion for [Health Connect](https://developer.android.com/health-and-fitness/health-connect/availability). Evaluate [Samsung Health](https://developer.samsung.com/health/data/guide/introduction.html) for gaps and [Wear OS Health Services](https://developer.android.com/health-and-fitness/health-services) for watch-side recording. Validate capabilities per model. |
| 4 | Huawei, Xiaomi and other fitness bands | Investigate [Huawei Health Kit](https://developer.huawei.com/consumer/en/hms/huaweihealth/) and [Xiaomi](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2328) by market. Check permissions, region and data availability. Offer manual logging where no validated export exists. |

Start partner applications early. Cloud integrations require a backend and vendor approval where applicable. Defer Android installation work until the iPhone and web flows are stable.

## Data and release checks

- Assign each session a UUID, host, ordered event sequence, UTC timestamps and stage boundaries. Replay pause, resume, stage and finish events idempotently. Test repeated commands, clock changes, offline restarts and interrupted transfers.
- Store sample source, provider record ID, measurement time, unit and method. Deduplicate provider retries and select a single preferred source for overlapping measurements. Distinguish wrist, water and room temperature. Keep HRV methods separate. Compute time in a zone only for covered intervals with known boundaries.
- Use scoped authorization and server-side credential storage for cloud providers. Provide disconnect, revoke and delete controls. Require separate consent for cloud sync, AI summaries and sharing. Never send raw health records to analytics.
- Before enabling any model, document supported OS versions, mode restrictions and observed sync latency. Test missing sensors and denied permissions. Logging must work without a wearable.
