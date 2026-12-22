# Watch dial and chart · Synthetic simulator captures

## With synthetic readings

These eight images use **synthetic** sessions, temperatures and heart rates on watchOS 27.2. The timer kept running between the dial capture and the swipe up to the chart.

| Watch simulator | Sauna dial | Sauna chart | Ice bath dial | Ice bath chart |
| --- | --- | --- | --- | --- |
| Ultra 4 · 49 mm | [Dial](ultra-sauna-dial-synthetic.png) | [Chart](ultra-sauna-chart-synthetic.png) | [Dial](ultra-ice-dial-synthetic.png) | [Chart](ultra-ice-chart-synthetic.png) |
| SE 3 · 40 mm | [Dial](se-sauna-dial-synthetic.png) | [Chart](se-sauna-chart-synthetic.png) | [Dial](se-ice-dial-synthetic.png) | [Chart](se-ice-chart-synthetic.png) |

A separate simulator test app rendered the project’s SwiftUI pager, dial and chart with eight in-memory values from the [synthetic zone preview](../../../Apple/Health.swift). It spaced them 29 seconds apart to exercise the time axis. The last value on each dial matches the chart’s 84 bpm. The test app made no HealthKit queries or writes.

On both sizes, UI tests swiped up and checked the chart’s current value, point count and range. Additional cases covered Steam room, the Ice bath stage of Contrast, an empty chart, one expired reading with no current value and a paused chart retaining its history. The one-point check also verified the accessibility label.

## Without readings

These four screenshots show the actual Watch app during the ice stage of a **synthetic** Contrast session. No temperature or heart readings were supplied. The SE timer build offers **Controls**. The regular Ultra build offers **Read heart rate** before requesting access.

| Simulator and scheme | Dial | Heart rate |
| --- | --- | --- |
| SE 3 · `SaunaWiseWatchTimer` | [Ice stage](se-contrast-ice-dial-synthetic.png) | [Empty chart](se-contrast-ice-chart-synthetic.png) |
| Ultra 4 · `SaunaWiseWatch` | [Ice stage](ultra-contrast-ice-dial-synthetic.png) | [Empty chart](ultra-contrast-ice-chart-synthetic.png) |

Run `pnpm test:watch-ui` to repeat the [session checks](../../../tests/watchOS/WatchPagerTests.swift) without requesting Health access. Both tests open the chart by swipe and Digital Crown, pause, resume, switch stages, save, return to the menu and relaunch.

[Physical testing](../../WATCH_DEVICE_TEST.md) is still needed for device installation, real HealthKit delivery and paired transfer. The TimerOnly build shows no live bpm or trace.
