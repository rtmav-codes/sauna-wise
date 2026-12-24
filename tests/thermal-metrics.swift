import Foundation

@main
enum ThermalMetricTests {
    private static let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func main() throws {
        try defaultsAndPersistence()
        estimates()
        trackerInputs()
        manualRounds()
        try timedTransitions()
        try watchVenue()
        print("Passed thermal metrics (legacy journals, profile isolation, estimates, contrast, timer transitions and venue handoff)")
    }

    private static func defaultsAndPersistence() throws {
        let old = Data("""
        {"history":[{"id":"CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC","date":800000000,
        "mode":"Steam room","saved":600,"splits":[],"temperature":""}]}
        """.utf8)
        var session = try Journal.restore(old).history[0]
        precondition(session.humidityPct == nil && session.venueName == nil && session.thermalComfort == nil)
        precondition(session.effectiveHumidityPct == 95 && session.temperatureCelsius == nil)
        precondition(Mode.sauna.defaultHumidityPct == 15 && Mode.ice.defaultHumidityPct == 100)
        let suite = "ThermalMetrics-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func store(_ account: String) -> ThermalStore {
            ThermalStore(account: account, defaults: defaults, calendar: calendar)
        }
        let profile = store("p")
        precondition(profile.presets.count == 3)
        precondition(!profile.delete(VenuePreset.starters[0].id))
        var preset = VenuePreset(name: "Y", mode: .sauna, temperature: "80,5°C", humidityPct: 20, notes: "Private")
        precondition(profile.save(preset))
        precondition(store("p").presets.last == preset && store("").presets == VenuePreset.starters)
        preset.name = "Downtown"
        precondition(profile.save(preset) && profile.presets.count == 4)
        session.apply(preset)
        session.thermalComfort = ThermalComfort.great.rawValue
        session.moodTag = "Calm"
        session.manualAverageBPM = 118
        let restored = try Journal.restore(JSONEncoder().encode(Journal(history: [session]))).history[0]
        precondition(restored == session && restored.temperatureCelsius == 80.5)
        precondition(restored.venueName == "Downtown" && restored.effectiveHumidityPct == 20 && restored.mode == .sauna)
        precondition(restored.thermalComfort == 4 && restored.moodTag == "Calm")
        precondition(ThermalComfort.allCases.map(\.label) == ["Strained", "Tough", "Balanced", "Great", "Euphoric"])
        precondition(profile.delete(preset.id) && store("p").presets == VenuePreset.starters)
        preset.humidityPct = -1
        precondition(!profile.save(preset))
        preset.humidityPct = 0
        preset.temperature = "NaN°C"
        precondition(!profile.save(preset))

        // Spring-forward night. A fixed 86,400-second offset would pick the wrong day.
        session.date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23))!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 8))!
        var scores = NextDayReadiness(date: morning, sleepQuality: 4, soreness: 1, moodEnergy: 5)
        precondition(profile.save(scores) && store("p").readiness(after: session) == scores)
        precondition(store("").readiness(on: morning) == nil && store("q").readiness(on: morning) == nil)
        scores.date = morning.addingTimeInterval(3_600)
        scores.soreness = 3
        precondition(profile.save(scores) && store("p").readiness(on: morning) == scores)
        scores.moodEnergy = 0
        precondition(!profile.save(scores) && store("p").readiness(after: session)?.moodEnergy == 5)
        for invalid in [0, 6] {
            session.thermalComfort = invalid
            precondition(GuestCompletion(session) == nil)
        }
    }

    private static func estimates() {
        var dry = Session(mode: .sauna, saved: 1200, temperature: "185°F")
        let steam = Session(mode: .steam, saved: dry.saved, temperature: "135°F")
        let cold = Session(mode: .ice, saved: dry.saved, temperature: "48°F")
        precondition(dry.temperatureCelsius == 85)
        let hot = dry.thermalMetrics(averageBPM: 110)
        let humid = steam.thermalMetrics(averageBPM: 110)
        let ice = cold.thermalMetrics(averageBPM: 110)
        precondition(humid.strainIndex > hot.strainIndex)
        precondition(hot.fluidML >= 2 * humid.fluidML && humid.fluidML > ice.fluidML)
        precondition(abs(hot.fluidOz * 29.57353 - Double(hot.fluidML)) < 0.001)
        precondition(hot.electrolyteTier == .heavy && humid.electrolyteTier == .moderate)
        for seconds in [600.0, 900, 1200] {
            let sauna = Session(mode: .sauna, saved: seconds).thermalMetrics()
            let steamRoom = Session(mode: .steam, saved: seconds).thermalMetrics()
            precondition(sauna.electrolyteTier == .moderate && steamRoom.electrolyteTier == .light)
        }
        precondition(ice.fluidML == 0 && ice.electrolyteTier == .none)
        dry.manualAverageBPM = 110
        precondition(dry.thermalMetrics() == hot)
        let high = dry.thermalMetrics(averageBPM: 150)
        precondition(high.strainIndex > hot.strainIndex && high.fluidML > hot.fluidML && high.electrolyteTier == .heavy)
        dry.humidityPct = 95
        precondition(dry.thermalMetrics().strainIndex > hot.strainIndex)
        precondition(dry.thermalMetrics().fluidML < hot.fluidML)
        dry.humidityPct = nil
        dry.temperature = "70°C"
        precondition(dry.thermalMetrics().strainIndex < hot.strainIndex && dry.thermalMetrics().fluidML < hot.fluidML)
        dry.saved = 0
        precondition(dry.thermalMetrics().fluidML == 0 && dry.thermalMetrics().strainIndex == 0)
    }

    private static func trackerInputs() {
        var selection = VenueSelection()
        let preset = VenuePreset.starters[0]
        precondition(selection.select(preset, unit: "C") == "85.0")
        precondition(selection.name == preset.name && selection.humidity == 15)
        precondition(selection.select(preset, unit: "F") == "185")
        var draft = ContrastDraft()
        var record = Session(mode: .contrast)
        precondition(draft.apply(to: &record) && record.contrastEnding == .cold)
        draft.seconds = [300, 60, 120]
        draft.lags = [45, 30]
        precondition(draft.apply(to: &record) && record.contrastEnding == .heat)
        draft.warmRest = true
        precondition(draft.apply(to: &record) && record.contrastEnding == .warmRest)
        let restored = ContrastDraft(record: record)
        precondition(restored.total == 480 && restored.lags == draft.lags && restored.warmRest)
        draft.seconds = [Int.max, 60, 60]
        precondition(!draft.apply(to: &record))
        var cold = Session(date: base, mode: .ice, start: base)
        precondition(cold.coldEntry(at: base) && cold.coldEntry(at: base + 89))
        precondition(!cold.coldEntry(at: base + 90))
        cold.pause(at: base + 10)
        precondition(!cold.coldEntry(at: base + 15))
        let contrast = Session(date: base, mode: .contrast, start: base + 360, saved: 300, splits: [300])
        precondition(contrast.coldEntry(at: base + 370) && !contrast.coldEntry(at: base + 450))
    }

    private static func manualRounds() {
        var session = Session(date: base, mode: .contrast)
        precondition(session.contrastEnding == nil)
        precondition(session.setContrastRounds([600, 120, 300, 60], lags: [45, 20, 90], ending: .cold))
        precondition(session.saved == 1080 && session.splits == [600, 720, 1020, 1080])
        precondition(session.roundDurations == [600, 120, 300, 60] && session.totalTransitionSeconds == 155)
        precondition(session.contrastEnding?.framing.contains("sympathetic") == true)
        precondition(session.manualIntervals.map(\.start) == [base, base + 645, base + 785, base + 1175])
        precondition(session.intervals == nil && session.exposureEnd == base + 1235)
        precondition(session.thermalMetrics().fluidML == Session(mode: .sauna, saved: 900).thermalMetrics().fluidML)
        let before = session
        precondition(!session.setContrastRounds([1, 0], lags: [1], ending: .cold))
        precondition(!session.setContrastRounds([10], lags: [], ending: .cold))
        precondition(!session.setContrastRounds([10, 20], lags: [-1], ending: .cold))
        precondition(!session.setContrastRounds([10, 20], lags: [], ending: .cold))
        precondition(session == before)
        session.intervals = session.manualIntervals
        precondition(session.setContrastRounds([600, 20, 100], lags: [15, 45], ending: .heat))
        precondition(session.exposureEnd == base + 780)
        precondition(session.contrastEnding?.framing.contains("sleep") == true)
        precondition(session.setContrastRounds([600, 20], lags: [15], ending: .warmRest))
        precondition(session.contrastEnding?.rawValue == "warm_rest" && session.contrastEnding?.framing.contains("relaxation") == true)
        session.transitionLags = [Int.max]
        precondition(GuestCompletion(session) == nil)
    }

    private static func timedTransitions() throws {
        var journal = Journal()
        let id = UUID(), host = UUID()
        func apply(_ action: TimerCommand.Action, _ at: TimeInterval) -> Bool {
            let date = base + at
            let command = journal.current?.command(action, at: date)
                ?? TimerCommand(sequence: 1, issuedAt: date, action: action)
            return journal.apply(command, to: id, host: host, at: date)
        }
        precondition(apply(.start(.contrast, rounds: 2), 0))
        precondition(!apply(.beginTransition, 0))
        precondition(apply(.pause, 60) && apply(.resume, 90))
        precondition(apply(.beginTransition, 630) && !apply(.beginTransition, 632))
        journal = try Journal.restore(JSONEncoder().encode(journal))
        precondition(journal.current?.transitionStartedAt == base + 630 && journal.current?.start == nil)
        precondition(journal.current?.stage == .ice && journal.current?.elapsed(base + 675) == 600)
        precondition(journal.current?.hasValidTimeline(finished: false) == true)
        let inTransit = journal
        precondition(apply(.resume, 675))
        precondition(apply(.nextStage, 795) && apply(.beginTransition, 1095))
        precondition(apply(.resume, 1110) && apply(.finish, 1170))
        let run = journal.history[0]
        precondition(run.saved == 1080 && run.roundDurations == [600, 120, 300, 60])
        precondition(run.transitionLags == [45, 0, 15] && run.endingModality == .cold)
        precondition(run.intervals?.map(\.duration) == [60, 540, 420, 60])
        precondition(run.exposureEnd == base + 1170 && run.transitionStartedAt == nil)
        precondition(GuestCompletion(userInfo: GuestCompletion(run)!.userInfo!)?.record == run)

        journal = inTransit
        precondition(apply(.finishWarmRest, 700))
        let rested = journal.history[0]
        precondition(rested.saved == 600 && rested.exposureEnd == base + 630)
        precondition(rested.totalTransitionSeconds == 0 && rested.contrastEnding == .warmRest)
        precondition(GuestCompletion(rested) != nil)
        journal = inTransit
        precondition(apply(.finish, 700))
        precondition(journal.history[0].endingModality == .heat)
    }

    private static func watchVenue() throws {
        let preset = VenuePreset(name: "Club", mode: .steam, temperature: "55°C", humidityPct: 92, notes: "private")
        let command = TimerCommand(sequence: 1, issuedAt: base, action: .start(.steam, rounds: nil), venue: preset)
        let encoded = try JSONEncoder().encode(command)
        precondition(!String(decoding: encoded, as: UTF8.self).contains("private"))
        let decoded = try JSONDecoder().decode(TimerCommand.self, from: encoded)
        var journal = Journal()
        let id = UUID(), host = UUID()
        precondition(journal.apply(decoded, to: id, host: host, at: base))
        let run = journal.current!
        precondition(run.venueName == preset.name && run.temperature == preset.temperature && run.humidityPct == 92)
        for action in [TimerCommand.Action.beginTransition, .finishWarmRest] {
            precondition(!journal.apply(run.command(action, at: base + 1), to: id, host: host, at: base + 1))
        }
        precondition(journal.apply(run.command(.finish, at: base + 60), to: id, host: host, at: base + 60))
        precondition(GuestCompletion(journal.history[0])?.record.venueName == "Club")
    }
}
