import Foundation

@main
enum HealthZoneTests {
    @MainActor
    static func main() async throws {
        var checks = 0
        func check(_ condition: Bool, _ description: String, line: Int = #line) {
            guard condition else {
                print("FAIL at line \(line) · \(description)")
                exit(1)
            }
            checks += 1
        }
        func time(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
        func interval(_ start: Double, _ end: Double) -> DateInterval {
            DateInterval(start: time(start), end: time(end))
        }
        func sample(_ bpm: Double, at start: Double, until end: Double? = nil) -> HeartRateZones.Sample {
            .init(time: time(start), bpm: bpm, coveredUntil: end.map(time))
        }

        // Synthetic cutoffs for arithmetic checks only.
        let invalid: [[Double]] = [[], [0], [-1], [10, 10], [20, 10], [.nan], [10, .infinity]]
        for boundaries in invalid {
            check(HeartRateZones(boundaries: boundaries) == nil, "Reject boundaries \(boundaries)")
        }
        let zones = HeartRateZones(boundaries: [10, 20.5])!
        check(zones.zoneIndex(for: 9.99) == 0, "No rounding before classification")
        check(zones.zoneIndex(for: 10) == 1, "Exact lower boundary")
        check(zones.zoneIndex(for: 20.49) == 1, "Below a fractional boundary")
        check(zones.zoneIndex(for: 20.5) == 2, "Exact final boundary")
        check(zones.zoneIndex(for: 21) == 2, "Above the last boundary")
        for bpm in [0.0, -1, .nan, .infinity, -.infinity] {
            check(zones.zoneIndex(for: bpm) == nil, "Exclude invalid bpm \(bpm)")
        }

        let active = [interval(0, 10), interval(20, 30)]
        let empty = zones.summary(samples: [], during: active)
        check(empty?.gaps == active, "All active time is uncovered without readings")
        check(empty?.samplesByZone == [0, 0, 0], "Empty zone counts")
        let points = zones.summary(samples: [
            .init(time: time(0), bpm: 5), sample(11, at: 1), sample(22, at: 29, until: 29),
            sample(11, at: -1), sample(11, at: 10), sample(11, at: 15), sample(11, at: 30)
        ], during: active)
        check(points?.samplesByZone == [1, 1, 1], "Only points inside half-open active intervals count")
        check(points?.secondsByZone == [0, 0, 0], "Point readings never imply elapsed time")
        check(points?.gaps == active, "No filling between points, across pauses or at the ends")

        let spans = [
            sample(5, at: 25, until: 28), sample(10, at: 4, until: 7),
            sample(20.5, at: 20, until: 23.75), sample(5, at: 1.25, until: 4),
            sample(21, at: 7.5, until: 8)
        ]
        let measured = zones.summary(samples: spans, during: active.reversed())
        check(measured?.samplesByZone == [2, 1, 2], "Unsorted intervals and samples")
        check(measured?.secondsByZone == [5.75, 3, 4.25], "Only verified spans contribute time")
        check(measured?.gaps == [interval(0, 1.25), interval(7, 7.5), interval(8, 10),
                                  interval(23.75, 25), interval(28, 30)], "Exact gaps exclude paused time")

        let unusable = zones.summary(samples: [
            sample(11, at: -1, until: 1), sample(11, at: 9, until: 21), sample(11, at: 29, until: 31),
            sample(11, at: 5, until: 4), sample(.nan, at: 2, until: 6), sample(11, at: .nan),
            sample(11, at: 3, until: .nan), sample(11, at: 6, until: .infinity)
        ], during: active)
        check(unusable?.samplesByZone == [0, 0, 0], "Drop malformed and boundary-crossing readings")
        check(unusable?.gaps == active, "Unusable readings leave gaps")
        check(zones.summary(samples: spans, during: [])?.samplesByZone == [0, 0, 0], "No active time")
        let adjacent = zones.summary(samples: [sample(10, at: 0, until: 2), sample(21, at: 2, until: 5)],
                                     during: [interval(0, 2), interval(2, 5)])
        check(adjacent?.secondsByZone == [0, 2, 3] && adjacent?.gaps.isEmpty == true, "Touching edges")
        check(zones.summary(samples: spans + [spans[0]], during: active) == nil, "Duplicate coverage")
        check(zones.summary(samples: spans + [sample(11, at: 2, until: 6)], during: active) == nil,
              "Conflicting coverage")
        check(zones.summary(samples: [], during: [interval(0, 5), interval(4, 6)]) == nil, "Overlapping timers")
        check(zones.summary(samples: [], during: [interval(1, 1)]) == nil, "Empty interval")
        check(zones.summary(samples: [], during: [interval(0, .infinity)]) == nil, "Nonfinite interval")

        // The same parser handles fresh drafts and previously saved fields.
        for invalid in [[], [""], [" "], ["0"], ["-1"], ["nan"], ["inf"], ["1e3"], ["10 bpm"],
                        ["10,20"], ["10", ""], ["10", "10.0"], ["21", "20"], ["10.0.1"]] {
            check(ZoneCutoffs(invalid) == nil, "Reject invalid entries \(invalid)")
        }
        let draft = ZoneCutoffs([" 10 ", "20,50"], decimalSeparator: ",")!
        check(draft.fields == ["10", "20.50"], "Trim input and normalize a local decimal separator")
        check(draft.zones.boundaries == zones.boundaries, "Use the entered values without rounding")
        check(draft.range(for: 0) == "Below 10 bpm", "First range")
        check(draft.range(for: 1) == "10 to <20.50 bpm", "Interior range")
        check(draft.range(for: 2) == "20.50 bpm and up", "Open final range")

        for age in ["", "12", "110.1", "111", "30.0", "30 years"] {
            check(AgeWeightZones.parseAge(age) == nil, "Reject invalid age \(age)")
        }
        check(AgeWeightZones.parseAge("13") == 13 && AgeWeightZones.parseAge("110") == 110,
              "Age bounds are inclusive")
        for weight in ["", "29.99", "300.01", "1e2", "nan", "70.1.2"] {
            check(AgeWeightZones.parseWeight(weight, unit: .kg, decimalSeparator: ".") == nil,
                  "Reject invalid kg input \(weight)")
        }
        check(AgeWeightZones(age: 13, weightKg: 30) != nil && AgeWeightZones(age: 110, weightKg: 300) != nil,
              "Weight bounds are inclusive")
        check(AgeWeightZones(age: 12, weightKg: 70) == nil && AgeWeightZones(age: 30, weightKg: .nan) == nil,
              "Stored values must pass validation too")
        check(AgeWeightZones.parseWeight("70,5", unit: .kg, decimalSeparator: ",") == 70.5, "Local decimal weight")
        check(AgeWeightZones.parseWeight("66", unit: .lb, decimalSeparator: ".") == nil &&
              AgeWeightZones.parseWeight("661.4", unit: .lb, decimalSeparator: ".") == nil, "Check pounds in kg")
        for kg in [30.0, 300.0] {
            let pounds = String(WeightUnit.lb.displayValue(kg))
            check(AgeWeightZones.parseWeight(pounds, unit: .lb) == kg, "Pounds preserve the inclusive \(kg) kg bound")
        }
        let kilograms = AgeWeightZones.parseWeight("150.5", unit: .lb, decimalSeparator: ".")!
        check(abs(kilograms - 150.5 * 0.45359237) < 1e-9 &&
              abs(WeightUnit.lb.displayValue(kilograms) - 150.5) < 1e-9, "Decimal pounds round trip through kg")

        let estimate = AgeWeightZones(age: 30, weightKg: 70)!
        check(estimate.maxHR == 187 && AgeWeightZones(age: 70, weightKg: 70)?.maxHR == 159,
              "Tanaka estimates at reference weight")
        check(estimate.cutoffs.fields == ["112", "131", "150", "168"], "Five zones from rounded percentages")
        check(AgeWeightZones.weightAdjustment(50) == 1 && AgeWeightZones.weightAdjustment(90) == -1,
              "Weight correction changes sign at 70 kg")
        // The positive cap can only be exercised outside the valid input range.
        check(AgeWeightZones.weightAdjustment(-50) == 5 && AgeWeightZones.weightAdjustment(300) == -5,
              "Weight adjustment stays within five bpm")
        let revised = AgeWeightZones(age: 35, weightKg: 90)!
        check(revised.maxHR == 182.5 && revised.cutoffs.fields == ["110", "128", "146", "164"],
              "Apply percentages before rounding the adjusted estimate")

        let displayCutoffs = ZoneCutoffs(["110", "120.125", "130.001"])!
        func displayed(_ value: Double, locale: String = "en_US") -> String {
            PulseReading.displayBPM(value, cutoffs: displayCutoffs, locale: Locale(identifier: locale))
        }
        check(displayed(109.6) == "109.6", "A whole-bpm label would imply the next zone")
        check(displayed(109.6, locale: "fr_FR") == "109,6", "Use the local decimal separator")
        check(displayed(110.0.nextDown) == "<110", "Do not round up to the next zone")
        check(PulseReading.dialLabel(110.0.nextDown, cutoffs: displayCutoffs) == "<110",
              "Watch dial and chart cannot format a pulse into a different zone")
        check(displayed(110) == "110", "Exact boundary is the start of the next zone")
        check(displayed(120.1249) == "120.12", "Keep a compact reading inside its zone")
        check(displayed(120.125) == "≥120.125", "Rounding down at a fractional cutoff can imply the prior zone")
        check(displayed(130.001) == "≥130.001", "Respect fine-grained cutoffs")
        check(displayed(130.01) == "130.01", "Keep two useful decimal places")

        func reading(_ bpm: Double, at start: Double, end: Double? = nil, source: String = "A",
                     id: UUID = UUID(), count: Int = 1, manual: Bool = false) -> PulseReading? {
            PulseReading(id: id, sourceID: source, sourceName: "Source \(source)", start: time(start),
                         end: time(end ?? start), bpm: bpm, count: count, userEntered: manual)
        }
        for bpm in [0.0, -1, .infinity, .nan] {
            check(reading(bpm, at: 0) == nil, "Invalid reading cannot affect mean or peak")
        }
        check(reading(10, at: 1, count: 2) == nil, "A series is not a single reading")
        check(reading(10, at: 1, manual: true) == nil, "Exclude user-entered Health records")
        check(reading(10, at: 1, source: "") == nil, "Require a source")
        check(reading(10, at: .nan) == nil && reading(10, at: 0, end: .infinity) == nil, "Finite times only")
        check(reading(10, at: 1, end: 0) == nil, "Reject reversed times")
        let fresh = reading(20.49, at: 20, end: 22)!
        check(fresh.isFresh(since: time(20), now: time(79.9)), "A reading may start at resume")
        check(!fresh.isFresh(since: time(0), now: time(80)), "Expire at one minute from sample start")
        check(!fresh.isFresh(since: time(21), now: time(23)), "No reading straddling resume")
        check(!fresh.isFresh(since: nil, now: time(23)), "Never show a paused reading")
        check(!fresh.isFresh(since: time(0), now: time(21)), "Reject a future end")
        let recent = [reading(10, at: 19)!, reading(40, at: 32)!, fresh, reading(5, at: 1)!]
        let latest = PulseReading.latest(in: recent, since: time(10), now: time(30))
        check(latest?.id == fresh.id, "Latest usable reading regardless of query order")
        check(latest.flatMap { draft.zones.zoneIndex(for: $0.bpm) } == 1, "Classify before display rounding")
        check(PulseReading.dialValue(20.49, cutoffs: draft) == 20.49, "Dial rounding must not cross a cutoff")
        check(PulseReading.dialValue(20.49, cutoffs: nil) == 20.5, "Compact dial without zones")
        check(PulseReading.dialValue(110.31, cutoffs: draft) == 110.3, "Compact rate within a zone")
        check(PulseReading.latest(in: recent, since: time(23), now: time(30)) == nil, "Empty after resume")

        let first = reading(9.51, at: 0)!
        // Exercise the Watch timeline using the same offline inputs as the timer and recap.
        var watch = WatchPulse()
        var timer = Session(mode: .sauna, start: time(0))
        watch.update(added: [], deleted: [], run: timer, now: time(1))
        check(watch.points.isEmpty && watch.latest == nil, "No readings means an empty chart")
        watch.update(added: [first], deleted: [], run: timer, now: time(1))
        check(watch.points.map(\.bpm) == [first.bpm], "Show a single point without a made-up baseline")
        timer.pause(at: time(10))
        check(watch.bpm(since: timer.start, now: time(11)) == nil, "Paused chart hides the live value")
        timer.start = time(20)
        let late = reading(10, at: 5)!
        watch.update(added: [fresh, first, late, reading(10, at: 10)!, reading(10, at: 9, end: 10)!] + recent,
                     deleted: [], run: timer, now: time(30))
        check(watch.points.map(\.elapsed) == [0, 1, 5, 10], "Sort and deduplicate by UUID, exclude pauses and future samples")
        check(watch.points.map(\.connectsToPrevious) == [false, true, true, false], "Break the trace at resume")
        check(watch.bpm(since: timer.start, now: time(30)) == fresh.bpm, "Match the fresh dial reading")
        check(watch.bpm(since: timer.start, now: time(80)) == nil && watch.points.last?.bpm == fresh.bpm,
              "Expire the live label without dropping historical points")
        let gap = reading(10, at: 80)!
        watch.update(added: [gap, reading(10, at: 81, source: "B")!], deleted: [late.id, recent[1].id],
                     run: timer, now: time(82))
        check(watch.points.map(\.elapsed) == [0, 1, 10, 70, 71], "Apply Health deletions and new readings")
        check(watch.points.suffix(2).allSatisfy { !$0.connectsToPrevious }, "Break at a long gap or sensor change")
        timer.pause(at: time(82))
        watch.update(added: [], deleted: [], run: timer, now: time(90))
        check(watch.points.last?.elapsed == 71 && watch.latest == nil, "Keep paused history on the frozen time axis")

        var live = WatchPulse()
        var run = Session(mode: .sauna, start: time(0))
        var monitor = WatchPulseMonitor(start: time(0))
        for second in 0...120 {
            let now = time(Double(second))
            if second.isMultiple(of: 5) {
                let measured = reading(80 + Double(second), at: Double(second))!
                live.collectWorkout(measured.bpm, interval: DateInterval(start: now, duration: 0), run: run, now: now)
                check(live.bpm(since: run.start, now: now) == measured.bpm, "Builder measurements arrive before storage")
                live.update(added: [measured], deleted: [], run: run, now: now)
                monitor.received(measured.start)
            }
            live.refresh(run: run, now: now)
            check(live.timeline.count == second + 1 && live.timeline.last?.second == second,
                  "One snapshot per active second despite overlapping callbacks")
            check(live.latest?.bpm == 80 + Double(second - second % 5) &&
                  live.timeline.last?.measurementID == live.latest?.id &&
                  live.timeline.last?.bpm == live.latest?.bpm &&
                  live.timeline.last?.measuredAt == time(Double(second - second % 5)), "Preserve measurement time on held ticks")
            check(!monitor.shouldRestartQuery(at: now), "Healthy delivery leaves the query intact")
        }
        check(live.points.count == 25 && live.points.dropFirst().allSatisfy(\.connectsToPrevious),
              "Builder and anchored callbacks reconcile without doubling measurements")
        let lastID = live.latest?.id
        live.refresh(run: run, now: time(121))
        check(live.heldUntil == 121 && live.timeline.last?.measurementID == lastID,
              "A dashed tail advances without adding measurements")
        monitor.received(time(120))
        check(!monitor.shouldRestartQuery(at: time(134.99)) && monitor.shouldRestartQuery(at: time(135)),
              "A duplicate callback cannot postpone stall recovery")
        live.refresh(run: run, now: time(135))
        check(live.latest == nil && live.heldUntil == nil && live.timeline.last?.measurementID == nil,
              "A stalled sensor leaves a gap, even if the refresh clock is healthy")
        check(!monitor.shouldRestartQuery(at: time(136)) && monitor.shouldRestartQuery(at: time(150)),
              "Restart again if the new subscription also stalls, without a retry storm")
        let recovered = reading(89, at: 153)!
        monitor.received(recovered.start)
        live.update(added: [recovered], deleted: [], run: run, now: time(153))
        check(live.latest?.id == recovered.id && live.points.last?.connectsToPrevious == false &&
              !monitor.shouldRestartQuery(at: time(165)), "A fresh post-recovery sample starts a new trace")
        run.pause(at: time(154))
        live.update(added: [], deleted: [], run: run, now: time(160))
        check(live.latest == nil && live.timeline.last?.second == 153, "The sampling clock pauses with the timer")
        run.start = time(172)
        live.update(added: [], deleted: [], run: run, now: time(172))
        check(live.timeline.last?.second == 154 && live.latest == nil, "Resume requires a fresh measurement")
        var silent = WatchPulseMonitor(start: time(0))
        check(silent.shouldRestartQuery(at: time(15)), "Recover if no initial sample arrives")
        var restoredLive = WatchPulse()
        restoredLive.refresh(run: run, now: time(2_592_000))
        check(restoredLive.timeline.count == 1, "Restoring a long-abandoned timer never allocates historical ticks")
        var delayed = WatchPulse()
        delayed.collectWorkout(86, interval: interval(173, 174), run: run, now: time(174))
        let stored = reading(86, at: 173, end: 174)!
        delayed.update(added: [stored], deleted: [], run: run, now: time(175))
        check(delayed.timeline.first?.measuredAt == time(174) && delayed.timeline.first?.bpm == 86 &&
              delayed.timeline.last?.measurementID == stored.id && delayed.points.count == 1,
              "A deferred HealthKit UUID replacement preserves the original builder snapshot")
        delayed.update(added: [], deleted: [stored.id], run: run, now: time(176))
        check(delayed.points.isEmpty && delayed.timeline.allSatisfy { $0.bpm == nil },
              "A deletion removes both provisional and confirmed snapshots")

        let records = [
            fresh, first, first, reading(9.51, at: 0)!, reading(90, at: 1, id: first.id)!,
            reading(10, at: 5)!, reading(20.5, at: 29)!,
            reading(90, at: -1)!, reading(90, at: 9, end: 10)!, reading(90, at: 10)!,
            reading(90, at: 12)!, reading(90, at: 19, end: 21)!, reading(90, at: 30)!,
            reading(80, at: 0, source: "B")!, reading(80, at: 3, source: "B")!
        ]
        let report = PulseReport(readings: records, during: active.reversed())!
        check(report.sourceName == "Source A", "Prefer the source with most eligible readings")
        check(report.samples.map(\.bpm) == [9.51, 10, 20.49, 20.5], "Deduplicate IDs and instants inside active windows")
        check(report.counts(for: draft) == [1, 2, 1], "Recap includes exact cutoffs and excludes pauses")
        check(abs(report.average - 15.125) < 1e-10 && report.peak == 20.5, "Same readings for average and peak")
        check(report.samples.allSatisfy { $0.coveredUntil == nil }, "No duration inferred from Health end dates")
        check(zones.summary(samples: report.samples, during: active)?.gaps == active, "All timer time stays uncovered")
        check(PulseReport(readings: records, during: []) == nil, "Manual sessions have no distribution")
        check(PulseReport(readings: [], during: active) == nil, "Missing readings have no distribution")
        check(PulseReport(readings: records, during: active + active) == nil, "Invalid session intervals")
        let tied = [reading(20, at: 2, source: "B")!, first]
        check(PulseReport(readings: tied, during: active)?.sourceName == "Source A" &&
              PulseReport(readings: tied.reversed(), during: active)?.sourceName == "Source A", "Stable source ties")
        let edited = ZoneCutoffs(["18"])!
        check(report.counts(for: edited) == [2, 2], "Past recaps use current cutoffs")
        let preview = PulseReport.syntheticPreview!
        check(preview.counts(for: ZoneCutoffs(["90", "110"])!) == [3, 4, 1], "Local synthetic preview")
        check(preview.counts(for: draft) == [0, 0, 8], "Include empty zones in the distribution")
        check(preview.samples.allSatisfy { $0.coveredUntil == nil }, "Preview also uses only points")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        check(ZoneFile(account: nil, directory: root) == nil, "Signed out has no profile")
        check(ZoneFile(account: "../guest", directory: root) == nil, "Invalid identity cannot use a guest file")
        let guest = ZoneFile(account: "", directory: root)!
        let id = UUID().uuidString
        let alice = ZoneFile(account: id, directory: root)!
        let bob = ZoneFile(account: UUID().uuidString, directory: root)!
        check(try guest.load() == nil, "No health defaults")
        try guest.save(draft)
        check(try alice.load() == nil, "New accounts never inherit guest settings")
        try alice.save(edited)
        check(try bob.load() == nil, "New accounts never inherit another account’s settings")
        let reopened = ZoneFile(account: id, directory: root)!
        check(try reopened.load()?.fields == edited.fields, "Local persistence across launches")
        try reopened.save(draft)
        check(try alice.load()?.fields == draft.fields, "Edit an existing configuration")
        try alice.save(nil)
        check(try reopened.load() == nil, "Clear deletes this profile’s configuration")
        check(try guest.load()?.fields == draft.fields, "Clearing an account leaves guest settings alone")
        let folder = root.appendingPathComponent("HeartRateZones-v1")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        check(files.count == 1, "Only guest preferences remain")
        let data = try Data(contentsOf: files[0])
        check(try JSONDecoder().decode([String].self, from: data) == draft.fields, "Store only cutoffs")
        try Data(#"["12","12"]"#.utf8).write(to: files[0])
        do {
            _ = try guest.load()
            check(false, "Malformed stored cutoffs must not enable zones")
        } catch CocoaError.fileReadCorruptFile {
            check(true, "Reject malformed stored cutoffs")
        }
        try guest.save(nil)
        check(try guest.load() == nil, "A broken file can still be cleared")
        try guest.save(nil)
        check(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty, "Clearing again leaves no data")

        let suite = "SaunaWiseTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = UUID().uuidString
        for (unit, goal) in [("", 3), ("K", 3), ("F", 0), ("C", 31)] {
            check(!estimate.completeOnboarding(account: account, weightUnit: .lb, temperature: unit,
                                               favorite: .ice, goal: goal, defaults: defaults),
                  "Require a temperature unit and weekly goal in range")
        }
        check(!defaults.bool(forKey: "onboarded" + account) &&
              AgeWeightZones.load(account: account, defaults: defaults) == nil,
              "An incomplete survey saves no measurements or completion flag")
        check(estimate.completeOnboarding(account: account, weightUnit: .lb, temperature: "C",
                                          favorite: .ice, goal: 3, defaults: defaults), "Complete the survey")
        check(defaults.bool(forKey: "onboarded" + account) && defaults.string(forKey: "unit" + account) == "C" &&
              defaults.string(forKey: "favorite" + account) == Mode.ice.rawValue &&
              defaults.integer(forKey: "goal" + account) == 3,
              "Persist the dashboard preferences and completion flag")
        check(defaults.integer(forKey: "age" + account) == 30 && defaults.double(forKey: "weightKg" + account) == 70 &&
              defaults.string(forKey: "weightUnit" + account) == "lb", "Store kg separately from the display unit")
        check(AgeWeightZones.load(account: account, defaults: defaults) == estimate &&
              AgeWeightZones.displayUnit(account: account, defaults: defaults) == .lb, "Reload profile measurements")
        for other in ["", id] {
            check(!defaults.bool(forKey: "onboarded" + other) && AgeWeightZones.load(account: other, defaults: defaults) == nil,
                  "Guest and other accounts remain separate")
        }

        #if canImport(Combine)
        let automatic = PulseSettings(account: account, directory: root, defaults: defaults)
        check(automatic.cutoffs?.fields == estimate.cutoffs.fields, "Use profile estimates by default")
        check(automatic.save(draft) && automatic.cutoffs?.fields == draft.fields, "Manual cutoffs override estimates")
        revised.save(account: account, unit: .kg, defaults: defaults)
        automatic.reload()
        check(automatic.estimate == revised && automatic.cutoffs?.fields == draft.fields,
              "Updating measurements refreshes the estimate and preserves the override")
        let restored = PulseSettings(account: account, directory: root, defaults: defaults)
        check(restored.cutoffs?.fields == draft.fields, "Manual override survives relaunch")
        check(restored.save(nil) && restored.cutoffs?.fields == revised.cutoffs.fields,
              "Removing the override immediately restores the latest estimate")
        automatic.reload()
        check(automatic.cutoffs?.fields == revised.cutoffs.fields, "Clearing the manual override persists")
        try Data("[]".utf8).write(to: folder.appendingPathComponent(account + ".json"))
        automatic.reload()
        check(automatic.loadFailed && automatic.cutoffs == nil, "Never silently replace unreadable manual cutoffs")
        check(automatic.save(nil), "An unreadable override can still be removed")
        defaults.removeObject(forKey: "weightKg" + account)
        automatic.reload()
        check(automatic.cutoffs == nil, "Incomplete measurements leave zones off")

        // Exercise the same settings object that each account's dashboard owns.
        let firstProfile = PulseSettings(account: id, directory: root)
        let original = ZoneCutoffs(["84"])!
        check(firstProfile.save(original), "Save one cutoff")
        firstProfile.requestHealth { throw CancellationError() }
        await firstProfile.healthRequest?.value
        check(!firstProfile.requestedHealth && firstProfile.healthRequestFailed && firstProfile.healthRequest == nil,
              "An interrupted request leaves the button available for retry")

        // Cancel the originating row's task as if the Watch timer paused.
        // The dashboard still owns one prompt and records its completion.
        var prompts = 0
        let row = Task { @MainActor in
            firstProfile.requestHealth { prompts += 1 }
            firstProfile.requestHealth(includingMetrics: true) { prompts += 1 }
            withUnsafeCurrentTask { $0?.cancel() }
        }
        await row.value
        await firstProfile.healthRequest?.value
        check(prompts == 1 && firstProfile.requestedHealth && !firstProfile.healthRequestFailed,
              "A dismissed row cannot cancel the request or cause a second prompt")
        check(firstProfile.metricsRequestID == nil, "Heart rate alone does not trigger other metric queries")
        firstProfile.requestHealth(includingMetrics: true) {}
        await firstProfile.healthRequest?.value
        check(firstProfile.metricsRequestID != nil, "A separate metrics request starts the latest readings panel")

        var leaving: PulseSettings? = PulseSettings(account: id, directory: root)
        leaving?.requestHealth { prompts += 1 }
        let abandoned = leaving?.healthRequest
        leaving = nil
        await abandoned?.value
        check(abandoned?.isCancelled == true && prompts == 1,
              "A queued request cannot open after its dashboard is released")
        let secondID = UUID().uuidString
        let secondProfile = PulseSettings(account: secondID, directory: root)
        check(!secondProfile.requestedHealth && secondProfile.cutoffs == nil, "Start a separate profile with zones off")
        check(secondProfile.save(ZoneCutoffs(["90", "110"])), "Save the second profile independently")
        let reopenedProfile = PulseSettings(account: id.lowercased(), directory: root)
        check(!reopenedProfile.requestedHealth, "A new dashboard requires its own Health request")
        check(reopenedProfile.cutoffs?.fields == original.fields, "Reopening the same UUID restores only its cutoffs")
        check(reopenedProfile.cutoffs.flatMap { preview.counts(for: $0) } == [1, 7], "Restored synthetic distribution")

        let unknown = PulseSettings(account: "invalid", directory: root)
        check(unknown.loadFailed && !unknown.save(original) && !unknown.save(nil), "Invalid profiles cannot write or clear")
        check(try guest.load() == nil, "A bad identity never writes the guest file")
        check(reopenedProfile.save(nil), "Clear the first profile")
        let cleared = PulseSettings(account: id, directory: root)
        check(cleared.cutoffs == nil && !cleared.loadFailed, "Clearing survives a relaunch")
        let unchanged = PulseSettings(account: secondID, directory: root)
        check(unchanged.cutoffs.flatMap { preview.counts(for: $0) } == [3, 4, 1],
              "Other profile retains its saved cutoffs after clear and relaunch")
        #endif

        print("Heart rate zones · \(checks) checks passed")
    }
}
