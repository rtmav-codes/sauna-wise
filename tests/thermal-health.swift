import Foundation

@main
enum ThermalHealthTests {
    static let epoch = Date(timeIntervalSince1970: 1_704_067_200)

    static func reading(_ seconds: Double, _ bpm: Double, source: String = "watch") -> PulseReading {
        let time = epoch.addingTimeInterval(seconds)
        return PulseReading(id: UUID(), sourceID: source, sourceName: source, start: time, end: time,
                            bpm: bpm, count: 1, userEntered: false)!
    }

    static func recovery() {
        // An intervening pause makes the correct cooldown origin 900, not 600.
        let active = [DateInterval(start: epoch, duration: 300),
                      DateInterval(start: epoch + 600, duration: 300)]
        let record = Session(date: epoch, mode: .contrast, saved: 600, intervals: active)
        let during = [reading(1, 100), reading(250, 150), reading(480, 199), reading(899, 110)]
        let ten = reading(1495, 105)
        let after = [reading(960, 106), ten, ten, reading(1580, 90), reading(1500, 200, source: "other"),
                     reading(2690, 85), reading(2700, 75), reading(2701, 72), reading(1500, 300)]
        let pulse = RecapPulse(record: record, readings: (during + after).reversed(),
                               cutoffs: ZoneCutoffs(["120"]), restingBPM: 67)
        precondition(pulse.cooldown.map(\.elapsed) == [60, 595, 680, 1790, 1800])
        precondition(pulse.heartRate?.peakBPM == 150 && pulse.heartRate?.sampleCount == 3)
        precondition(pulse.heartRate?.recoveryBPM == 106 && pulse.heartRate?.recoverySeconds == 60)
        precondition(pulse.heartRate?.series.last == [599, 110])
        let recovery = pulse.recovery!
        precondition(recovery.tenMinuteBPM == 105 && recovery.tenMinuteSeconds == 595)
        precondition(recovery.thirtyMinuteBPM == 75 && recovery.thirtyMinuteSeconds == 1800)
        precondition(recovery.dropBPM == 75 && recovery.dropPercent == 50 && recovery.towardBaseline == true)
        let early = RecapPulse(record: record, readings: during + [ten], cutoffs: nil)
        precondition(early.recovery?.dropBPM == 45 && early.recovery?.thirtyMinuteBPM == nil)
        precondition(early.recovery?.towardBaseline == nil)
        let rise = RecapPulse(record: record, readings: during + [reading(2150, 165)],
                              cutoffs: nil, restingBPM: 60)
        precondition(rise.recovery?.tenMinuteBPM == nil && rise.recovery?.towardBaseline == false)
        precondition(rise.recovery?.dropBPM == -15 && rise.recovery?.dropPercent == -10)
        precondition(RecapPulse(record: record, readings: after, cutoffs: nil).recovery == nil)
        let tooEarly = RecapPulse(record: record, readings: during + [reading(1140, 90)], cutoffs: nil)
        precondition(tooEarly.recovery == nil)
        let activeOnly = RecapPulse(record: record, readings: [], cutoffs: nil,
                                    respiration: [(epoch + 5, 18), (epoch + 501, 33), (epoch + 750, 16),
                                                  (epoch + 901, 15), (epoch + 100, .infinity)])
        precondition(activeOnly.respiratoryRate == 17 && activeOnly.heartRate == nil)
        let nearby = RecapPulse(record: record, readings: [], cutoffs: nil,
                                respiration: [(epoch - 50, 14), (epoch + 1021, 20)])
        precondition(nearby.respiratoryRate == 14)
        var running = record
        running.start = epoch + 901
        precondition(RecapPulse.windows(running) == nil)
    }

    static func workouts() {
        for type in PostWorkoutContext.WorkoutType.allCases {
            for mode in Mode.allCases {
                func context(_ gap: TimeInterval) -> PostWorkoutContext? {
                    PostWorkoutContext(workoutType: type, workoutEnd: epoch - gap, sessionStart: epoch, mode: mode)
                }
                let cold = mode == .ice || mode == .contrast
                precondition(context(0)?.triggersHypertrophyAlert == cold)
                precondition(context(3601)?.minutesSinceWorkout == 60)
                precondition(context(14400)?.triggersHypertrophyAlert == cold)
                precondition(context(14400)?.minutesSinceWorkout == 240)
                precondition(context(14400.01) == nil && context(-1) == nil)
                let record = Session(date: epoch, mode: mode, saved: 60,
                                     intervals: [.init(start: epoch, duration: 60)])
                let pulse = RecapPulse(record: record, readings: [], cutoffs: nil, postWorkout: context(3600))
                precondition(pulse.postWorkout?.workoutType == type && pulse.heartRate == nil)
            }
        }
    }

    static func adaptation() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = epoch + 12 * 3600
        var hrv: [HealthValue] = [], resting: [HealthValue] = [], skin: [HealthValue] = []
        var asleep: [DateInterval] = [], awake: [DateInterval] = []
        for day in 0..<28 {
            let date = epoch - Double(day * 86_400)
            let recent = day < 7
            let first = DateInterval(start: date - 3600, duration: 4 * 3600)
            let second = DateInterval(start: date + 4 * 3600, duration: recent ? 4 * 3600 : 3 * 3600)
            asleep.append(contentsOf: [second, first, first, .init(start: date, duration: 600)])
            awake.append(.init(start: first.end, end: second.start))
            hrv.append((date, recent ? 60 : 50))
            hrv.append((first.end + 1, 400))
            hrv.append((date + 11 * 3600, 500))
            resting.append((date, recent ? 55 : 62))
            skin.append((date + 8 * 3600, day == 0 ? 34.5 : 34))
        }
        let history = [Session(date: epoch, mode: .sauna, saved: 1800),
                       Session(date: epoch - 9 * 86_400, mode: .ice, saved: 900),
                       Session(date: epoch - 28 * 86_400, mode: .steam, saved: 3600)]
        let trends = ThermalAdaptation(history: history, hrv: hrv, resting: resting, asleep: asleep,
                                       awake: awake, now: now, calendar: calendar)
        precondition(trends.overnightHRV?.delta == 10 && trends.restingHR?.delta == -7)
        precondition(trends.sleepHours?.recent == 8 && trends.sleepHours?.prior == 7)
        precondition(trends.sleepContinuity!.delta > 0 && trends.weeklyMinutes.delta == 25)
        precondition(trends.association == .recovery)
        let fatigue = ThermalAdaptation(history: history, hrv: resting, resting: hrv.filter {
            calendar.component(.hour, from: $0.time) == 0
        }, asleep: asleep, awake: [], now: now, calendar: calendar)
        precondition(fatigue.association == .fatigue)
        let fortnight = ThermalAdaptation(history: history, hrv: hrv, resting: Array(resting.prefix(14)),
                                          asleep: asleep, awake: [], now: now, calendar: calendar)
        precondition(fortnight.restingHR?.delta == -7 && fortnight.association == nil)
        let sparse = ThermalAdaptation(history: history, hrv: hrv, resting: [], asleep: [], awake: [],
                                       now: now, calendar: calendar)
        precondition(sparse.overnightHRV == nil && sparse.restingHR == nil && sparse.sleepHours == nil)
        precondition(sparse.association == nil)
        precondition(sleepingSkinDeltaC(skin, before: now, calendar: calendar) == 0.5)
        precondition(sleepingSkinDeltaC(Array(skin.prefix(5)), before: now, calendar: calendar) == nil)
        precondition(sleepingSkinDeltaC(skin, before: now + 2 * 86_400, calendar: calendar) == nil)
        precondition(sleepingSkinDeltaC(skin, before: epoch, calendar: calendar) == 0)
    }

    static func main() {
        recovery()
        workouts()
        adaptation()
        print("Passed cooldown, workout timing, breathing, sleeping skin and adaptation checks")
    }
}
