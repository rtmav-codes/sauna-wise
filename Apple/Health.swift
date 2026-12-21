import HealthKit
import SwiftUI

struct HealthPanel: View {
    @AppStorage("unit") private var unit = ""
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
