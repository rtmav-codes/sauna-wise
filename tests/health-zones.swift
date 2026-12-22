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

        #if canImport(Combine)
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
