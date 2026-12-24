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
    let sourceID: String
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
        sourceID = first.sourceID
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

#if os(iOS) || os(macOS)
struct PostWorkoutContext {
    enum WorkoutType: String, CaseIterable {
        case traditionalStrengthTraining = "traditional_strength"
        case functionalStrengthTraining = "functional_strength"
        case coreTraining = "core"
        case highIntensityIntervalTraining = "hiit"

        var label: String {
            switch self {
            case .traditionalStrengthTraining: return "Strength training"
            case .functionalStrengthTraining: return "Functional strength training"
            case .coreTraining: return "Core training"
            case .highIntensityIntervalTraining: return "HIIT"
            }
        }
    }

    let workoutType: WorkoutType
    let minutesSinceWorkout: Int
    let triggersHypertrophyAlert: Bool

    init?(workoutType: WorkoutType, workoutEnd: Date, sessionStart: Date, mode: Mode) {
        let gap = sessionStart.timeIntervalSince(workoutEnd)
        guard (0...14_400).contains(gap) else { return nil }
        self.workoutType = workoutType
        minutesSinceWorkout = Int(gap / 60)
        triggersHypertrophyAlert = mode == .ice || mode == .contrast
    }
}

struct HeartRateRecovery {
    let peakBPM: Int
    let tenMinuteBPM, tenMinuteSeconds: Int?
    let thirtyMinuteBPM, thirtyMinuteSeconds: Int?
    let restingBPM: Int?

    // A rise is a negative drop. Never convert it to a positive recovery.
    var dropBPM: Int? { (thirtyMinuteBPM ?? tenMinuteBPM).map { peakBPM - $0 } }
    var dropPercent: Double? { dropBPM.map { 100 * Double($0) / Double(peakBPM) } }
    var towardBaseline: Bool? {
        guard let restingBPM, let last = thirtyMinuteBPM ?? tenMinuteBPM else { return nil }
        return abs(last - restingBPM) < abs(peakBPM - restingBPM)
    }

    init?(peak: Double, cooldown: [RecapPulse.Point], restingBPM: Double?) {
        // Compare disjoint windows around each target. A sparse reading can
        // never represent both checkpoints or masquerade as an exact reading.
        guard (20...250).contains(peak) else { return nil }
        let valid = cooldown.filter { (20...250).contains($0.bpm) }
        let ten = valid.filter { (300..<1200).contains($0.elapsed) }
            .min { abs($0.elapsed - 600) < abs($1.elapsed - 600) }
        let thirty = valid.filter { (1200...1800).contains($0.elapsed) }.max { $0.elapsed < $1.elapsed }
        guard ten != nil || thirty != nil else { return nil }
        peakBPM = Int(peak.rounded())
        tenMinuteBPM = ten.map { Int($0.bpm.rounded()) }
        tenMinuteSeconds = ten.map { Int($0.elapsed) }
        thirtyMinuteBPM = thirty.map { Int($0.bpm.rounded()) }
        thirtyMinuteSeconds = thirty.map { Int($0.elapsed) }
        self.restingBPM = restingBPM.flatMap { (20...250).contains($0) ? Int($0.rounded()) : nil }
    }
}

typealias HealthValue = (time: Date, value: Double)

private func mean(_ values: [Double]) -> Double? {
    values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
}

// Average by day first, so nights with more frequent measurements don't
// dominate a comparison. A missing night is never treated as zero.
private func dailyValues(_ samples: [HealthValue], calendar: Calendar) -> [Date: Double] {
    Dictionary(grouping: samples.filter { $0.value.isFinite }) { calendar.startOfDay(for: $0.time) }
        .compactMapValues { mean($0.map(\.value)) }
}

func sleepingSkinDeltaC(_ samples: [HealthValue], before date: Date, calendar: Calendar = .current) -> Double? {
    let available = samples.filter { $0.time <= date && $0.value.isFinite }
    guard let latest = available.max(by: { $0.time < $1.time }),
          date.timeIntervalSince(latest.time) <= 36 * 3600 else { return nil }
    let day = calendar.startOfDay(for: latest.time)
    guard let start = calendar.date(byAdding: .day, value: -14, to: day) else { return nil }
    let nights = dailyValues(available.filter { $0.time >= start }, calendar: calendar)
    let previous = nights.filter { $0.key < day }
    guard previous.count >= 5, let value = nights[day], let baseline = mean(Array(previous.values)),
          abs(value - baseline) <= 10 else { return nil }
    return value - baseline
}

struct ThermalAdaptation {
    enum Association { case recovery, fatigue, mixed }

    struct Trend {
        let recent, prior: Double
        var delta: Double { recent - prior }

        init(recent: Double, prior: Double) {
            self.recent = recent
            self.prior = prior
        }

        init?(days: [Date: Double], start: Date, split: Date, today: Date) {
            let last = days.filter { $0.key >= split && $0.key <= today }
            let earlier = days.filter { $0.key >= start && $0.key < split }
            guard last.count >= 3, earlier.count >= 3,
                  let recent = mean(Array(last.values)), let prior = mean(Array(earlier.values)) else { return nil }
            self.init(recent: recent, prior: prior)
        }
    }

    let overnightHRV, restingHR, sleepHours, sleepContinuity: Trend?
    let weeklyMinutes: Trend
    let association: Association?

    // The sign of covariance gives the direction of a weekly relationship.
    // Require paired measurements in at least three weeks. With four weeks
    // at most, showing a numerical coefficient would imply false precision.
    private static func association(dose: [Double], hrv: [[Double]], resting: [[Double]]) -> Association? {
        let weeks = dose.indices.filter { hrv[$0].count >= 3 && resting[$0].count >= 3 }
        let minutes = weeks.map { dose[$0] }
        guard weeks.count >= 3, Set(minutes).count > 1, let average = mean(minutes) else { return nil }
        func covariance(_ values: [[Double]]) -> Double {
            let weekly = weeks.compactMap { mean(values[$0]) }
            guard let center = mean(weekly) else { return 0 }
            return zip(minutes, weekly).reduce(0) { $0 + ($1.0 - average) * ($1.1 - center) }
        }
        let variability = covariance(hrv), pulse = covariance(resting)
        if variability > 0 && pulse < 0 { return .recovery }
        if variability < 0 && pulse > 0 { return .fatigue }
        return .mixed
    }

    // Sleep stages, summaries and different devices can overlap. Count
    // each instant once and assign both sides of midnight to one night.
    private static func merged(_ intervals: [DateInterval]) -> [DateInterval] {
        var result: [DateInterval] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) where interval.duration > 0 {
            if let last = result.last, last.end >= interval.start {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                result.append(interval)
            }
        }
        return result
    }

    init(history: [Session], hrv: [HealthValue], resting: [HealthValue], asleep: [DateInterval],
         awake: [DateInterval], now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -27, to: today)!
        let split = calendar.date(byAdding: .day, value: -6, to: today)!
        func trend(_ values: [Date: Double]) -> Trend? {
            Trend(days: values, start: start, split: split, today: today)
        }
        func night(_ time: Date) -> Date {
            let day = calendar.startOfDay(for: time)
            return calendar.component(.hour, from: time) < 12 ? day : calendar.date(byAdding: .day, value: 1, to: day)!
        }
        let sleep = Self.merged(asleep.filter { $0.end <= now })
        let nights = Dictionary(grouping: sleep) { night($0.start) }
        let hours = nights.mapValues { $0.reduce(0) { $0 + $1.duration } / 3600 }
        sleepHours = trend(hours)
        let waking = Dictionary(grouping: Self.merged(awake.filter { $0.end <= now })) { night($0.start) }
        var continuity: [Date: Double] = [:]
        for (day, intervals) in nights {
            guard let gaps = waking[day], let duration = hours[day] else { continue }
            let combined = Self.merged(intervals + gaps).reduce(0) { $0 + $1.duration } / 3600
            if combined > duration { continuity[day] = 100 * duration / combined }
        }
        sleepContinuity = trend(continuity)
        // An overnight HRV comparison requires an actual asleep interval.
        // Daytime readings and in-bed or awake samples cannot stand in for it.
        var nightValues: [Date: [Double]] = [:]
        var remaining = sleep[...]
        for sample in hrv.sorted(by: { $0.time < $1.time }) where sample.value.isFinite && sample.value > 0 {
            while let first = remaining.first, first.end <= sample.time { remaining.removeFirst() }
            let hour = calendar.component(.hour, from: sample.time)
            guard let interval = remaining.first, interval.start <= sample.time, hour >= 18 || hour < 12 else { continue }
            nightValues[night(interval.start), default: []].append(sample.value)
        }
        let variability = nightValues.compactMapValues(mean)
        let pulse = dailyValues(resting.filter {
            $0.time <= now && (20...250).contains($0.value)
        }, calendar: calendar)
        overnightHRV = trend(variability)
        restingHR = trend(pulse)
        func week(_ date: Date) -> Int {
            (calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0) / 7
        }
        func byWeek(_ values: [Date: Double]) -> [[Double]] {
            var weeks = Array(repeating: [Double](), count: 4)
            for (date, value) in values where date >= start && date <= today {
                weeks[week(date)].append(value)
            }
            return weeks
        }
        var minutes = Array(repeating: 0.0, count: 4)
        for session in history where session.date >= start && session.date <= now
            && session.start == nil && (0...86_400).contains(session.saved) {
            minutes[week(session.date)] += session.saved / 60
        }
        weeklyMinutes = Trend(recent: minutes[0], prior: minutes.dropFirst().reduce(0, +) / 3)
        association = Self.association(dose: minutes, hrv: byWeek(variability), resting: byWeek(pulse))
    }

    var interpretation: String {
        switch association {
        case .recovery:
            return "Weeks with more logged exposure tended to have higher overnight HRV and lower resting HR. Check whether you also felt more rested."
        case .fatigue:
            return "Weeks with more logged exposure tended to have lower overnight HRV and higher resting HR. Compare with sleep and soreness for signs of accumulating fatigue."
        case .mixed:
            return "Recovery signals varied across weeks. Compare sleep and next-day check-ins before drawing conclusions."
        case nil:
            return "Compare recovery as you log different doses and collect readings over at least three weeks."
        }
    }
}

// The wire format deliberately omits sample IDs, absolute dates, devices,
// profile measurements and the full-resolution trace.
struct SummaryHeartRate: Encodable, Hashable, Sendable {
    let sampleCount, entryBPM, lowBPM, averageBPM, peakBPM, endBPM: Int
    let series: [[Int]]
    let zoneCutoffs: [Double]?
    let zoneSeconds: [Int]?
    let recoveryBPM, recoverySeconds: Int?
    let recentAverageBPM, recentPeakBPM, recentCount: Int?
}

struct RecapPulse {
    struct Point {
        let elapsed: TimeInterval
        let bpm: Double
        let connectsToPrevious: Bool
    }

    static let empty = RecapPulse()
    private(set) var points: [Point] = []
    private(set) var duration: TimeInterval = 0
    private(set) var cutoffs: ZoneCutoffs?
    private(set) var heartRate: SummaryHeartRate?
    private(set) var zoneSeconds: [Int]?
    private(set) var average: Double = 0
    private(set) var cooldown: [Point] = []
    private(set) var recovery: HeartRateRecovery?
    private(set) var postWorkout: PostWorkoutContext?
    private(set) var respiratoryRate: Double?
    private(set) var respiratoryWindowLabel: String?
    private(set) var skinTemperatureDeltaC: Double?

    private init() {}

    // Older manual sessions have no recorded windows. Never substitute the time
    // someone entered a journal entry for an actual measurement interval.
    static func windows(_ record: Session) -> [DateInterval]? {
        guard record.start == nil, (0...86_400).contains(record.saved), let intervals = record.intervals,
              let windows = HeartRateZones.activeIntervals(intervals), !windows.isEmpty,
              windows.reduce(0, { $0 + $1.duration }) <= record.saved + 0.001 else { return nil }
        return windows
    }

    static func recentWindows(for record: Session, history: [Session]) -> [[DateInterval]] {
        history.filter { $0.mode == record.mode && $0.id != record.id && $0.date < record.date }
            .sorted { $0.date > $1.date }
            .compactMap(windows)
            .filter { ($0.last?.end ?? .distantFuture) <= record.date }
            .prefix(5).map { $0 }
    }

    init(record: Session, readings: [PulseReading], cutoffs: ZoneCutoffs?, recent: [PulseReport] = [],
         restingBPM: Double? = nil, postWorkout: PostWorkoutContext? = nil,
         respiration: [HealthValue] = [], skinTemperatureDeltaC: Double? = nil) {
        guard let active = Self.windows(record) else { return }
        self.postWorkout = postWorkout
        self.skinTemperatureDeltaC = skinTemperatureDeltaC
        let breaths = respiration.filter { (1...100).contains($0.value) }
        let during = breaths.filter { sample in
            active.contains { $0.start <= sample.time && sample.time < $0.end }
        }
        let nearby = breaths.filter {
            (-120..<0).contains($0.time.timeIntervalSince(active[0].start))
                || (0...120).contains($0.time.timeIntervalSince(active[active.count - 1].end))
        }
        let selected = during.isEmpty ? nearby : during
        if !selected.isEmpty {
            respiratoryRate = selected.reduce(0) { $0 + $1.value } / Double(selected.count)
            respiratoryWindowLabel = during.isEmpty ? "Within 2 min of the session" : "During exposure"
        }
        let valid = readings.filter { (20...250).contains($0.bpm) }
        guard let report = PulseReport(readings: valid, during: active),
              report.samples.count <= 100_000 else { return }
        duration = record.saved
        average = report.average
        self.cutoffs = cutoffs
        var remaining = report.samples[...]
        // Only elapsed timer time belongs on the x axis. A legacy timer can
        // include an initial stretch of saved time without interval metadata.
        var offset = max(0, duration - active.reduce(0) { $0 + $1.duration })
        for interval in active {
            var previous: Date?
            while let sample = remaining.first, sample.time < interval.end {
                remaining.removeFirst()
                let elapsed = offset + sample.time.timeIntervalSince(interval.start)
                let connected = previous.map { sample.time.timeIntervalSince($0) <= 15 } ?? false
                points.append(Point(elapsed: min(duration, elapsed), bpm: sample.bpm, connectsToPrevious: connected))
                previous = sample.time
            }
            offset += interval.duration
        }
        guard let first = points.first, let last = points.last, let final = active.last,
              let measuredAt = report.samples.last?.time,
              let low = points.map(\.bpm).min() else { return }
        if let cutoffs { zoneSeconds = estimatedSeconds(in: cutoffs.zones) }
        let boundaries = cutoffs?.zones.boundaries
        let includeZones = (boundaries?.count ?? 0) <= 9 && (boundaries?.last ?? 0) <= 300
        // Compare with the same sensor near one minute after finish. A stale
        // final reading cannot establish an end-to-recovery change.
        let end = final.end
        // Keep the post-session trace independent from averages, zones and
        // the bounded series uploaded to the summary service.
        let after = valid.filter {
            $0.sourceID == report.sourceID && $0.start > end && $0.end.timeIntervalSince(end) <= 1800
        }.sorted {
            $0.start == $1.start ? $0.id.uuidString < $1.id.uuidString : $0.start < $1.start
        }
        var seen = Set<UUID>()
        for reading in after where seen.insert(reading.id).inserted {
            let seconds = reading.start.timeIntervalSince(end)
            guard cooldown.last?.elapsed != seconds else { continue }
            let connected = cooldown.last.map { seconds - $0.elapsed <= 15 } ?? false
            cooldown.append(Point(elapsed: seconds, bpm: reading.bpm, connectsToPrevious: connected))
        }
        self.recovery = HeartRateRecovery(peak: report.peak, cooldown: cooldown, restingBPM: restingBPM)
        let recentEnd = measuredAt >= final.start && end.timeIntervalSince(measuredAt) <= 15
        let recovery = recentEnd ? valid.filter {
            $0.sourceID == report.sourceID && $0.start.timeIntervalSince(end) >= 1 && $0.end.timeIntervalSince(end) <= 180
        }.min {
            let lhs = abs($0.start.timeIntervalSince(end) - 60)
            let rhs = abs($1.start.timeIntervalSince(end) - 60)
            return lhs == rhs ? $0.id.uuidString < $1.id.uuidString : lhs < rhs
        } : nil
        let prior = recent.prefix(5)
        func mean(_ key: KeyPath<PulseReport, Double>) -> Int? {
            guard !prior.isEmpty else { return nil }
            let sum = prior.reduce(0) { $0 + $1[keyPath: key] }
            return Int((sum / Double(prior.count)).rounded())
        }
        heartRate = SummaryHeartRate(
            sampleCount: points.count, entryBPM: Int(first.bpm.rounded()), lowBPM: Int(low.rounded()),
            averageBPM: Int(average.rounded()), peakBPM: Int(report.peak.rounded()), endBPM: Int(last.bpm.rounded()),
            series: series(), zoneCutoffs: includeZones ? boundaries : nil, zoneSeconds: includeZones ? zoneSeconds : nil,
            recoveryBPM: recovery.map { Int($0.bpm.rounded()) },
            recoverySeconds: recovery.map { Int($0.start.timeIntervalSince(end).rounded()) },
            recentAverageBPM: mean(\.average), recentPeakBPM: mean(\.peak),
            recentCount: prior.isEmpty ? nil : prior.count)
    }

    // Point samples provide no verified duration. Estimate only the short
    // spans drawn on the chart, dividing each at its temporal midpoint.
    private func estimatedSeconds(in zones: HeartRateZones) -> [Int] {
        var totals = Array(repeating: 0.0, count: zones.boundaries.count + 1)
        for (a, b) in zip(points, points.dropFirst()) where b.connectsToPrevious {
            let half = (b.elapsed - a.elapsed) / 2
            if let left = zones.zoneIndex(for: a.bpm), let right = zones.zoneIndex(for: b.bpm) {
                totals[left] += half
                totals[right] += half
            }
        }
        // Carry fractions forward so the displayed seconds sum to coverage
        // and never exceed the session's whole seconds.
        var partial = 0.0
        return totals.map { seconds in
            partial += seconds
            let whole = Int(partial)
            partial -= Double(whole)
            return whole
        }
    }

    // Preserve both endpoints and the extrema in each chronological bucket.
    // Selection is deterministic even when readings or timestamps tie.
    private func series() -> [[Int]] {
        func pair(_ point: Point) -> [Int] { [Int(point.elapsed), Int(point.bpm.rounded())] }
        guard points.count > 48 else { return points.map(pair) }
        var result = [pair(points[0])]
        for index in 0..<23 {
            let start = 1 + index * (points.count - 2) / 23
            let end = 1 + (index + 1) * (points.count - 2) / 23
            var low = start, high = start
            for i in start..<end {
                if points[i].bpm < points[low].bpm { low = i }
                if points[i].bpm >= points[high].bpm { high = i }
            }
            result.append(pair(points[min(low, high)]))
            result.append(pair(points[max(low, high)]))
        }
        result.append(pair(points[points.count - 1]))
        return result
    }
}
#endif

#if os(iOS) || os(watchOS)
import SwiftUI

#if TIMER_ONLY
struct HealthPanel: View {
    let unit: String
    var history: [Session] = []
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

#if os(iOS)
private let perMinute = HKUnit.count().unitDivided(by: .minute())

private func quantities(_ type: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date,
                        until end: Date, store: HKHealthStore) async -> [HealthValue] {
    guard !Task.isCancelled, start < end else { return [] }
    let bounds = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictEndDate)
    let query = HKSampleQueryDescriptor(
        predicates: [.quantitySample(type: HKQuantityType(type), predicate: bounds)], sortDescriptors: [])
    guard let samples = try? await query.result(for: store), !Task.isCancelled else { return [] }
    return samples.compactMap { sample in
        guard sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool != true else { return nil }
        let value = sample.quantity.doubleValue(for: unit)
        return value.isFinite ? (sample.endDate, value) : nil
    }
}

private func skinDelta(before date: Date, store: HKHealthStore) async -> Double? {
    let values = await quantities(.appleSleepingWristTemperature, unit: .degreeCelsius(),
                                  from: date.addingTimeInterval(-17 * 86_400), until: date, store: store)
    return sleepingSkinDeltaC(values, before: date)
}

private struct AdaptationCard: View {
    let data: ThermalAdaptation

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("4-week adaptation", systemImage: "chart.xyaxis.line").font(.headline)
            Text("Last 7 days vs. previous 21 days").font(.caption).foregroundStyle(.secondary)
            trend("Weekly thermal dose", data.weeklyMinutes, "min", color: .swHeat)
            Divider()
            trend("Overnight HRV", data.overnightHRV, "ms")
            trend("Resting HR", data.restingHR, "bpm")
            trend("Time asleep", data.sleepHours, "h")
            if let continuity = data.sleepContinuity {
                trend("Sleep continuity", continuity, "%", deltaUnit: "pts")
                Text("Continuity is the share of recorded sleep and awake time spent asleep.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(data.interpretation).font(.subheadline)
            Text("Trends need at least three days of readings in each period. These comparisons can’t establish cause.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .privacySensitive()
        .swCard()
        .swCardRow()
    }

    private func trend(_ label: String, _ trend: ThermalAdaptation.Trend?, _ unit: String,
                       deltaUnit: String? = nil, color: Color = .primary) -> some View {
        LabeledContent {
            if let trend {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(trend.recent, format: .number.precision(.fractionLength(0...1))) \(unit)")
                        .font(.headline.monospacedDigit()).foregroundStyle(color)
                    Text("\(trend.delta, format: .number.precision(.fractionLength(0...1)).sign(strategy: .always())) \(deltaUnit ?? unit)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else {
                Text("More data needed").font(.caption).foregroundStyle(.secondary)
            }
        } label: {
            Text(label).font(.subheadline.weight(.medium))
        }
        .accessibilityElement(children: .combine)
    }
}
#endif

struct HealthPanel: View {
    let unit: String
    var history: [Session] = []
    @EnvironmentObject private var settings: PulseSettings
    @State private var rows: [String] = []
    @State private var loading = false
    #if os(iOS)
    @State private var adaptation: ThermalAdaptation?
    #endif

    var body: some View {
        #if os(iOS)
        if let adaptation { AdaptationCard(data: adaptation) }
        #endif
        Section("Apple Health") {
            #if os(iOS)
            if adaptation == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Label("4-week adaptation", systemImage: "chart.xyaxis.line").font(.headline)
                    Text("Compare weekly thermal minutes with overnight HRV, resting HR and sleep. These trends stay on this device.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            #endif
            Button(loading || settings.requestingHealth ? "Reading…" : "Read Apple Health") {
                guard HKHealthStore.isHealthDataAvailable() else {
                    rows = ["Apple Health is unavailable on this device."]
                    return
                }
                let types = readTypes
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
                if settings.metricsRequestID != nil {
                    await load()
                } else {
                    #if os(iOS)
                    guard HKHealthStore.isHealthDataAvailable(),
                          (try? await HKHealthStore().statusForAuthorizationRequest(toShare: [], read: readTypes)) == .unnecessary
                    else { return }
                    await load()
                    #endif
                }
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
            Text("Available heart readings appear in timers and recaps on this device.")
                .font(.caption)
                #if os(iOS)
                .foregroundStyle(.secondary)
                #endif
            Text("These readings may predate your session.")
                .font(.caption).foregroundStyle(.secondary)
        }
        #if os(iOS)
        .listRowBackground(Color.swSurface)
        #else
        .listRowBackground(Color.watchSurface)
        #endif
    }

    private var readTypes: Set<HKObjectType> {
        let types = Set<HKObjectType>(metrics.map { HKQuantityType($0.0) })
        #if os(iOS)
        return types.union([HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.restingHeartRate),
                            HKCategoryType(.sleepAnalysis), HKQuantityType(.appleSleepingWristTemperature)])
        #else
        return types
        #endif
    }

    private var metrics: [(HKQuantityTypeIdentifier, String, HKUnit, String)] {
        [
            (.heartRate, "Heart rate", .count().unitDivided(by: .minute()), "bpm"),
            (.vo2Max, "VO₂ max", HKUnit(from: "ml/kg*min"), "mL/kg/min")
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
        #if os(iOS)
        let now = Date()
        guard !Task.isCancelled,
              let start = Calendar.current.date(byAdding: .day, value: -28, to: now) else { return }
        async let hrv = quantities(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli),
                                   from: start, until: now, store: store)
        async let resting = quantities(.restingHeartRate, unit: perMinute, from: start, until: now, store: store)
        async let skin = skinDelta(before: now, store: store)
        let bounds = HKQuery.predicateForSamples(withStart: start, end: now, options: .strictEndDate)
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: bounds)], sortDescriptors: [])
        let sleep = (try? await query.result(for: store)) ?? []
        var asleep: [DateInterval] = [], awake: [DateInterval] = []
        for sample in sleep where sample.endDate > sample.startDate {
            guard let category = HKCategoryValueSleepAnalysis(rawValue: sample.value) else { continue }
            let interval = DateInterval(start: sample.startDate, end: sample.endDate)
            if HKCategoryValueSleepAnalysis.allAsleepValues.contains(category) { asleep.append(interval) }
            if category == .awake { awake.append(interval) }
        }
        if let delta = await skin {
            let relative = unit == "F" ? delta * 1.8 : delta
            let text = relative.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))
            values.append("Sleeping skin trend · \(text)°\(unit) vs. 14-day baseline")
        }
        let trends = await ThermalAdaptation(history: history, hrv: hrv, resting: resting,
                                             asleep: asleep, awake: awake, now: now)
        guard !Task.isCancelled else { return }
        adaptation = trends
        #endif
        if !Task.isCancelled { rows = values }
    }
}

struct PulseAccess<Content: View>: View {
    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.scenePhase) private var phase
    var compact = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        if !HKHealthStore.isHealthDataAvailable() {
            Text("Apple Health unavailable").font(.caption)
        } else if !settings.requestedHealth {
            #if os(iOS)
            Text(settings.healthRequestFailed ? "Heart rate unavailable" : "Reading Apple Health…")
                .font(.caption)
                .task(id: phase) {
                    if phase == .active { _ = await settings.prepareHeartRate(in: HKHealthStore()) }
                }
            #else
            let prompt = compact && settings.healthRequestFailed ? "Try again" : "Read heart rate"
            Button(settings.requestingHealth ? "Requesting…" : prompt) {
                settings.requestHealth {
                    if WatchWorkout.shared.isTracking {
                        try await WatchWorkout.shared.requestAccess()
                        return
                    }
                    try await HKHealthStore().requestAuthorization(toShare: [], read: [HKQuantityType(.heartRate)])
                }
            }
            .disabled(settings.requestingHealth)
            if !compact {
                Text(settings.healthRequestFailed ? "Couldn’t request Apple Health. Try again." :
                        "Use this device’s Apple Health readings for timers and recaps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #endif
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

#if os(watchOS)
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
                Label("Heart rate · BPM", systemImage: "heart.fill")
                    .font(.footnote.bold())
                    .foregroundStyle(Color.watchHeat)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { metrics(report) }
                    VStack(alignment: .leading, spacing: 6) { metrics(report) }
                }
                Text("Individual readings from \(report.sourceName) · \(report.samples.count)").font(.caption)
                    .monospacedDigit().foregroundStyle(.secondary)
                if let cutoffs = settings.cutoffs, let counts = report.counts(for: cutoffs) {
                    Divider()
                    ZoneDistribution(cutoffs: cutoffs, counts: counts, title: "Readings by zone")
                }
            } else {
                Text("No individual heart readings available for this session.").font(.caption)
            }
        }
        .task {
            loading = true
            let readings = await heartReadings(in: intervals, store: HKHealthStore())
            guard !Task.isCancelled else { return }
            report = PulseReport(readings: readings, during: intervals)
            loading = false
        }
    }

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
}
#endif

#endif

#if os(iOS)
#if !TIMER_ONLY
private func workoutContext(mode: Mode, before start: Date, store: HKHealthStore) async -> PostWorkoutContext? {
    // Pad strict predicate endpoints and apply inclusive bounds to the
    // actual end timestamp, even for workouts starting before the window.
    let range = HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-14_401),
                                            end: start.addingTimeInterval(1), options: .strictEndDate)
    let query = HKSampleQueryDescriptor(predicates: [.workout(range)],
                                        sortDescriptors: [SortDescriptor(\HKWorkout.endDate, order: .reverse)])
    guard let workouts = try? await query.result(for: store) else { return nil }
    for workout in workouts {
        let type: PostWorkoutContext.WorkoutType
        switch workout.workoutActivityType {
        case .traditionalStrengthTraining: type = .traditionalStrengthTraining
        case .functionalStrengthTraining: type = .functionalStrengthTraining
        case .coreTraining: type = .coreTraining
        case .highIntensityIntervalTraining: type = .highIntensityIntervalTraining
        default: continue
        }
        if let context = PostWorkoutContext(workoutType: type, workoutEnd: workout.endDate,
                                            sessionStart: start, mode: mode) {
            return context
        }
    }
    return nil
}
#endif

extension ActivityPreview {
    // A history row can appear after a cold launch, before its recap has ever
    // been opened. Query only its recorded windows, without requesting access,
    // fetching other health metrics or starting an AI summary.
    static func read(for record: Session) async -> Self {
        #if TIMER_ONLY
        return Self()
        #else
        guard !Task.isCancelled, let windows = RecapPulse.windows(record),
              let start = windows.first?.start, HKHealthStore.isHealthDataAvailable() else { return Self() }
        let store = HKHealthStore()
        let readings = await heartReadings(in: windows, store: store)
        guard !Task.isCancelled else { return Self() }
        let workout = record.mode == .ice || record.mode == .contrast
            ? await workoutContext(mode: record.mode, before: start, store: store) : nil
        return Self(pulse: RecapPulse(record: record, readings: readings, cutoffs: nil, postWorkout: workout))
        #endif
    }
}

extension PulseSettings {
    #if !TIMER_ONLY
    fileprivate func prepareHeartRate(in store: HKHealthStore) async -> Bool {
        await prepareHeartRate {
            let types: Set<HKObjectType> = [HKQuantityType(.heartRate)]
            // A completed request does not indicate whether read access was
            // granted. Never ask again or infer denial from an empty query.
            let status = try await store.statusForAuthorizationRequest(toShare: [], read: types)
            if status == .shouldRequest {
                try await store.requestAuthorization(toShare: [], read: types)
            } else if status != .unnecessary {
                throw HKError(.errorHealthDataUnavailable)
            }
        }
    }

    // A live timer asks only for heart rate. Once saved, a recap can request
    // additional types, even when that timer already completed authorization.
    // Sleep and HRV permissions are exclusive to the Insights panel.
    private func prepareRecapHealth(in store: HKHealthStore) async -> Bool {
        await healthRequest?.value
        guard !Task.isCancelled else { return false }
        let types: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.restingHeartRate),
                                        HKQuantityType(.respiratoryRate), HKQuantityType(.appleSleepingWristTemperature),
                                        HKObjectType.workoutType()]
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: types)
        guard !Task.isCancelled else { return false }
        if status == .shouldRequest {
            requestHealth { try await store.requestAuthorization(toShare: [], read: types) }
            await healthRequest?.value
        }
        return await prepareHeartRate(in: store)
    }
    #endif

    func recapPulse(record: Session, history: [Session], nextStart: Date? = nil) async -> RecapPulse {
        #if TIMER_ONLY
        return .empty
        #else
        guard nextStart == nil, let active = RecapPulse.windows(record),
              let start = active.first?.start, let end = active.last?.end,
              HKHealthStore.isHealthDataAvailable() else { return .empty }
        let store = HKHealthStore()
        guard await prepareRecapHealth(in: store) else { return .empty }
        var windows = active
        let next = history.lazy.filter { $0.id != record.id && $0.date >= end }.map(\.date).min()
        // A second exposure ends the cooldown. Strict end-date queries
        // exclude their upper bound, so include an exact 30-minute sample.
        let until = min(Date(), next ?? .distantFuture, end.addingTimeInterval(1800.001))
        if until > end { windows.append(.init(start: end, end: until)) }
        async let workout = workoutContext(mode: record.mode, before: start, store: store)
        async let breathing = quantities(.respiratoryRate, unit: perMinute, from: start.addingTimeInterval(-120),
                                         until: min(until, end.addingTimeInterval(120)), store: store)
        async let skin = skinDelta(before: start, store: store)
        async let resting = quantities(.restingHeartRate, unit: perMinute, from: start.addingTimeInterval(-7 * 86_400),
                                       until: start, store: store)
        let readings = await heartReadings(in: windows, store: store)
        guard !Task.isCancelled else { return .empty }
        var recent: [PulseReport] = []
        let priorWindows = RecapPulse.recentWindows(for: record, history: history)
        if !readings.isEmpty && !priorWindows.isEmpty {
            // One bounded comparison query instead of five sequential round trips.
            let prior = await heartReadings(in: priorWindows.flatMap { $0 }, store: store)
                .filter { (20...250).contains($0.bpm) }
            guard !Task.isCancelled else { return .empty }
            recent = priorWindows.compactMap { intervals in
                guard let start = intervals.first?.start, let end = intervals.last?.end else { return nil }
                return PulseReport(readings: prior.filter { $0.start >= start && $0.start < end }, during: intervals)
            }
        }
        let baseline = await dailyValues(resting.filter { (20...250).contains($0.value) }, calendar: .current)
        return await RecapPulse(record: record, readings: readings, cutoffs: cutoffs, recent: recent,
                                restingBPM: mean(Array(baseline.values)), postWorkout: workout,
                                respiration: breathing, skinTemperatureDeltaC: skin)
        #endif
    }

    // WatchConnectivity can deliver a completion before HealthKit syncs the
    // underlying samples. Coalesce batches around each checkpoint instead
    // of regenerating the summary on every post-session measurement.
    func observeRecapPulse(record: Session) async {
        #if !TIMER_ONLY
        guard let active = RecapPulse.windows(record), let end = active.last?.end,
              HKHealthStore.isHealthDataAvailable() else { return }
        let store = HKHealthStore()
        guard await prepareHeartRate(in: store) else { return }
        let windows = active + [DateInterval(start: end, duration: 1800.001)]
        let query = HKAnchoredObjectQueryDescriptor(predicates: [heartRatePredicate(in: windows)], anchor: nil)
        var update: Task<Void, Never>?
        var recovery: [Int: Task<Void, Never>] = [:]
        defer {
            update?.cancel()
            for job in recovery.values { job.cancel() }
        }
        do {
            for try await changes in query.results(for: store).dropFirst() {
                guard !Task.isCancelled else { return }
                if !changes.deletedObjects.isEmpty || changes.addedSamples.contains(where: { $0.startDate < end }) {
                    update?.cancel()
                    update = Task {
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { recapReadingsDidChange() }
                    }
                }
                for sample in changes.addedSamples {
                    let elapsed = sample.startDate.timeIntervalSince(end)
                    guard elapsed >= 1 else { continue }
                    let checkpoint = elapsed < 300 ? 60 : elapsed < 1200 ? 600 : 1800
                    guard recovery[checkpoint] == nil else { continue }
                    let delay = max(0, end.addingTimeInterval(Double(checkpoint)).timeIntervalSinceNow) + 2
                    recovery[checkpoint] = Task {
                        try? await Task.sleep(for: .seconds(delay))
                        if !Task.isCancelled { recapReadingsDidChange() }
                    }
                }
            }
        } catch {
            // The next foreground refresh will issue a fresh bounded query.
        }
        #endif
    }
}

struct RecapPulseView: View {
    let pulse: RecapPulse
    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let hr = pulse.heartRate, let low = pulse.points.min(by: { $0.bpm < $1.bpm }),
               let peak = pulse.points.max(by: { $0.bpm < $1.bpm }) {
                HStack {
                    Label("Heart rate · BPM", systemImage: "heart.fill")
                        .font(.headline).foregroundStyle(Color.swHeat)
                    Spacer()
                    Text(hr.sampleCount == 1 ? "1 reading" : "\(hr.sampleCount) readings")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    metric("Low", low.bpm)
                    metric("Average", pulse.average)
                    metric("Peak", peak.bpm)
                }
                Canvas { context, size in
                    if !redaction.contains(.privacy) {
                        draw(in: &context, size: size, low: low, peak: peak)
                    }
                }
                .frame(height: 156)
                .accessibilityLabel("Session heart rate chart")
                .accessibilityValue("\(hr.entryBPM) at \(clock(firstElapsed)), \(hr.endBPM) at \(clock(lastElapsed))")
                HStack {
                    if let last = pulse.cooldown.last {
                        Text("Session · \(clock(pulse.duration))").foregroundStyle(Color.swHeat)
                        Spacer()
                        Text("Cooldown · +\(clock(last.elapsed))").foregroundStyle(DialInk.ice.stroke)
                    } else {
                        Text(verbatim: clock(0))
                        Spacer()
                        if pulse.duration >= 2 { Text(verbatim: clock(pulse.duration / 2)) }
                        Spacer()
                        Text(verbatim: clock(pulse.duration))
                    }
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if let recovery = pulse.recovery {
                    recoveryDetails(recovery)
                }
                if let recovery = hr.recoveryBPM, let seconds = hr.recoverySeconds {
                    LabeledContent("\(clock(Double(seconds))) after finish") {
                        Text("\(hr.endBPM) → \(recovery) BPM")
                    }
                    .font(.subheadline.monospacedDigit())
                }
                if let cutoffs = pulse.cutoffs, let seconds = pulse.zoneSeconds {
                    Divider()
                    zones(cutoffs, seconds: seconds)
                }
            } else {
                Label("No heart-rate data", systemImage: "heart.slash")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .privacySensitive()
    }

    private var firstElapsed: TimeInterval { pulse.points.first?.elapsed ?? 0 }
    private var lastElapsed: TimeInterval { pulse.points.last?.elapsed ?? 0 }

    private func recoveryDetails(_ recovery: HeartRateRecovery) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Post-session recovery", systemImage: "heart.text.square")
                .font(.headline).foregroundStyle(DialInk.ice.stroke)
            if let drop = recovery.dropBPM, let percent = recovery.dropPercent {
                Text("\(abs(drop)) BPM \(drop >= 0 ? "drop" : "rise") · \(abs(percent), format: .number.precision(.fractionLength(1)))%")
                    .font(.title3.bold().monospacedDigit())
                Text("From your session peak to the latest checkpoint")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let bpm = recovery.tenMinuteBPM, let elapsed = recovery.tenMinuteSeconds {
                checkpoint(elapsed: elapsed, bpm: bpm, peak: recovery.peakBPM)
            }
            if let bpm = recovery.thirtyMinuteBPM, let elapsed = recovery.thirtyMinuteSeconds {
                checkpoint(elapsed: elapsed, bpm: bpm, peak: recovery.peakBPM)
            }
            if let baseline = recovery.restingBPM, let toward = recovery.towardBaseline {
                Text(toward ? "Closer to your 7-day resting average of \(baseline) BPM." :
                        "No move closer to your 7-day resting average of \(baseline) BPM.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("Closest readings to 10 and 30 minutes. Dashed lines connect gaps between readings.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(DialInk.ice.stroke.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private func checkpoint(elapsed: Int, bpm: Int, peak: Int) -> some View {
        LabeledContent("+\(clock(Double(elapsed)))") {
            Text("\(bpm) BPM · \(bpm - peak, format: .number.sign(strategy: .always())) vs. peak")
        }
        .font(.subheadline.monospacedDigit())
    }

    private func metric(_ name: String, _ bpm: Double) -> some View {
        VStack(spacing: 2) {
            Text(name).swEyebrow()
            Text(verbatim: PulseReading.dialLabel(bpm, cutoffs: pulse.cutoffs))
                .font(.title2.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func zoneColor(_ index: Int, count: Int) -> Color {
        let palette: [Color] = [DialInk.ice.stroke, .mint, .yellow, .orange, .red]
        return palette[Int((Double(index * (palette.count - 1)) / Double(count - 1)).rounded())]
    }

    @ViewBuilder private func zones(_ cutoffs: ZoneCutoffs, seconds: [Int]) -> some View {
        let total = seconds.reduce(0, +)
        if total > 0 {
            Text("Estimated time in zones").font(.subheadline.bold())
            ForEach(seconds.indices, id: \.self) { index in
                let color = zoneColor(index, count: seconds.count)
                let fraction = Double(seconds[index]) / Double(total)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Zone \(index + 1)").bold().foregroundStyle(color)
                        Text(cutoffs.range(for: index)).foregroundStyle(.secondary)
                        Spacer(minLength: 2)
                        Text("\(clock(Double(seconds[index]))) · \(fraction, format: .percent.precision(.fractionLength(1)))")
                    }
                    ProgressView(value: fraction).tint(color).accessibilityHidden(true)
                }
                .font(.caption.monospacedDigit())
                .accessibilityElement(children: .combine)
            }
            Text("Percentages use \(clock(Double(total))) of estimated coverage. Pauses and gaps over 15 seconds are excluded.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            if let last = pulse.points.last { ZoneReadout(cutoffs: cutoffs, bpm: last.bpm) }
            Text("Too few nearby readings to estimate time in zones.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, low: RecapPulse.Point, peak: RecapPulse.Point) {
        let minBPM = min(low.bpm, pulse.cooldown.map(\.bpm).min() ?? low.bpm)
        let maxBPM = max(peak.bpm, pulse.cooldown.map(\.bpm).max() ?? peak.bpm)
        let padding = max(6, (maxBPM - minBPM) * 0.12)
        let bottom = minBPM - padding, top = maxBPM + padding
        let total = max(1, pulse.duration + (pulse.cooldown.last?.elapsed ?? 0))
        func x(_ elapsed: Double) -> CGFloat { 5 + (size.width - 10) * elapsed / total }
        let finishX = x(pulse.duration)
        func y(_ value: Double) -> CGFloat { size.height * (top - value) / (top - bottom) }
        func location(_ point: RecapPulse.Point) -> CGPoint {
            CGPoint(x: x(point.elapsed), y: y(point.bpm))
        }
        if let cutoffs = pulse.cutoffs {
            let bounds = [bottom] + cutoffs.zones.boundaries.map { min(top, max(bottom, $0)) } + [top]
            for index in 0..<(bounds.count - 1) where bounds[index] < bounds[index + 1] {
                let upper = y(bounds[index + 1])
                let band = CGRect(x: 0, y: upper, width: finishX, height: y(bounds[index]) - upper)
                context.fill(Path(band), with: .color(zoneColor(index, count: bounds.count - 1).opacity(0.09)))
            }
        }
        var grid = Path()
        for index in 0...4 {
            let x = 5 + (size.width - 10) * CGFloat(index) / 4
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
        }
        context.stroke(grid, with: .color(.white.opacity(0.15)), lineWidth: 0.5)
        var mean = Path()
        mean.move(to: CGPoint(x: 0, y: y(pulse.average)))
        mean.addLine(to: CGPoint(x: finishX, y: y(pulse.average)))
        context.stroke(mean, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

        let gradient = Gradient(colors: [Color.swHeat.opacity(0.48), Color.swHeat.opacity(0.02)])
        var trace = Path(), area = Path(), dots = Path()
        for (index, sample) in pulse.points.enumerated() {
            let point = location(sample)
            if sample.connectsToPrevious, let prior = trace.currentPoint {
                // Horizontal control tangents keep each curve inside its measured range.
                let mid = (point.x + prior.x) / 2
                let a = CGPoint(x: mid, y: prior.y), b = CGPoint(x: mid, y: point.y)
                trace.addCurve(to: point, control1: a, control2: b)
                area.addCurve(to: point, control1: a, control2: b)
            } else {
                trace.move(to: point)
                area.move(to: CGPoint(x: point.x, y: size.height))
                area.addLine(to: point)
            }
            if index + 1 == pulse.points.count || !pulse.points[index + 1].connectsToPrevious {
                area.addLine(to: CGPoint(x: point.x, y: size.height))
                area.closeSubpath()
                if !sample.connectsToPrevious {
                    dots.addEllipse(in: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5))
                }
            }
        }
        context.fill(area, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        context.stroke(trace, with: .color(.swHeat), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        context.fill(dots, with: .color(.swHeat))
        if !pulse.cooldown.isEmpty {
            let ink = DialInk.ice.stroke
            let region = CGRect(x: finishX, y: 0, width: size.width - finishX, height: size.height)
            context.fill(Path(region), with: .color(ink.opacity(0.06)))
            var finish = Path()
            finish.move(to: CGPoint(x: finishX, y: 0))
            finish.addLine(to: CGPoint(x: finishX, y: size.height))
            context.stroke(finish, with: .color(ink.opacity(0.6)), lineWidth: 1)
            var path = Path(), gaps = Path(), dots = Path()
            var previous: CGPoint?
            for reading in pulse.cooldown {
                let point = CGPoint(x: x(pulse.duration + reading.elapsed), y: y(reading.bpm))
                if reading.connectsToPrevious {
                    path.addLine(to: point)
                } else {
                    if let previous {
                        gaps.move(to: previous)
                        gaps.addLine(to: point)
                    }
                    path.move(to: point)
                }
                dots.addEllipse(in: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4))
                previous = point
            }
            context.stroke(gaps, with: .color(ink.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            context.stroke(path, with: .color(ink), lineWidth: 2)
            context.fill(dots, with: .color(ink))
        }
        for marker in [low, peak] {
            let p = location(marker)
            let ring = Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
            context.fill(ring, with: .color(.white))
            context.stroke(ring, with: .color(.swHeat), lineWidth: 2)
        }
    }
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
