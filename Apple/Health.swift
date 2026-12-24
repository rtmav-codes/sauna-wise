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

    static func activeIntervals(_ intervals: [DateInterval]) -> [DateInterval]? {
        guard intervals.allSatisfy({
            $0.start.timeIntervalSinceReferenceDate.isFinite && $0.end.timeIntervalSinceReferenceDate.isFinite
                && $0.duration.isFinite && $0.duration > 0
        }) else { return nil }
        let active = intervals.sorted { $0.start < $1.start }
        guard zip(active, active.dropFirst()).allSatisfy({ $0.end <= $1.start }) else { return nil }
        return active
    }

    /// Use deduplicated samples from one source and half-open active intervals.
    /// Reject overlapping coverage instead of assigning the same time twice.
    func summary(samples: [Sample], during intervals: [DateInterval]) -> Summary? {
        guard let active = Self.activeIntervals(intervals) else { return nil }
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

/// One plain decimal per field. Keep the entered precision for range labels and editing.
struct ZoneCutoffs {
    let fields: [String]
    let zones: HeartRateZones

    init?(_ entries: [String], decimalSeparator: String = ".") {
        var fields = [String]()
        var boundaries = [Double]()
        for entry in entries {
            let value = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: decimalSeparator, with: ".")
            guard value.allSatisfy({ $0 == "." || ("0"..."9").contains($0) }),
                  let bpm = Double(value) else { return nil }
            fields.append(value)
            boundaries.append(bpm)
        }
        guard let zones = HeartRateZones(boundaries: boundaries) else { return nil }
        self.fields = fields
        self.zones = zones
    }

    func range(for index: Int) -> String {
        if index == 0 { return "Below \(fields[0]) bpm" }
        if index == fields.count { return "\(fields[index - 1]) bpm and up" }
        return "\(fields[index - 1]) to <\(fields[index]) bpm"
    }
}

enum WeightUnit: String, CaseIterable {
    case lb, kg

    private static let poundsPerKilogram = 1 / 0.45359237

    func kilograms(_ value: Double) -> Double {
        self == .lb ? value / Self.poundsPerKilogram : value
    }

    func displayValue(_ kilograms: Double) -> Double {
        self == .lb ? kilograms * Self.poundsPerKilogram : kilograms
    }
}

/// A profile estimate for displaying zones, not medical advice.
struct AgeWeightZones: Equatable {
    private static let ages = 13...110
    private static let weights = 30.0...300.0
    let age: Int
    let weightKg: Double

    init?(age: Int, weightKg: Double) {
        guard Self.ages.contains(age), Self.weights.contains(weightKg) else { return nil }
        self.age = age
        self.weightKg = weightKg
    }

    static func parseAge(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.allSatisfy(\.isNumber), let age = Int(value), ages.contains(age) else { return nil }
        return age
    }

    static func parseWeight(_ text: String, unit: WeightUnit, decimalSeparator: String = ".") -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: decimalSeparator, with: ".")
        guard value.allSatisfy({ $0 == "." || $0.isNumber }), let weight = Double(value) else { return nil }
        let kg = unit.kilograms(weight)
        return weights.contains(kg) ? kg : nil
    }

    // Without height we can't compute BMI. This separate heuristic adjusts
    // the age estimate by -0.05 bpm per kg above 70 kg, capped at ±5 bpm.
    static func weightAdjustment(_ weightKg: Double) -> Double {
        min(5, max(-5, -0.05 * (weightKg - 70)))
    }

    var maxHR: Double {
        // Tanaka's age formula plus the bounded weight adjustment.
        208 - 0.7 * Double(age) + Self.weightAdjustment(weightKg)
    }

    var cutoffs: ZoneCutoffs {
        // Round only the final boundaries. With maxHR ≥ 126 bpm, these
        // four boundaries are always positive and strictly increasing.
        let maximum = maxHR
        let fields = [60, 70, 80, 90].map { String(Int((maximum * Double($0) / 100).rounded())) }
        return ZoneCutoffs(fields)!
    }
}

extension AgeWeightZones {
    static func load(account: String, defaults: UserDefaults = .standard) -> Self? {
        guard let age = defaults.object(forKey: "age" + account) as? Int,
              let kg = defaults.object(forKey: "weightKg" + account) as? Double else { return nil }
        return Self(age: age, weightKg: kg)
    }

    static func displayUnit(account: String, defaults: UserDefaults = .standard) -> WeightUnit {
        WeightUnit(rawValue: defaults.string(forKey: "weightUnit" + account) ?? "") ?? .lb
    }

    func save(account: String, unit: WeightUnit, defaults: UserDefaults = .standard) {
        defaults.set(age, forKey: "age" + account)
        defaults.set(weightKg, forKey: "weightKg" + account)
        defaults.set(unit.rawValue, forKey: "weightUnit" + account)
    }

    @discardableResult
    func completeOnboarding(account: String, weightUnit: WeightUnit, temperature: String,
                            favorite: Mode, goal: Int, defaults: UserDefaults = .standard) -> Bool {
        guard ["F", "C"].contains(temperature), (1...30).contains(goal) else { return false }
        save(account: account, unit: weightUnit, defaults: defaults)
        defaults.set(temperature, forKey: "unit" + account)
        defaults.set(favorite.rawValue, forKey: "favorite" + account)
        defaults.set(goal, forKey: "goal" + account)
        defaults.set(true, forKey: "onboarded" + account)
        return true
    }
}

/// Welcome supplies "" for the device guest and a UUID for a signed-in profile.
/// A missing or invalid identity must never fall back to the guest file.
struct ZoneFile {
    private let url: URL

    init?(account: String?, directory: URL) {
        guard let account else { return nil }
        let name: String
        if account.isEmpty {
            name = "guest"
        } else if let id = UUID(uuidString: account) {
            name = id.uuidString
        } else {
            return nil
        }
        url = directory.appendingPathComponent("HeartRateZones-v1").appendingPathComponent(name + ".json")
    }

    func load() throws -> ZoneCutoffs? {
        do {
            let entries = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
            guard let saved = ZoneCutoffs(entries) else { throw CocoaError(.fileReadCorruptFile) }
            return saved
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func save(_ cutoffs: ZoneCutoffs?) throws {
        guard let cutoffs else {
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { }
            return
        }
        var folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options: Data.WritingOptions = .atomic
        #if os(iOS) || os(watchOS)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        options.insert(.completeFileProtection)
        #endif
        try JSONEncoder().encode(cutoffs.fields).write(to: url, options: options)
    }
}

/// A single HealthKit quantity, converted to bpm. The end checks containment
/// and freshness only. Even a nonzero span never establishes zone coverage.
struct PulseReading {
    let id: UUID
    let sourceID: String
    let sourceName: String
    let start: Date
    let end: Date
    let bpm: Double

    init?(id: UUID, sourceID: String, sourceName: String, start: Date, end: Date,
          bpm: Double, count: Int, userEntered: Bool) {
        guard count == 1, !userEntered, !sourceID.isEmpty, bpm.isFinite, bpm > 0,
              start.timeIntervalSinceReferenceDate.isFinite, end.timeIntervalSinceReferenceDate.isFinite,
              start <= end else { return nil }
        self.id = id
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.start = start
        self.end = end
        self.bpm = bpm
    }

    static let freshness: TimeInterval = 60

    // Normally a tenth is enough on the dial. Preserve precision if rounding
    // would place the displayed rate on the other side of a saved boundary.
    static func dialValue(_ bpm: Double, cutoffs: ZoneCutoffs?) -> Double {
        let rounded = (bpm * 10).rounded() / 10
        guard rounded > 0, rounded.isFinite else { return bpm }
        if let zones = cutoffs?.zones, zones.zoneIndex(for: rounded) != zones.zoneIndex(for: bpm) {
            return bpm
        }
        return rounded
    }

    static func dialLabel(_ bpm: Double, cutoffs: ZoneCutoffs?) -> String {
        displayBPM(dialValue(bpm, cutoffs: cutoffs), cutoffs: cutoffs)
    }

    // A compact label must agree with the zone computed from the raw sample.
    // If two decimals would cross a cutoff, show the exact bound instead.
    static func displayBPM(_ bpm: Double, cutoffs: ZoneCutoffs?, locale: Locale = .autoupdatingCurrent) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2)).locale(locale)
        let text = bpm.formatted(format)
        guard let cutoffs, let zone = cutoffs.zones.zoneIndex(for: bpm),
              let displayed = try? Double(text, format: format) else { return text }
        if zone < cutoffs.fields.count, displayed >= cutoffs.zones.boundaries[zone] {
            return "<\(cutoffs.fields[zone])"
        }
        if zone > 0, displayed < cutoffs.zones.boundaries[zone - 1] {
            return "≥\(cutoffs.fields[zone - 1])"
        }
        return text
    }

    func isFresh(since resumed: Date?, now: Date) -> Bool {
        guard let resumed else { return false }
        return start >= resumed && end <= now && now.timeIntervalSince(start) < Self.freshness
    }

    static func latest(in readings: [Self], since resumed: Date?, now: Date) -> Self? {
        readings.lazy.filter { $0.isFresh(since: resumed, now: now) }.max {
            $0.end == $1.end ? $0.id.uuidString > $1.id.uuidString : $0.end < $1.end
        }
    }
}

struct PulseReport {
    let sourceName: String
    let samples: [HeartRateZones.Sample]
    let intervals: [DateInterval]
    let average: Double
    let peak: Double

    init?(readings: [PulseReading], during intervals: [DateInterval]) {
        guard let active = HeartRateZones.activeIntervals(intervals), !active.isEmpty else { return nil }
        var remaining = active[...]
        var seen = Set<UUID>()
        var sources = [String: [PulseReading]]()
        // Keep one reading per source and instant, independent of query order.
        let ordered = readings.sorted {
            $0.start == $1.start ? $0.id.uuidString < $1.id.uuidString : $0.start < $1.start
        }
        for reading in ordered {
            while let interval = remaining.first, interval.end <= reading.start { remaining.removeFirst() }
            guard let interval = remaining.first else { break }
            guard reading.start >= interval.start, reading.end < interval.end,
                  seen.insert(reading.id).inserted,
                  sources[reading.sourceID]?.last?.start != reading.start else { continue }
            sources[reading.sourceID, default: []].append(reading)
        }
        // Prefer the source with the most usable readings. Break ties by stable ID.
        guard let selected = sources.max(by: {
            $0.value.count == $1.value.count ? $0.key > $1.key : $0.value.count < $1.value.count
        })?.value, let first = selected.first else { return nil }
        sourceName = first.sourceName
        self.intervals = active
        samples = selected.map { .init(time: $0.start, bpm: $0.bpm) }
        var mean = 0.0
        var high = 0.0
        for (index, reading) in selected.enumerated() {
            mean += (reading.bpm - mean) / Double(index + 1)
            high = max(high, reading.bpm)
        }
        average = mean
        peak = high
    }

    func counts(for cutoffs: ZoneCutoffs) -> [Int]? {
        cutoffs.zones.summary(samples: samples, during: intervals)?.samplesByZone
    }

    // Only the zone editor uses this fixture. No timer, HealthKit or journal input.
    static let syntheticPreview: PulseReport? = {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let values: [Double] = [72, 84, 90, 108, 114, 108, 96, 84]
        let readings = values.enumerated().compactMap { index, value in
            let time = start.addingTimeInterval(Double(index))
            return PulseReading(id: UUID(), sourceID: "preview", sourceName: "Synthetic",
                                start: time, end: time, bpm: value, count: 1, userEntered: false)
        }
        return PulseReport(readings: readings, during: [.init(start: start, duration: Double(values.count))])
    }()
}

#if os(iOS) || os(watchOS)
import SwiftUI

#if TIMER_ONLY
struct HealthPanel: View {
    let unit: String
    var body: some View {
        Text("Timer test build · Apple Health disabled").font(.caption)
            #if os(watchOS)
            .foregroundStyle(.secondary)
            .watchCard()
            .watchRow()
            #endif
    }
}
struct HeartReading: View {
    let run: Session
    let reading: PulseReading?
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
    @EnvironmentObject private var settings: PulseSettings
    @State private var rows: [String] = []
    @State private var loading = false

    var body: some View {
        Section("Latest Apple Health readings") {
            Button(loading || settings.requestingHealth ? "Reading…" : "Read Apple Health") {
                guard HKHealthStore.isHealthDataAvailable() else {
                    rows = ["Apple Health is unavailable on this device."]
                    return
                }
                let types = Set(metrics.map { HKQuantityType($0.0) })
                settings.requestHealth(includingMetrics: true) {
                    try await HKHealthStore().requestAuthorization(toShare: [], read: types)
                }
            }
            .disabled(loading || settings.requestingHealth)
            #if os(iOS)
            .buttonStyle(SWPrimaryButtonStyle())
            .padding(.vertical, 4)
            #else
            .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: .watchHeat))
            .watchRow()
            #endif
            .task(id: settings.metricsRequestID) {
                if settings.metricsRequestID != nil { await load() }
            }
            if settings.healthRequestFailed {
                Text("Couldn’t request Apple Health. Try again.").font(.caption)
            }
            ForEach(rows, id: \.self) { row in
                Text(row).font(.footnote).privacySensitive()
                    #if os(iOS)
                    .monospacedDigit().lineSpacing(3).padding(.vertical, 4)
                    #else
                    .fontWeight(.semibold).monospacedDigit()
                    .lineSpacing(3)
                    .watchCard()
                    .watchRow()
                    #endif
            }
            Text("Also use available heart readings for timers and recaps on this device.")
                .font(.caption)
                #if os(iOS)
                .foregroundStyle(.secondary)
                #endif
            Text("These readings may predate your session. Wrist temperature is measured during sleep.")
                .font(.caption).foregroundStyle(.secondary)
        }
        #if os(iOS)
        .listRowBackground(Color.swSurface)
        #else
        .listRowBackground(Color.watchSurface)
        #endif
    }

    private var metrics: [(HKQuantityTypeIdentifier, String, HKUnit, String)] {
        [
            (.heartRate, "Heart rate", .count().unitDivided(by: .minute()), "bpm"),
            (.heartRateVariabilitySDNN, "HRV", .secondUnit(with: .milli), "ms"),
            (.vo2Max, "VO₂ max", HKUnit(from: "ml/kg*min"), "mL/kg/min"),
            (.appleSleepingWristTemperature, "Sleeping wrist", unit == "F" ? .degreeFahrenheit() : .degreeCelsius(), "°" + unit)
        ]
    }

    @MainActor private func load() async {
        loading = true
        defer { loading = false }
        let store = HKHealthStore()
        var values = [String]()
        for metric in metrics {
            guard !Task.isCancelled else { return }
            let query = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: HKQuantityType(metric.0))],
                sortDescriptors: [SortDescriptor(\HKQuantitySample.endDate, order: .reverse)],
                limit: 1)
            if let sample = try? await query.result(for: store).first {
                let value = sample.quantity.doubleValue(for: metric.2)
                let text = metric.0 == .heartRate ? PulseReading.displayBPM(value, cutoffs: settings.cutoffs)
                    : value.formatted(.number.precision(.fractionLength(0...1)))
                values.append("\(metric.1) · \(text) \(metric.3)\n\(sample.endDate.formatted())")
            } else {
                values.append("\(metric.1) · No reading available")
            }
        }
        if !Task.isCancelled { rows = values }
    }
}

// HealthKit authorization is app-wide. Require a request in this dashboard,
// even when another profile already completed the system prompt.
struct PulseAccess<Content: View>: View {
    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.scenePhase) private var phase
    var compact = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        if !HKHealthStore.isHealthDataAvailable() {
            Text("Apple Health unavailable").font(.caption)
        } else if !settings.requestedHealth {
            let prompt = compact && settings.healthRequestFailed ? "Try again" : "Read heart rate"
            Button(settings.requestingHealth ? "Requesting…" : prompt) {
                settings.requestHealth {
                    #if os(watchOS)
                    if WatchWorkout.shared.isTracking {
                        try await WatchWorkout.shared.requestAccess()
                        return
                    }
                    #endif
                    try await HKHealthStore().requestAuthorization(toShare: [], read: [HKQuantityType(.heartRate)])
                }
            }
            .disabled(settings.requestingHealth)
            if !compact {
                Text(settings.healthRequestFailed ? "Couldn’t request Apple Health. Try again." :
                        "Use this device’s Apple Health readings for timers and recaps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else if phase == .active {
            content().privacySensitive()
        }
    }
}

// Completed intervals are bounded on both sides. Only a running Watch
// session also listens for new samples after the most recent resume.
func heartRatePredicate(in intervals: [DateInterval], since start: Date? = nil) -> HKSamplePredicate<HKQuantitySample> {
    var windows = intervals.map {
        HKQuery.predicateForSamples(withStart: $0.start, end: $0.end, options: [.strictStartDate, .strictEndDate])
    }
    if let start {
        windows.append(HKQuery.predicateForSamples(withStart: start, end: nil, options: .strictStartDate))
    }
    let predicate = NSCompoundPredicate(orPredicateWithSubpredicates: windows)
    return .quantitySample(type: HKQuantityType(.heartRate), predicate: predicate)
}

extension PulseReading {
    init?(_ sample: HKQuantitySample) {
        let unit = HKUnit.count().unitDivided(by: .minute())
        let source = sample.sourceRevision.source
        let sourceID = source.bundleIdentifier + "/" + (sample.device?.localIdentifier ?? "")
        self.init(id: sample.uuid, sourceID: sourceID, sourceName: source.name,
                  start: sample.startDate, end: sample.endDate,
                  bpm: sample.quantity.doubleValue(for: unit), count: sample.count,
                  userEntered: sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool == true)
    }
}

private func heartReadings(in intervals: [DateInterval], store: HKHealthStore) async -> [PulseReading] {
    let query = HKSampleQueryDescriptor(predicates: [heartRatePredicate(in: intervals)], sortDescriptors: [])
    guard let samples = try? await query.result(for: store), !Task.isCancelled else { return [] }
    return samples.compactMap(PulseReading.init)
}

struct HeartReading: View {
    let run: Session
    let reading: PulseReading?
    #if os(watchOS)
    @ObservedObject private var workout = WatchWorkout.shared
    #endif

    var body: some View {
        if let start = run.start {
            PulseAccess { ActivePulse(start: start, reading: reading) }
            #if os(watchOS)
            if let status = workout.status {
                Text(status).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            #endif
        } else {
            Label("Heart rate paused", systemImage: "heart.fill").font(.footnote)
        }
    }
}

private struct ActivePulse: View {
    let start: Date
    let reading: PulseReading?
    @EnvironmentObject private var settings: PulseSettings

    var body: some View {
        // Expire the label between polls, including while a query is pending.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading) {
                if let reading, reading.isFresh(since: start, now: context.date) {
                    Label("\(PulseReading.displayBPM(reading.bpm, cutoffs: settings.cutoffs)) bpm", systemImage: "heart.fill")
                        #if os(iOS)
                        .font(.title3.bold().monospacedDigit()).foregroundStyle(Color.swHeat)
                        #endif
                    if let cutoffs = settings.cutoffs {
                        ZoneReadout(cutoffs: cutoffs, bpm: reading.bpm)
                    }
                    Text("\(reading.sourceName) · \(reading.end.formatted(date: .omitted, time: .standard))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("No recent heart rate", systemImage: "heart.fill")
                }
            }
            .font(.footnote)
        }
    }
}

struct SessionPulse: View {
    let intervals: [DateInterval]

    var body: some View {
        if let active = HeartRateZones.activeIntervals(intervals), !active.isEmpty {
            PulseAccess { CompletedPulse(intervals: active).id(active) }
        } else {
            Text("No active intervals for heart rate").font(.caption)
        }
    }
}

private struct CompletedPulse: View {
    let intervals: [DateInterval]
    @EnvironmentObject private var settings: PulseSettings
    @State private var report: PulseReport?
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if loading {
                Text("Reading Apple Health…").font(.caption)
            } else if let report {
                #if os(watchOS)
                Label("Heart rate · BPM", systemImage: "heart.fill")
                    .font(.footnote.bold())
                    .foregroundStyle(Color.watchHeat)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { metrics(report) }
                    VStack(alignment: .leading, spacing: 6) { metrics(report) }
                }
                #else
                Label("Average · \(PulseReading.displayBPM(report.average, cutoffs: settings.cutoffs)) bpm", systemImage: "heart.fill")
                Label("Peak · \(PulseReading.displayBPM(report.peak, cutoffs: settings.cutoffs)) bpm", systemImage: "waveform.path.ecg")
                #endif
                Text("Individual readings from \(report.sourceName) · \(report.samples.count)").font(.caption)
                    #if os(watchOS)
                    .monospacedDigit().foregroundStyle(.secondary)
                    #endif
                if let cutoffs = settings.cutoffs, let counts = report.counts(for: cutoffs) {
                    #if os(watchOS)
                    Divider()
                    #endif
                    ZoneDistribution(cutoffs: cutoffs, counts: counts, title: "Readings by zone")
                }
            } else {
                Text("No individual heart readings available for this session.").font(.caption)
            }
        }
        #if os(iOS)
        .font(.headline.monospacedDigit())
        .padding(.vertical, 4)
        #endif
        .task {
            loading = true
            let readings = await heartReadings(in: intervals, store: HKHealthStore())
            guard !Task.isCancelled else { return }
            report = PulseReport(readings: readings, during: intervals)
            loading = false
        }
    }

    #if os(watchOS)
    @ViewBuilder private func metrics(_ report: PulseReport) -> some View {
        metric("AVG", label: "Average", bpm: report.average)
        metric("MAX", label: "Peak", bpm: report.peak)
    }

    private func metric(_ title: String, label: String, bpm: Double) -> some View {
        let value = PulseReading.displayBPM(bpm, cutoffs: settings.cutoffs)
        return VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2.bold()).foregroundStyle(.secondary)
            Text(value).font(.title2.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) · \(value) bpm")
    }
    #endif
}

#endif

// The phone timer only needs the latest reading. Watch pages share WatchPulseReader.
struct SessionPulseReader<Content: View>: View {
    let run: Session
    @ViewBuilder let content: (PulseReading?) -> Content
    #if !TIMER_ONLY
    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.scenePhase) private var phase
    @State private var reading: PulseReading?
    #endif

    var body: some View {
        #if TIMER_ONLY
        content(nil)
        #else
        let active = phase == .active && settings.requestedHealth
        let start = active ? run.start : nil
        content(start == nil ? nil : reading)
            .task(id: start) {
                reading = nil
                guard let start, HKHealthStore.isHealthDataAvailable() else { return }
                let store = HKHealthStore()
                while !Task.isCancelled {
                    let now = Date()
                    let since = max(start, now.addingTimeInterval(-PulseReading.freshness))
                    if since < now {
                        let readings = await heartReadings(in: [.init(start: since, end: now)], store: store)
                        guard !Task.isCancelled else { return }
                        reading = PulseReading.latest(in: readings, since: start, now: Date())
                    }
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        #endif
    }
}
#endif
