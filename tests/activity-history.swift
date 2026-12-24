import Foundation

@main struct ActivitiesTests {
    static func main() {
        precondition(DashboardTab.allCases.map(\.rawValue) == ["Home", "Feed", "Start", "Activities", "Insights"])
        precondition(Set(DashboardTab.allCases.map(\.symbol)).count == 5)
        precondition(ActivityFilter.options.map(\.title) == ["All", "Sauna", "Steam", "Ice", "Contrast"])
        precondition(ActivityFilter.all.records(in: Journal()).isEmpty)

        let date = Date(timeIntervalSince1970: 10_000)
        let sauna = Session(date: date, mode: .sauna, saved: 600)
        let steam = Session(date: date + 600, mode: .steam, saved: 300)
        let ice = Session(date: date + 900, mode: .ice, saved: 120,
                          intervals: [DateInterval(start: date + 900, duration: 120)],
                          temperature: "8°C", venueName: "Plunge", manualAverageBPM: 90, thermalComfort: 4)
        let contrast = Session(date: date + 1_500, mode: .contrast, saved: 720,
                               temperatures: ["Sauna 82°C", "Ice bath 8°C"])
        let latest = Session(date: date + 3_000, mode: .sauna, saved: 580)
        let running = Session(date: date + 4_000, mode: .steam, start: date + 4_000)
        let journal = Journal(current: running, history: [steam, latest, contrast, sauna, ice])
        let expected = [[latest, contrast, ice, steam, sauna], [latest, sauna], [steam], [ice], [contrast]]
        for (filter, records) in zip(ActivityFilter.options, expected) {
            precondition(filter.records(in: journal) == records)
        }
        precondition(ActivityFilter(mode: .ice).records(in: Journal(history: [steam])).isEmpty)
        print("Passed dashboard tab order, newest-first activities and all modality filters")

        let manual = ActivityPreview()
        precondition(manual.details(for: sauna).isEmpty && !manual.hypertrophyAlert)
        precondition(manual.details(for: ice) == "Plunge · 8°C · Manual avg 90 bpm")
        precondition(manual.details(for: contrast) == "Sauna 82°C · Ice bath 8°C")
        let reading = PulseReading(id: UUID(), sourceID: "watch", sourceName: "Watch",
                                   start: ice.date, end: ice.date, bpm: 105, count: 1, userEntered: false)!
        let workout = PostWorkoutContext(workoutType: .traditionalStrengthTraining,
                                         workoutEnd: date, sessionStart: ice.date, mode: ice.mode)
        let pulse = RecapPulse(record: ice, readings: [reading], cutoffs: nil, postWorkout: workout)
        let preview = ActivityPreview(pulse: pulse)
        precondition(preview.details(for: ice) == "Plunge · 8°C · Avg 105 bpm" && preview.hypertrophyAlert)
        print("Passed activity conditions, measured and manual averages, and existing workout guardrail")
    }
}
