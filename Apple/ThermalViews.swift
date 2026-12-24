import Foundation

extension Session {
    func coldEntry(at time: Date) -> Bool {
        start != nil && stage == .ice && (0..<90).contains(elapsed(time) - (splits.last ?? 0))
    }
}

// Preserve the profile's display unit when selecting a preset in another unit.
struct VenueSelection {
    var name: String?
    var humidity: Int?

    mutating func select(_ preset: VenuePreset, unit: String) -> String {
        name = preset.name
        humidity = preset.humidityPct
        let reading = Session(mode: preset.mode, temperature: preset.temperature)
        guard reading.temperatureEntry.unit != unit, let celsius = reading.temperatureCelsius else {
            return reading.temperatureEntry.value
        }
        return String(format: "%.1f", unit == "F" ? celsius * 1.8 + 32 : celsius)
    }

    func preset(mode: Mode, temperature: String) -> VenuePreset? {
        guard name != nil || humidity != nil || !temperature.isEmpty else { return nil }
        return VenuePreset(name: name ?? "", mode: mode, temperature: temperature,
                           humidityPct: humidity ?? mode.defaultHumidityPct)
    }
}

#if os(iOS)
import SwiftUI
import UserNotifications

struct VenuePicker: View {
    let account: String
    let mode: Mode
    let temperature: String
    @Binding var selection: VenueSelection
    let choose: (VenuePreset) -> Void
    @State private var managing = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Menu {
                    ForEach(ThermalStore(account: account).presets) { preset in
                        Button(preset.title) { choose(preset) }
                    }
                    Button("Clear venue") { selection = VenueSelection() }
                } label: {
                    Label(selection.name ?? "Venue preset", systemImage: "mappin.and.ellipse")
                        .font(.headline).multilineTextAlignment(.leading)
                }
                Spacer()
                Button("Manage", systemImage: "slider.horizontal.3") { managing = true }
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            if mode != .ice {
                let humidity = Binding(get: { selection.humidity ?? mode.defaultHumidityPct },
                                       set: { selection.humidity = $0 })
                Stepper("Humidity · \(humidity.wrappedValue)%", value: humidity, in: 0...100)
                    .monospacedDigit()
            }
        }
        .sheet(isPresented: $managing) {
            VenueManager(store: ThermalStore(account: account), mode: mode, temperature: temperature,
                         humidity: selection.humidity ?? mode.defaultHumidityPct, choose: choose) { deleted in
                if deleted.name == selection.name { selection.name = nil }
            }
        }
    }
}

private extension VenuePreset {
    var title: String {
        let details = mode == .ice ? temperature : "\(temperature) / \(humidityPct)%"
        return "\(name) · \(details)"
    }
}

private struct VenueManager: View {
    let store: ThermalStore
    let mode: Mode
    let temperature: String
    let humidity: Int
    let choose: (VenuePreset) -> Void
    let deleted: (VenuePreset) -> Void
    @EnvironmentObject private var journal: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var notes = ""
    @State private var presets: [VenuePreset] = []
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Save current settings") {
                    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let hasTemp = Session(mode: mode, temperature: temperature).temperatureCelsius != nil
                    LabeledContent(mode.rawValue, value: hasTemp ? "\(temperature) · \(humidity)%" : "Enter a temperature on Start")
                    TextField("Venue name", text: $name)
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                    Text("Your profile audience can see preset names and settings. Notes stay private.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if clean.unicodeScalars.count > 80 {
                        Text("Use up to 80 characters for the venue name.").foregroundStyle(.orange)
                    }
                    Button("Save and use preset") {
                        let preset = VenuePreset(name: clean, mode: mode, temperature: temperature,
                                                 humidityPct: humidity, notes: notes.isEmpty ? nil : notes)
                        guard store.save(preset) else { failed = true; return }
                        journal.preferencesChanged()
                        choose(preset)
                        dismiss()
                    }
                    .disabled(!hasTemp || clean.isEmpty || clean.unicodeScalars.count > 80)
                }
                Section("Venues") {
                    ForEach(presets) { preset in
                        Button {
                            choose(preset)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(preset.title, systemImage: preset.mode.icon).foregroundStyle(preset.mode.color)
                                if let notes = preset.notes { Text(notes).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .swipeActions {
                            if !VenuePreset.starters.contains(where: { $0.id == preset.id }) {
                                Button("Delete", role: .destructive) {
                                    guard store.delete(preset.id) else { failed = true; return }
                                    journal.preferencesChanged()
                                    deleted(preset)
                                    presets = store.presets
                                }
                            }
                        }
                    }
                }
            }
            .onAppear { presets = store.presets }
            .alert("Couldn’t update presets. Try again.", isPresented: $failed) { Button("OK") {} }
            .navigationTitle("Venue presets")
            .toolbar { Button("Done") { dismiss() } }
        }
        .tint(.swHeat)
    }
}

#endif

// Stage lengths exclude walks and showers. The ending is derived from the
// last exposure unless the user explicitly adds a warm rest.
struct ContrastDraft {
    var seconds = [600, 120]
    var lags = [60]
    var warmRest = false

    init(record: Session? = nil) {
        guard let record, !record.roundDurations.isEmpty else { return }
        seconds = record.roundDurations.map { max(1, Int($0.rounded())) }
        lags = (0..<(seconds.count - 1)).map { index in
            let gaps = record.transitionLags ?? []
            return gaps.indices.contains(index) ? gaps[index] : 0
        }
        warmRest = record.contrastEnding == .warmRest
    }

    var ending: EndingModality { warmRest ? .warmRest : seconds.count.isMultiple(of: 2) ? .cold : .heat }
    var total: TimeInterval { seconds.reduce(0) { $0 + Double(min(86_400, max(0, $1))) } }
    var valid: Bool {
        total <= 86_400 && seconds.allSatisfy { (1...14400).contains($0) }
            && lags.allSatisfy { (0...3600).contains($0) }
    }

    func apply(to record: inout Session) -> Bool {
        valid && record.setContrastRounds(seconds.map(Double.init), lags: lags, ending: ending)
    }
}

#if os(iOS)
struct ContrastEditor: View {
    @Binding var draft: ContrastDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(draft.seconds.indices, id: \.self) { index in
                let mode: Mode = index.isMultiple(of: 2) ? .sauna : .ice
                if index > 0 {
                    duration("Transition", value: $draft.lags[index - 1], range: 0...3600, step: 15)
                        .foregroundStyle(.secondary)
                }
                duration("\(index + 1) · \(mode.rawValue)", value: $draft.seconds[index], range: 1...14400, step: 30)
                    .foregroundStyle(mode.color)
            }
            HStack {
                Button("Add stage") {
                    draft.lags.append(60)
                    draft.seconds.append(draft.seconds.count.isMultiple(of: 2) ? 600 : 120)
                }.disabled(draft.seconds.count >= 10)
                Spacer()
                Button("Remove last") {
                    draft.seconds.removeLast()
                    draft.lags.removeLast()
                }.disabled(draft.seconds.count <= 1)
            }.buttonStyle(.borderless)
            Toggle("Finish with warm rest", isOn: $draft.warmRest)
            Text("\(clock(draft.total)) exposure · \(draft.ending.label)")
                .font(.footnote.bold()).monospacedDigit()
            if !draft.valid { Text("Check the stage and transition times.").foregroundStyle(.orange) }
        }
    }

    private func duration(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int) -> some View {
        HStack {
            Text(title).font(.subheadline.bold())
            Spacer()
            TextField("Seconds", value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad).frame(width: 65).multilineTextAlignment(.trailing)
                .accessibilityLabel(title + " seconds")
            Text("s").font(.caption)
            Stepper(title, value: value, in: range, step: step).labelsHidden()
        }
        .monospacedDigit()
    }
}

// Local notifications work while the phone is locked. Reschedule from the
// persisted active time after each pause, resume or stage change.
final class ExposureCue: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ExposureCue()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    @MainActor
    func schedule(for run: Session?, enabled: Bool, account: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let id = "exposure-cap." + account
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard enabled, let run, let start = run.start, let minutes = run.timeCapMinutes, (1...240).contains(minutes) else { return true }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            guard granted, !Task.isCancelled else { return false }
            let remaining = start.addingTimeInterval(Double(minutes * 60) - run.saved).timeIntervalSinceNow
            guard remaining > 0 else { return true }
            let content = UNMutableNotificationContent()
            content.title = "Time cap reached"
            content.body = "End your exposure and take a break."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false)
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            return true
        } catch { return false }
    }
}
#endif
