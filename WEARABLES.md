# SaunaWise wearable integration plan

Today each device runs its own timer. The native apps can read the latest authorized Apple Health samples. No wearable controls a second device yet. Every proposed integration below needs device testing before we advertise support.

## User experience

1. In Profile → Devices, choose a provider, grant individual permissions and see the last sync, available metrics and whether the device supports a standalone timer, live data or imports only.
2. Choose the session, then choose a timer host. Default to this device. Offer a paired Watch only after it confirms availability. A cloud connection alone never enables a remote Start button.
3. Show the device warning on every new timed session. Always leave the phone outside. For each stage check the exact model, manufacturer guidance, temperature and immersion conditions. When suitability is unknown, offer an outside timer or manual entry. Never infer steam or sauna suitability from water resistance. Follow [Apple’s restrictions](https://support.apple.com/en-us/109522) and [temperature guidance](https://support.apple.com/en-us/108766).
4. If handing off, wait for the wearable to acknowledge the session ID. On timeout, offer retry or cancellation. Reconcile any pending start before creating another. Let the host finish offline and sync later. Warn if a disconnected phone cannot receive alerts.
5. Show measured intervals, gaps and source on the recap. Allow optional imports after the fact and keep health data out of public activity cards by default.

## Delivery order

| Phase | Devices | Integration and acceptance test |
| --- | --- | --- |
| 1 | Apple Watch SE, Series and Ultra | Use WatchConnectivity for session commands and queued sync. Evaluate [HealthKit](https://developer.apple.com/documentation/updates/healthkit) for authorized samples and supported live recording. Validate timer handoff, offline finish, permission denial and recovery on the family SE and Ultra at room temperature. Avoid recording passive exposure as exercise just to keep the app running. |
| 2 | Bluetooth chest straps, arm bands and optical monitors such as Polar, Wahoo and Garmin | Prototype Core Bluetooth for models exposing the [Heart Rate Service](https://files.bluetooth.com/wp-content/uploads/2024/10/HRS.ICS.p3.pdf). Test reconnects, signal loss through walls and stale samples. A strap needs a compatible receiver in range. Never assume onboard storage. |
| 3 | Garmin watches, Polar, Suunto and COROS | Request [Garmin Health](https://developer.garmin.com/gc-developer-program/enterprise/health-api/), [Polar AccessLink](https://www.polar.com/accesslink-api/) and [Suunto](https://apizone.suunto.com/) access. Evaluate COROS partner access and Garmin Connect IQ separately. Start with post-sync imports. Test delayed delivery and duplicate imports from Apple Health. |
| 3 | WHOOP bands, Oura rings, Ultrahuman, RingConn, Amazfit/Zepp and Withings | Connect [WHOOP](https://developer.whoop.com/docs/developing/support/) and [Oura V2](https://cloud.ouraring.com/v2/docs) for historical context. For other vendors verify exported Apple Health records first, then assess partner access. Test overnight timestamps and missing recovery metrics. |
| 3 | Fitbit bands and Pixel Watch | Evaluate [Google Health API](https://developers.google.com/health/about) for authorized cloud imports. Test revocation and incremental sync. |
| 4 | Galaxy Watch, Galaxy Ring, Pixel Watch and other Wear OS devices | Build an Android companion for [Health Connect](https://developer.android.com/health-and-fitness/health-connect/availability). Evaluate [Samsung Health](https://developer.samsung.com/health/data/guide/introduction.html) for gaps and [Wear OS Health Services](https://developer.android.com/health-and-fitness/health-services) for watch-side recording. Validate capabilities per model. |
| 4 | Huawei, Xiaomi and other fitness bands | Investigate [Huawei Health Kit](https://developer.huawei.com/consumer/en/hms/huaweihealth/) and [Xiaomi](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2328) by market. Check permissions, region and data availability. Offer manual logging where no validated export exists. |

Start partner applications early. Cloud integrations require a backend and vendor approval where applicable. Defer Android installation work until the iPhone and web flows are stable.

## Data and release checks

- Assign each session a UUID, host, ordered event sequence, UTC timestamps and stage boundaries. Replay pause, resume, stage and finish events idempotently. Test repeated commands, clock changes, offline restarts and interrupted transfers.
- Store sample source, provider record ID, measurement time, unit and method. Deduplicate provider retries and select a single preferred source for overlapping measurements. Distinguish wrist, water and room temperature. Keep HRV methods separate. Compute zones only from covered heart rate intervals with known thresholds.
- Use scoped authorization and server-side credential storage for cloud providers. Provide disconnect, revoke and delete controls. Require separate consent for cloud sync, AI summaries and sharing. Never send raw health records to analytics.
- Before enabling any model, document supported OS versions, mode restrictions and observed sync latency. Test missing sensors and denied permissions. Logging must work without a wearable.
