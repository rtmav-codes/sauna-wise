import Foundation

/// Caller-supplied bpm boundaries. Each boundary starts the next zone.
struct HeartRateZones {
    let boundaries: [Double]

    init?(boundaries: [Double]) {
        guard !boundaries.isEmpty else { return nil }
        var previous = 0.0
        for boundary in boundaries {
            guard boundary.isFinite, boundary > previous else { return nil }
            previous = boundary
        }
        self.boundaries = boundaries
    }

    /// Zero-based index into both arrays in Summary. Classify before rounding.
    func zoneIndex(for bpm: Double) -> Int? {
        guard bpm.isFinite, bpm > 0 else { return nil }
        return boundaries.firstIndex { bpm < $0 } ?? boundaries.count
    }

    struct Sample {
        let time: Date
        let bpm: Double
        // Leave nil for point readings. Only supply an end for verified coverage
        // in one zone. Neither the next timestamp nor an aggregate implies this.
        var coveredUntil: Date?
    }

    struct Summary {
        let samplesByZone: [Int]
        let secondsByZone: [TimeInterval]
        let gaps: [DateInterval]
    }

    /// Use deduplicated samples from one source and half-open active intervals.
    /// Reject overlapping coverage instead of assigning the same time twice.
    func summary(samples: [Sample], during intervals: [DateInterval]) -> Summary? {
        guard intervals.allSatisfy({
            $0.start.timeIntervalSinceReferenceDate.isFinite && $0.end.timeIntervalSinceReferenceDate.isFinite
                && $0.duration.isFinite && $0.duration > 0
        }) else { return nil }
        let active = intervals.sorted { $0.start < $1.start }
        guard zip(active, active.dropFirst()).allSatisfy({ $0.end <= $1.start }) else { return nil }

        let ordered = samples.filter { $0.time.timeIntervalSinceReferenceDate.isFinite }
            .sorted { $0.time < $1.time }
        var remaining = ordered[...]
        var counts = Array(repeating: 0, count: boundaries.count + 1)
        var seconds = Array(repeating: 0.0, count: counts.count)
        var gaps: [DateInterval] = []
        for interval in active {
            var cursor = interval.start
            while let sample = remaining.first, sample.time < interval.end {
                remaining.removeFirst()
                let end = sample.coveredUntil ?? sample.time
                guard sample.time >= interval.start, end >= sample.time, end <= interval.end,
                      let zone = zoneIndex(for: sample.bpm) else { continue }
                counts[zone] += 1
                guard end > sample.time else { continue }
                guard sample.time >= cursor else { return nil }
                if sample.time > cursor { gaps.append(DateInterval(start: cursor, end: sample.time)) }
                seconds[zone] += end.timeIntervalSince(sample.time)
                cursor = end
            }
            if cursor < interval.end { gaps.append(DateInterval(start: cursor, end: interval.end)) }
        }
        return Summary(samplesByZone: counts, secondsByZone: seconds, gaps: gaps)
    }
}

#if os(iOS) || os(watchOS)
import SwiftUI

#if TIMER_ONLY
struct HealthPanel: View {
    let unit: String
    var body: some View { Text("Timer test build · Apple Health disabled").font(.caption) }
}
struct HeartReading: View {
    let run: Session
    var body: some View { EmptyView() }
}
struct SessionPulse: View {
    let intervals: [DateInterval]
    var body: some View { EmptyView() }
}
#else
import HealthKit

struct HealthPanel: View {
    let unit: String
    @State private var rows: [String] = []
    @State private var loading = false
    private let store = HKHealthStore()

    var body: some View {
        Section("Latest Apple Health readings") {
            Button(loading ? "Reading…" : "Read Apple Health") {
                Task { await load() }
            }.disabled(loading)
            ForEach(rows, id: \.self) { Text($0).font(.footnote) }
            Text("These readings may predate your session. Wrist temperature is measured during sleep.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @MainActor private func load() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            rows = ["Apple Health is unavailable on this device."]
            return
        }
        loading = true
        defer { loading = false }
        let metrics: [(HKQuantityTypeIdentifier, String, HKUnit, String)] = [
            (.heartRate, "Heart rate", .count().unitDivided(by: .minute()), "bpm"),
            (.heartRateVariabilitySDNN, "HRV", .secondUnit(with: .milli), "ms"),
            (.vo2Max, "VO₂ max", HKUnit(from: "ml/kg*min"), "mL/kg/min"),
            (.appleSleepingWristTemperature, "Sleeping wrist", unit == "F" ? .degreeFahrenheit() : .degreeCelsius(), "°" + unit)
        ]
        do {
            let types = metrics.map { HKQuantityType($0.0) }
            try await store.requestAuthorization(toShare: [], read: Set(types))
            var values = [String]()
            for (type, metric) in zip(types, metrics) {
                let query = HKSampleQueryDescriptor(
                    predicates: [.quantitySample(type: type)],
                    sortDescriptors: [SortDescriptor(\HKQuantitySample.endDate, order: .reverse)],
                    limit: 1)
                if let sample = try? await query.result(for: store).first {
                    let value = sample.quantity.doubleValue(for: metric.2)
                    values.append("\(metric.1) · \(value.formatted(.number.precision(.fractionLength(0...1)))) \(metric.3)\n\(sample.endDate.formatted())")
                } else {
                    values.append("\(metric.1) · No reading available")
                }
            }
            rows = values
        } catch {
            rows = [error.localizedDescription]
        }
    }
}

struct HeartReading: View {
    let run: Session
    @State private var reading: String?

    var body: some View {
        Label(run.start == nil ? "Heart rate paused" : reading ?? "No recent heart rate", systemImage: "heart.fill")
            .font(.footnote)
            .task(id: run.start) {
                reading = nil
                guard let start = run.start, HKHealthStore.isHealthDataAvailable() else { return }
                let store = HKHealthStore()
                while !Task.isCancelled {
                    let since = max(start, Date().addingTimeInterval(-60))
                    let predicate = HKQuery.predicateForSamples(withStart: since, end: Date(), options: .strictStartDate)
                    let query = HKSampleQueryDescriptor(
                        predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: predicate)],
                        sortDescriptors: [SortDescriptor(\HKQuantitySample.endDate, order: .reverse)], limit: 1)
                    let sample = try? await query.result(for: store).first
                    guard !Task.isCancelled else { return }
                    reading = sample.map {
                        let bpm = $0.quantity.doubleValue(for: .count().unitDivided(by: .minute()))
                        return "\(Int(bpm.rounded())) bpm · \($0.endDate.formatted(date: .omitted, time: .standard))"
                    }
                    try? await Task.sleep(for: .seconds(10))
                }
            }
    }
}

struct SessionPulse: View {
    let intervals: [DateInterval]
    @State private var values: [Double] = []
    var body: some View {
        VStack(alignment: .leading) {
            if let peak = values.max() {
                let average = values.reduce(0, +) / Double(values.count)
                Label("Average · \(Int(average.rounded())) bpm", systemImage: "heart.fill")
                Label("Peak · \(Int(peak.rounded())) bpm", systemImage: "waveform.path.ecg")
                Text("Based on \(values.count) Apple Health samples").font(.caption)
            } else {
                Text("No session heart rate available").font(.caption)
            }
        }.task {
            guard let first = intervals.first, let last = intervals.last, HKHealthStore.isHealthDataAvailable() else { return }
            let predicate = HKQuery.predicateForSamples(withStart: first.start, end: last.end, options: [.strictStartDate, .strictEndDate])
            let query = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: predicate)],
                sortDescriptors: [])
            guard let samples = try? await query.result(for: HKHealthStore()) else { return }
            values = samples.filter { sample in
                intervals.contains { sample.startDate >= $0.start && sample.endDate <= $0.end }
            }.map { $0.quantity.doubleValue(for: .count().unitDivided(by: .minute())) }
        }
    }
}

#endif
#endif
