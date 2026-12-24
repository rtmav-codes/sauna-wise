import Foundation

extension Mode {
    var defaultHumidityPct: Int {
        switch self {
        case .sauna, .contrast: 15
        case .steam: 95
        case .ice: 100 // Water immersion
        }
    }

    var defaultTemperatureCelsius: Double {
        switch self {
        case .sauna, .contrast: 85
        case .steam: (135 - 32) / 1.8
        case .ice: (48 - 32) / 1.8
        }
    }
}

struct VenuePreset: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var mode: Mode
    var temperature: String
    var humidityPct: Int
    var notes: String?

    static let starters = [
        VenuePreset(id: UUID(uuidString: "0AF3DE15-799B-4EA1-8752-71403021E831")!,
                    name: "Gym Dry Sauna", mode: .sauna, temperature: "185°F", humidityPct: 15),
        VenuePreset(id: UUID(uuidString: "DF95337D-AB6D-4235-8DE4-4C4160DBB640")!,
                    name: "Gym Steam Room", mode: .steam, temperature: "135°F", humidityPct: 95),
        VenuePreset(id: UUID(uuidString: "81993BA9-A669-4413-BDB9-EF29355076D3")!,
                    name: "Cold Plunge", mode: .ice, temperature: "48°F", humidityPct: 100)
    ]
}

enum ThermalComfort: Int, CaseIterable {
    case strained = 1, tough, balanced, great, euphoric

    var label: String {
        switch self {
        case .strained: "Strained"
        case .tough: "Tough"
        case .balanced: "Balanced"
        case .great: "Great"
        case .euphoric: "Euphoric"
        }
    }
}

struct NextDayReadiness: Codable, Equatable, Sendable {
    var date: Date
    var sleepQuality: Int
    var soreness: Int
    var moodEnergy: Int
}

// Keep the guest, each signed-in profile, and the immutable starter venues separate.
struct ThermalStore {
    let account: String
    var defaults: UserDefaults = .standard
    var calendar: Calendar = .current

    private var venueKey: String { "thermal.venues.v1." + account }
    private var readinessKey: String { "thermal.readiness.v1." + account }

    private func read<T: Decodable>(_ key: String) -> [T] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }

    private func write<T: Encodable>(_ items: [T], key: String) -> Bool {
        guard let data = try? JSONEncoder().encode(items) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    var presets: [VenuePreset] { VenuePreset.starters + read(venueKey) }

    @discardableResult
    func save(_ preset: VenuePreset) -> Bool {
        guard !VenuePreset.starters.contains(where: { $0.id == preset.id }),
              !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (0...100).contains(preset.humidityPct),
              Session(mode: preset.mode, temperature: preset.temperature).temperatureCelsius != nil
        else { return false }
        var items: [VenuePreset] = read(venueKey)
        items.removeAll { $0.id == preset.id }
        items.append(preset)
        return write(items, key: venueKey)
    }

    @discardableResult
    func delete(_ id: UUID) -> Bool {
        var items: [VenuePreset] = read(venueKey)
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items.remove(at: index)
        return write(items, key: venueKey)
    }

    @discardableResult
    func save(_ checkIn: NextDayReadiness) -> Bool {
        guard [checkIn.sleepQuality, checkIn.soreness, checkIn.moodEnergy].allSatisfy((1...5).contains)
        else { return false }
        var items: [NextDayReadiness] = read(readinessKey)
        items.removeAll { calendar.isDate($0.date, inSameDayAs: checkIn.date) }
        items.append(checkIn)
        return write(items, key: readinessKey)
    }

    func readiness(on date: Date) -> NextDayReadiness? {
        let items: [NextDayReadiness] = read(readinessKey)
        return items.first { calendar.isDate($0.date, inSameDayAs: date) }
    }

    func readiness(after session: Session) -> NextDayReadiness? {
        guard let next = calendar.date(byAdding: .day, value: 1, to: session.exposureEnd) else { return nil }
        return readiness(on: next)
    }
}

enum EndingModality: String, CaseIterable, Codable, Sendable {
    case cold, heat, warmRest = "warm_rest"

    var label: String {
        switch self {
        case .cold: "Cold"
        case .heat: "Heat"
        case .warmRest: "Warm rest"
        }
    }

    var framing: String {
        switch self {
        case .cold:
            "Finishing cold may prolong sympathetic activation and heat production as you warm back up."
        case .heat, .warmRest:
            "Finishing warm may favor parasympathetic relaxation and help you settle into sleep."
        }
    }
}

extension Session {
    var effectiveHumidityPct: Int {
        guard let humidityPct, (0...100).contains(humidityPct) else { return mode.defaultHumidityPct }
        return humidityPct
    }

    var temperatureCelsius: Double? {
        let entry = temperatureEntry
        guard let value = Double(entry.value.replacingOccurrences(of: ",", with: ".")), value.isFinite,
              let unit = entry.unit else { return nil }
        return unit == "F" ? (value - 32) / 1.8 : value
    }

    mutating func apply(_ preset: VenuePreset) {
        mode = preset.mode
        venueName = preset.name
        temperature = preset.temperature
        humidityPct = preset.humidityPct
    }

    var hasValidThermalDetails: Bool {
        guard transitionStartedAt == nil, humidityPct.map((0...100).contains) ?? true,
              thermalComfort.map((1...5).contains) ?? true,
              timeCapMinutes.map((1...240).contains) ?? true,
              manualAverageBPM.map((20...250).contains) ?? true else { return false }
        if let transitionLags {
            guard mode == .contrast, transitionLags.count == max(0, splits.count - 1),
                  transitionLags.allSatisfy((0...86_400).contains),
                  transitionLags.reduce(0, +) <= 86_400 else { return false }
        }
        return endingModality == nil || mode == .contrast
    }

    // Splits are cumulative active time, with the final endpoint included on finish.
    var roundDurations: [TimeInterval] {
        guard mode == .contrast else { return [] }
        var previous: TimeInterval = 0
        return splits.map { split in
            defer { previous = split }
            return max(0, split - previous)
        }
    }

    var totalTransitionSeconds: Int {
        (transitionLags ?? []).reduce(0) { min(86_400, $0 + min(86_400, max(0, $1))) }
    }

    var contrastEnding: EndingModality? {
        guard mode == .contrast else { return nil }
        if let endingModality { return endingModality }
        guard !splits.isEmpty else { return nil }
        return splits.count.isMultiple(of: 2) ? .cold : .heat
    }

    var exposureEnd: Date {
        intervals?.last?.end ?? date.addingTimeInterval(saved + Double(totalTransitionSeconds))
    }

    // Only use this when the user explicitly selected the exposure start time.
    // Older untimed entries must not acquire assumed HealthKit windows.
    var manualIntervals: [DateInterval] {
        guard saved > 0, saved.isFinite else { return [] }
        let durations = roundDurations
        guard !durations.isEmpty else { return [DateInterval(start: date, duration: saved)] }
        let lags = transitionLags ?? []
        var cursor = date
        return durations.enumerated().map { index, duration in
            let interval = DateInterval(start: cursor, duration: duration)
            cursor = interval.end.addingTimeInterval(lags.indices.contains(index) ? Double(lags[index]) : 0)
            return interval
        }
    }

    @discardableResult
    mutating func setContrastRounds(_ durations: [TimeInterval], lags: [Int], ending: EndingModality) -> Bool {
        guard mode == .contrast, start == nil, timeline == nil,
              (1...10).contains(durations.count), durations.allSatisfy({ $0 > 0 }),
              durations.reduce(0, +) <= 86_400, lags.count == durations.count - 1,
              lags.allSatisfy((0...86_400).contains), lags.reduce(0, +) <= 86_400,
              ending == .warmRest || ending == (durations.count.isMultiple(of: 2) ? .cold : .heat)
        else { return false }
        var total: TimeInterval = 0
        splits = durations.map { total += $0; return total }
        saved = total
        plannedRounds = (durations.count + 1) / 2
        transitionLags = lags
        transitionStartedAt = nil
        endingModality = ending
        if intervals != nil { intervals = manualIntervals }
        return true
    }

    mutating func recordTransition(seconds: TimeInterval) {
        // Older in-progress sessions may already contain instant stage changes.
        var lags = transitionLags ?? []
        while lags.count < splits.count - 1 { lags.append(0) }
        let remaining = Double(86_400 - totalTransitionSeconds)
        lags.append(Int(max(0, min(remaining, seconds.rounded()))))
        transitionLags = lags
    }

    mutating func finishContrast(warmRest: Bool) {
        transitionStartedAt = nil
        if saved > (splits.last ?? 0) { splits.append(saved) }
        // Finishing before the next exposure starts creates no phantom round or lag.
        transitionLags = transitionLags.map { Array($0.prefix(max(0, splits.count - 1))) }
        endingModality = warmRest ? .warmRest : contrastEnding
    }
}

enum ElectrolyteTier: String, Sendable {
    case none, light, moderate, heavy

    var guidance: String {
        switch self {
        case .none: "No extra fluid or sodium suggested from sweat loss."
        case .light: "Sip water to thirst. Normal meals can replace sodium."
        case .moderate: "Rehydrate gradually and consider a snack with sodium if you sweated heavily."
        case .heavy: "Replace fluids gradually. A drink or meal with sodium may help after heavy sweating."
        }
    }
}

struct ThermalMetrics: Equatable, Sendable {
    let strainIndex: Int
    let fluidML: Int
    var fluidOz: Double { Double(fluidML) / 29.5735295625 }

    var strainLabel: String {
        switch strainIndex {
        case ..<12: "light"
        case ..<24: "moderate"
        default: "high"
        }
    }

    var electrolyteTier: ElectrolyteTier {
        switch fluidML {
        case 0: .none
        case ..<150: .light
        case ..<325: .moderate
        default: .heavy
        }
    }
}

extension Session {
    // These comparative estimates use heuristic weights and tiers. They have
    // no clinical validation as intake targets or exposure limits. The dry vs.
    // steam direction follows the measured group differences in PMID 24899780.
    func thermalMetrics(averageBPM: Int? = nil) -> ThermalMetrics {
        let bpm = [averageBPM, manualAverageBPM].compactMap { $0 }.first(where: (20...250).contains)
        let intensity = min(1.7, max(0.7, Double(bpm ?? 100) / 100))
        let minutes = min(86_400, max(0, saved)) / 60
        let heatMinutes: Double
        switch mode {
        case .ice: heatMinutes = 0
        case .contrast:
            // Old manual contrast logs have no stages. Use an even split for estimates.
            let hot = roundDurations.enumerated().filter { $0.offset.isMultiple(of: 2) }
            heatMinutes = splits.isEmpty ? minutes / 2 : min(minutes, hot.reduce(0) { $0 + $1.element } / 60)
        case .sauna, .steam: heatMinutes = minutes
        }

        // A contrast venue describes the heat rounds. Use the water default on cold rounds.
        let celsius = temperatureCelsius ?? mode.defaultTemperatureCelsius
        let water = mode == .ice ? celsius : Mode.ice.defaultTemperatureCelsius
        let coldLoad = min(1.8, max(0.4, 1 + (10 - water) / 20))
        let humidity = Double(effectiveHumidityPct) / 100
        let heat = min(1.25, max(0.5, 1 + (celsius - 85) / 120))
        // Humid air impairs evaporative cooling even at a lower room temperature.
        let hotLoad = heat * (1 + (humidity - 0.15) * 1.15)
        let strain = intensity * (heatMinutes * hotLoad + (minutes - heatMinutes) * coldLoad)

        // Sweat loss is distinct from strain. Estimate ~16 mL/min in standard
        // dry heat and ~8 mL/min in steam. Cold immersion contributes no sweat.
        let rate = (mode == .steam ? 12.0 : 16.0) * heat * (1 - (humidity - 0.15) * 0.25)
        let fluid = heatMinutes * rate * intensity
        return ThermalMetrics(strainIndex: Int(strain.rounded()), fluidML: Int(min(50_000, fluid.rounded())))
    }
}
