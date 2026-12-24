import Foundation

/// A clock tick is a snapshot of the last measurement, never a new HealthKit sample.
struct WatchPulse {
    struct Point {
        let elapsed: TimeInterval
        let reading: PulseReading
        var bpm: Double { reading.bpm }
        let connectsToPrevious: Bool
    }

    struct Tick {
        let second: Int
        let measurementID: UUID?
        let measuredAt: Date?
        let bpm: Double?

        init(second: Int, reading: PulseReading? = nil) {
            self.second = second
            measurementID = reading?.id
            measuredAt = reading?.end
            bpm = reading?.bpm
        }
    }

    private var readings: [UUID: PulseReading] = [:]
    private var provisional: [Date: UUID] = [:]
    private var mostRecent: PulseReading?
    private(set) var latest: PulseReading?
    private(set) var points: [Point] = []
    private(set) var timeline: [Tick] = []

    // The most recent observed second on the chart, separate from its
    // measured points. Never extend a trace across a gap, pause or deletion.
    var heldUntil: TimeInterval? {
        guard let tick = timeline.last, let latest, let point = points.last,
              tick.measurementID == latest.id, latest.id == point.reading.id,
              Double(tick.second) > point.elapsed else { return nil }
        return Double(tick.second)
    }

    func bpm(since start: Date?, now: Date) -> Double? {
        guard let latest, latest.isFresh(since: start, now: now),
              now.timeIntervalSince(latest.start) < WatchPulseMonitor.stall else { return nil }
        return latest.bpm
    }

    // Builder statistics have no sample UUID. Use the measurement timestamp,
    // never the callback time, and prefer the actual sample once it arrives.
    mutating func collectWorkout(_ bpm: Double, interval: DateInterval, run: Session, now: Date) {
        guard let start = run.start, interval.start >= start, interval.end <= now,
              mostRecent.map({ interval.start > $0.start }) ?? true,
              let reading = PulseReading(id: UUID(), sourceID: "workout", sourceName: "Apple Watch workout",
                                         start: interval.start, end: interval.end, bpm: bpm,
                                         count: 1, userEntered: false) else { return }
        provisional[reading.start] = reading.id
        add(reading, replacing: nil, run: run, now: now)
    }

    mutating func update(added: [PulseReading], deleted: [UUID], run: Session, now: Date) {
        if added.count == 1, let reading = added.first, deleted.isEmpty {
            add(reading, replacing: provisional.removeValue(forKey: reading.start), run: run, now: now)
            return
        }
        for reading in added {
            if let temporary = provisional.removeValue(forKey: reading.start) { readings[temporary] = nil }
            readings[reading.id] = reading
        }
        if !deleted.isEmpty {
            let removed = Set(deleted)
            let dates = Set(removed.compactMap { readings.removeValue(forKey: $0)?.end })
            for index in timeline.indices where timeline[index].measuredAt.map(dates.contains) == true {
                timeline[index] = Tick(second: timeline[index].second)
            }
        }
        rebuild(run: run, now: now)
    }

    private mutating func add(_ reading: PulseReading, replacing temporary: UUID?, run: Session, now: Date) {
        if let temporary { readings[temporary] = nil }
        let existing = readings.updateValue(reading, forKey: reading.id)
        // Normal live delivery only touches the tail. Rebuild for a batch,
        // out-of-order measurements, timer transitions or HealthKit corrections.
        guard existing == nil, let start = run.start, reading.start >= start, reading.end <= now,
              temporary == nil || points.last?.reading.id == temporary,
              points.last.map({ $0.reading.start < reading.start || $0.reading.id == temporary }) ?? true,
              reading.end >= (mostRecent?.end ?? start) else {
            rebuild(run: run, now: now)
            return
        }
        if temporary != nil { points.removeLast() }
        let previous = points.last?.reading
        let seconds = run.saved + reading.start.timeIntervalSince(start)
        append(reading, elapsed: seconds, after: previous.flatMap { $0.start >= start ? $0 : nil })
        mostRecent = reading
        refresh(run: run, now: now)
    }

    private mutating func append(_ reading: PulseReading, elapsed: TimeInterval, after previous: PulseReading?) {
        let connected = previous.map {
            $0.sourceID == reading.sourceID && reading.start > $0.start &&
                reading.start.timeIntervalSince($0.start) < WatchPulseMonitor.stall
        } ?? false
        points.append(Point(elapsed: elapsed, reading: reading, connectsToPrevious: connected))
    }

    private mutating func rebuild(run: Session, now: Date) {
        let ordered = readings.values.sorted {
            $0.start == $1.start ? $0.id.uuidString < $1.id.uuidString : $0.start < $1.start
        }
        mostRecent = PulseReading.latest(in: ordered, since: run.start, now: now)
        refresh(run: run, now: now)
        points.removeAll(keepingCapacity: true)

        // Use the timer's active seconds, excluding pauses. Older sessions can
        // have saved time without interval metadata. Leave that time blank.
        guard let intervals = HeartRateZones.activeIntervals(run.intervals ?? []),
              intervals.last.map({ $0.end <= (run.start ?? now) }) ?? true else { return }
        var elapsed = run.saved - intervals.reduce(0) { $0 + $1.duration }
        var remaining = intervals[...]
        var previous: PulseReading?
        for reading in ordered {
            while let interval = remaining.first, interval.end <= reading.start {
                elapsed += interval.duration
                remaining.removeFirst()
                previous = nil
            }
            let seconds: TimeInterval
            if let interval = remaining.first {
                guard reading.start >= interval.start, reading.end < interval.end else { continue }
                seconds = elapsed + reading.start.timeIntervalSince(interval.start)
            } else {
                guard let start = run.start, reading.start >= start, reading.end <= now else { continue }
                seconds = run.saved + reading.start.timeIntervalSince(start)
            }
            append(reading, elapsed: seconds, after: previous)
            previous = reading
        }
    }

    // Record the live display once per second. Delayed sensor callbacks can
    // update this second, but never rewrite history to imply earlier receipt.
    mutating func refresh(run: Session, now: Date) {
        guard let start = run.start, now >= start else {
            latest = nil
            return
        }
        let elapsed = run.elapsed(now).rounded(.down)
        guard let second = Int(exactly: elapsed) else { return }
        if let reading = mostRecent, reading.isFresh(since: start, now: now),
           now.timeIntervalSince(reading.start) < WatchPulseMonitor.stall {
            latest = reading
        } else {
            latest = nil
        }
        if let last = timeline.last {
            if last.second > second { return }
            if last.second == second { timeline.removeLast() }
            // Bound catch-up after a suspended process or a clock change.
            // Empty ticks mark missed display updates, never invented readings.
            if last.second < second {
                for missing in max(last.second + 1, second - 60)..<second {
                    timeline.append(Tick(second: missing))
                }
            }
        }
        timeline.append(Tick(second: second, reading: latest))
    }
}

/// Keep the query watchdog independent of the builder. Replaying the same
/// sample or refreshing the display must never postpone recovery.
struct WatchPulseMonitor {
    static let stall: TimeInterval = 15
    private(set) var queryDeadline: Date

    init(start: Date) { queryDeadline = start.addingTimeInterval(Self.stall) }

    mutating func received(_ sample: Date) {
        queryDeadline = max(queryDeadline, sample.addingTimeInterval(Self.stall))
    }

    mutating func shouldRestartQuery(at now: Date) -> Bool {
        guard now >= queryDeadline else { return false }
        queryDeadline = now.addingTimeInterval(Self.stall)
        return true
    }
}

#if os(watchOS)
import SwiftUI

struct WatchPulseReader<Content: View>: View {
    let run: Session
    @ViewBuilder let content: (WatchPulse) -> Content
    #if !TIMER_ONLY
    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var workout = WatchWorkout.shared
    @State private var requested = false
    #endif

    var body: some View {
        #if TIMER_ONLY
        content(WatchPulse())
        #else
        content(workout.pulse)
            .onChange(of: phase == .active && run.start != nil && !settings.requestingHealth, initial: true) { _, active in
                guard active else { return }
                workout.track(run)
                if !requested {
                    requested = true
                    settings.requestHealth { try await workout.requestAccess() }
                }
            }
        #endif
    }
}
#endif
