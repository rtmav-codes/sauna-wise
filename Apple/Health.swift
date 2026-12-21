#if TIMER_ONLY
import SwiftUI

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
import SwiftUI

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
