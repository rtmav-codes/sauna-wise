import Foundation

@main
enum HealthZoneTests {
    static func main() {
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
        print("Heart rate zones · \(checks) checks passed")
    }
}
