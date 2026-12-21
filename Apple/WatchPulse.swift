import Foundation

/// An in-memory snapshot shared by the three pages of one Watch session.
struct WatchPulse {
    struct Point {
        let elapsed: TimeInterval
        let bpm: Double
        let connectsToPrevious: Bool
    }

    private var readings: [UUID: PulseReading] = [:]
    private(set) var latest: PulseReading?
    private(set) var points: [Point] = []

    func bpm(since start: Date?, now: Date) -> Double? {
        guard let latest, latest.isFresh(since: start, now: now) else { return nil }
        return latest.bpm
    }

    mutating func update(added: [PulseReading], deleted: [UUID], run: Session, now: Date) {
        for reading in added { readings[reading.id] = reading }
        for id in deleted { readings[id] = nil }

        let ordered = readings.values.sorted {
            $0.start == $1.start ? $0.id.uuidString < $1.id.uuidString : $0.start < $1.start
        }
        latest = PulseReading.latest(in: ordered, since: run.start, now: now)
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
            // Keep individual measurements visible, including isolated samples.
            // Don't connect different sensors, pauses or stale gaps.
            let connected = previous.map {
                $0.sourceID == reading.sourceID && reading.start > $0.start &&
                    reading.start.timeIntervalSince($0.start) < PulseReading.freshness
            } ?? false
            points.append(Point(elapsed: seconds, bpm: reading.bpm, connectsToPrevious: connected))
            previous = reading
        }
    }
}

#if os(watchOS)
import SwiftUI
#if !TIMER_ONLY
import HealthKit
#endif

struct WatchPulseReader<Content: View>: View {
    let run: Session
    @ViewBuilder let content: (WatchPulse) -> Content
    #if !TIMER_ONLY
    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.scenePhase) private var phase
    @State private var pulse = WatchPulse()
    #endif

    var body: some View {
        #if TIMER_ONLY
        content(WatchPulse())
        #else
        let active = phase == .active && settings.requestedHealth
        let start = active ? run.start : nil
        content(active ? pulse : WatchPulse())
            .task(id: start) {
                guard let start, HKHealthStore.isHealthDataAvailable() else { return }
                let predicate = heartRatePredicate(in: run.intervals ?? [], since: start)
                let query = HKAnchoredObjectQueryDescriptor(predicates: [predicate], anchor: nil)
                let store = HKHealthStore()
                while !Task.isCancelled {
                    // Each subscription starts with the whole session, including
                    // samples delivered while the app was in the background.
                    var snapshot = WatchPulse()
                    do {
                        for try await change in query.results(for: store) {
                            guard !Task.isCancelled else { return }
                            snapshot.update(added: change.addedSamples.compactMap(PulseReading.init),
                                            deleted: change.deletedObjects.map(\.uuid), run: run, now: Date())
                            pulse = snapshot
                        }
                    } catch {
                        guard !Task.isCancelled else { return }
                        pulse = WatchPulse()
                    }
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        #endif
    }
}
#endif
