import Foundation

struct RecapAnalysis: Hashable {
    let count: Int
    let mode: String
    let duration: String
    let seconds: Int
    let averageSeconds: Int?
    let comparison: String

    init(record: Session, history: [Session], format: (TimeInterval) -> String) {
        let previous = history.filter { $0.mode == record.mode && $0.id != record.id && $0.date < record.date }
        count = previous.count + 1
        mode = record.mode.rawValue.lowercased()
        duration = format(record.saved)
        seconds = Int(record.saved)
        guard !previous.isEmpty else {
            averageSeconds = nil
            comparison = "was your first recorded session in this mode."
            return
        }
        let mean = previous.reduce(0) { $0 + $1.saved } / Double(previous.count)
        averageSeconds = Int(mean)
        // Use the same whole seconds as the displayed clocks, even across minute boundaries.
        let difference = Int(record.saved) - Int(mean)
        if difference == 0 {
            comparison = "matched your previous average."
        } else {
            let direction = difference > 0 ? "longer" : "shorter"
            comparison = "was \(format(Double(abs(difference)))) \(direction) than your previous average of \(format(mean))."
        }
    }

    var facts: String {
        count == 1 ? "This is your first recorded \(mode) session." : "Your session " + comparison
    }
}

#if os(iOS) || os(macOS)
struct SummarySection: Equatable {
    let heading: String?
    let text: String

    // Preserve line breaks within each section and keep unheaded paragraphs.
    static func parse(_ response: String) -> [Self] {
        response.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "\n", maxSplits: 1)
            guard let first = lines.first else { return nil }
            if lines.count == 2, first.count <= 64 {
                return Self(heading: String(first), text: String(lines[1]))
            }
            return Self(heading: nil, text: block)
        }
    }
}
#endif

#if os(iOS) || os(watchOS)
import SwiftUI

struct Recap: View {
    let record: Session
    let history: [Session]
    let done: () -> Void
    #if os(iOS)
    @EnvironmentObject private var recaps: RecapResults
    @EnvironmentObject private var store: JournalStore
    #endif

    var body: some View {
        let analysis = RecapAnalysis(record: record, history: history, format: clock)
        #if os(iOS)
        Section {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    SWModeBadge(mode: record.mode)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.mode.rawValue).font(.title3.bold())
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 32) { metrics }
                    VStack(alignment: .leading, spacing: 12) { metrics }
                }
                if let readings = record.temperatures, readings.count > 1 {
                    Text(readings.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                }
                Divider()
                Text("Session \(analysis.count) in this mode")
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .swCard()
            .swCardRow()
        } header: {
            Text("Session complete").swEyebrow()
        }
        let snapshot = recaps.snapshot(for: record.id)
        let tracking = store.journal.current != nil || store.journal.handoff != nil
        if let workout = snapshot?.pulse.postWorkout {
            WorkoutTimingCard(context: workout)
        }
        Section {
            if let snapshot {
                RecapPulseView(pulse: snapshot.pulse)
                    .privacySensitive()
            } else if tracking {
                Text("Health readings and AI summary will refresh after your timer ends.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView("Loading heart rate…").tint(Color.swHeat)
            }
            if snapshot?.pulse.heartRate == nil {
                ManualHeartRate(record: record).id(record.id)
            }
        } header: {
            Text("Heart rate").swEyebrow()
        }
        .listRowBackground(Color.swSurface)
        ComfortCard(record: record)
        SessionNotes(record: record).id(record.id)
        if !tracking {
            SummaryPanel(analysis: analysis, snapshot: snapshot) { recaps.retry += 1 }
        }
        ExposureCards(record: record, pulse: snapshot?.pulse)
        if record.mode == .contrast { ContrastRecap(record: record) }
        Section {
            Button("Return to main menu", action: done)
                .buttonStyle(SWPrimaryButtonStyle())
                .swCardRow()
        }
        #else
        Section("Session complete") {
            WatchSessionSummary(record: record, isHistory: false)
                .watchRow()
            #if !TIMER_ONLY
            if let intervals = record.intervals {
                VStack(alignment: .leading, spacing: 8) {
                    SessionPulse(intervals: intervals)
                }
                .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: .watchHeat))
                .watchCard()
                .watchRow()
            }
            #endif
        }
        if !record.splits.isEmpty {
            Section("Stages") {
                VStack(spacing: 8) {
                    ForEach(record.splits.indices, id: \.self) { index in
                        let start = index == 0 ? 0 : record.splits[index - 1]
                        let mode: Mode = index.isMultiple(of: 2) ? .sauna : .ice
                        if index != 0 { Divider() }
                        HStack(spacing: 4) {
                            Label(mode.rawValue, systemImage: mode.icon)
                                .foregroundStyle(mode.watchAccent)
                            Spacer(minLength: 0)
                            Text(clock(record.splits[index] - start))
                                .font(.headline.monospacedDigit())
                                .layoutPriority(1)
                        }
                        .font(.caption.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .accessibilityElement(children: .combine)
                    }
                }
                .watchCard()
                .watchRow()
            }
        }
        Section("Session analysis · Calculated") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Session \(analysis.count) in this mode")
                    .font(.footnote.bold().monospacedDigit())
                Text(analysis.facts)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .watchCard()
            .watchRow()
        }
        Button("Return to main menu", action: done)
            .buttonStyle(WatchPillStyle(fill: record.mode.watchAccent))
            .watchRow()
        #endif
    }

    #if os(iOS)
    @ViewBuilder private var metrics: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Duration").swEyebrow()
            Text(clock(record.saved))
                .font(.largeTitle.bold().monospacedDigit())
                .foregroundStyle(record.mode.color)
        }
        if !record.temperature.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Temperature").swEyebrow()
                Text(record.temperature).font(.largeTitle.bold().monospacedDigit())
            }
        }
    }
    #endif
}
#endif

#if os(watchOS)
struct WatchSessionSummary: View {
    let record: Session
    var isHistory = true

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Label(record.mode.rawValue, systemImage: record.mode.icon)
                    .font(.footnote.bold())
                    .foregroundStyle(record.mode.watchAccent)
                if isHistory {
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { metrics }
                VStack(alignment: .leading, spacing: 3) { metrics }
            }
            Text(record.date.formatted())
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
            if isHistory && !record.splits.isEmpty {
                Text(record.splits.count == 1 ? "1 stage" : "\(record.splits.count) stages")
                    .font(.caption2.bold().monospacedDigit())
            }
        }
        .multilineTextAlignment(.leading)
        .watchCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var metrics: some View {
        Text(clock(record.saved))
            .font(isHistory ? .title2.bold() : .largeTitle.bold())
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .foregroundStyle(.white)
        if !record.temperature.isEmpty {
            Label(record.temperature, systemImage: "thermometer.medium")
                .font(.footnote.bold().monospacedDigit())
                .foregroundStyle(record.mode.watchAccent)
        }
    }
}
#endif

#if os(iOS)
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import UIKit

struct WorkoutComposer: View {
    private let item: Session
    private let publish: (String, String, Data?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var caption = ""
    @State private var visibility = "followers"
    @State private var selection: PhotosPickerItem?
    @State private var photo: Data?
    @State private var photoFailed = false
    @State private var published = false

    init(item: Session, post: Community.Post?, defaultAudience: String,
         publish: @escaping (String, String, Data?) -> Void) {
        self.item = item
        self.publish = publish
        _caption = State(initialValue: post?.caption ?? "")
        _visibility = State(initialValue: post?.visibility ?? defaultAudience)
        _photo = State(initialValue: post?.photo)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        SWModeBadge(mode: item.mode)
                        LabeledContent {
                            Text(clock(item.saved))
                                .font(.title2.bold().monospacedDigit())
                                .foregroundStyle(item.mode.color)
                        } label: {
                            Text(item.mode.rawValue).font(.headline)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)

                    if let venue = item.venueName, !venue.isEmpty { LabeledContent("Venue", value: venue) }
                    if let temperature = item.recordedTemperature { LabeledContent("Temperature", value: temperature) }
                    if let humidity = item.humidityPct { LabeledContent("Humidity", value: "\(humidity)%") }
                    TextField("How did it feel?", text: $caption, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityLabel("Caption")
                    if caption.unicodeScalars.count > 400 {
                        Text("Use up to 400 characters.").font(.footnote).foregroundStyle(.orange)
                    }

                    photoControls
                } header: {
                    Text("Post preview").swEyebrow()
                }
                .listRowBackground(Color.swSurface)

                Section {
                    Picker("Audience", selection: $visibility) {
                        Text("Followers").tag("followers")
                        Text("Public").tag("public")
                    }
                    .pickerStyle(.segmented)
                    Label(visibility == "public" ? "Anyone on SaunaWise can see this post." :
                          "Only people who follow you can see this post.",
                          systemImage: visibility == "public" ? "globe" : "person.2")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("Audience").swEyebrow()
                }
                .listRowBackground(Color.swSurface)
            }
            .swList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Workout post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Publish") {
                        guard !published, selection == nil else { return }
                        published = true
                        publish(caption.trimmingCharacters(in: .whitespacesAndNewlines), visibility, photo)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .tint(Color.swHeat)
                    .disabled(selection != nil || published || caption.unicodeScalars.count > 400)
                }
            }
            .task(id: selection) {
                guard let selected = selection else { return }
                photoFailed = false
                let data = await Self.preparePhoto(selected)
                guard !Task.isCancelled, selected == selection else { return }
                if let data {
                    photo = data
                } else {
                    photoFailed = true
                }
                selection = nil
            }
        }
    }

    @ViewBuilder private var photoControls: some View {
        if let photo, let image = UIImage(data: photo) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Attached photo")
        }
        if selection != nil {
            HStack {
                ProgressView("Preparing photo…")
                Spacer()
                Button("Cancel") { selection = nil }
                    .buttonStyle(.borderless)
            }
        } else {
            PhotosPicker(selection: $selection, matching: .images) {
                Label(photo == nil ? "Add photo" : "Change photo", systemImage: "photo")
            }
            if photo != nil {
                Button("Remove photo", systemImage: "trash", role: .destructive) {
                    photo = nil
                    photoFailed = false
                }
            }
            if photoFailed {
                Label("Couldn’t load that photo. Try another image.", systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private nonisolated static func preparePhoto(_ selected: PhotosPickerItem) async -> Data? {
        guard let data = try? await selected.loadTransferable(type: Data.self),
              !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        // Encode the oriented pixels without copying the original photo's location metadata.
        let output = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        // Leave space for the data URI prefix and base64 expansion.
        return CGImageDestinationFinalize(destination) && output.length <= 1_572_843 ? output as Data : nil
    }
}
#endif

#if os(iOS)
private extension JournalStore {
    // Merge edits into the current journal, including Watch imports that
    // arrived while the detail sheet was open.
    func edit(_ id: UUID, change: (inout Session) -> Void) -> Bool {
        var updated = journal
        guard let index = updated.history.firstIndex(where: { $0.id == id }) else { return false }
        change(&updated.history[index])
        updated.history.sort { $0.date > $1.date }
        return save(updated)
    }
}

private struct SessionNotes: View {
    let record: Session
    @EnvironmentObject private var store: JournalStore
    @State private var draft: String?
    @State private var failed = false

    var body: some View {
        Section("Private notes") {
            TextField("Add a note", text: Binding(get: { draft ?? record.notes ?? "" }, set: { draft = $0 }),
                      axis: .vertical)
                .lineLimit(1...6)
            if let text = draft {
                if text.unicodeScalars.count > 160 { Text("Use up to 160 characters.").foregroundStyle(.orange) }
                Button("Save note") {
                    failed = !store.edit(record.id) { $0.notes = text }
                    if !failed { draft = nil }
                }
                .disabled(text.unicodeScalars.count > 160)
            }
            if failed { Text("Couldn’t save note. Try again.").foregroundStyle(.orange) }
        }
        .privacySensitive()
        .listRowBackground(Color.swSurface)
    }
}

private struct ManualHeartRate: View {
    let record: Session
    @EnvironmentObject private var store: JournalStore
    @State private var value = ""
    @State private var failed = false

    var body: some View {
        DisclosureGroup(record.manualAverageBPM.map { "Manual average · \($0) bpm" } ?? "Add manual heart rate") {
            HStack {
                TextField("Average bpm", text: $value).keyboardType(.numberPad)
                Button("Save") {
                    failed = !store.edit(record.id) { $0.manualAverageBPM = Int(value) }
                }
                .disabled(!value.isEmpty && !(30...240).contains(Int(value) ?? 0))
                .buttonStyle(.borderless)
            }
            Text("Used for estimates until Apple Health readings arrive. Enter 30–240 bpm or clear to remove.")
                .font(.caption).foregroundStyle(.secondary)
            if failed { Text("Couldn’t save heart rate. Try again.").foregroundStyle(.orange) }
        }
        .font(.footnote)
        .onAppear { value = record.manualAverageBPM.map(String.init) ?? "" }
        .privacySensitive()
    }
}

private struct ComfortCard: View {
    let record: Session
    @EnvironmentObject private var store: JournalStore
    @State private var failed = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 4) {
                    ForEach(ThermalComfort.allCases, id: \.rawValue) { score in
                        let selected = score.rawValue == record.thermalComfort
                        Button {
                            failed = !store.edit(record.id) { $0.thermalComfort = score.rawValue }
                        } label: {
                            VStack(spacing: 6) {
                                Text("\(score.rawValue)").font(.headline)
                                    .foregroundStyle(selected ? Color.black : Color.primary)
                                    .frame(width: 42, height: 42)
                                    .background(selected ? Color.swHeat : Color.swRaised, in: Circle())
                                Text(score.label).font(.caption2.weight(.medium))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Divider()
                Picker("Mood", selection: Binding(get: { record.moodTag ?? "" }, set: { tag in
                    failed = !store.edit(record.id) { $0.moodTag = tag.isEmpty ? nil : tag }
                })) {
                    Text("Optional").tag("")
                    ForEach(["Calm", "Energized", "Stressed", "Drained"], id: \.self) { Text($0) }
                }
                .pickerStyle(.menu)
                if failed { Text("Couldn’t save check-in. Try again.").font(.caption).foregroundStyle(.orange) }
            }
            .swCard().privacySensitive().swCardRow()
        } header: { Text("Thermal comfort").swEyebrow() }
    }
}

private struct WorkoutTimingCard: View {
    let context: PostWorkoutContext

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label(context.triggersHypertrophyAlert ? "Hypertrophy alert" : "Recent workout", systemImage: "dumbbell.fill")
                    .font(.headline).foregroundStyle(Color.swHeat)
                Text("\(context.workoutType.label) · \(context.minutesSinceWorkout) min before this session")
                    .font(.subheadline.bold().monospacedDigit())
                if context.triggersHypertrophyAlert {
                    Text("If you lifted, regular cold immersion soon afterward may reduce muscle growth and strength gains. Consider separating cold sessions from strength training.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .swCard().privacySensitive().swCardRow()
        }
    }
}

private struct ExposureCards: View {
    let record: Session
    let pulse: RecapPulse?
    @EnvironmentObject private var settings: PulseSettings

    var body: some View {
        let estimate = record.thermalMetrics(averageBPM: pulse?.heartRate?.averageBPM)
        Section {
            metric("Environmental strain", icon: "thermometer.medium",
                   value: "\(estimate.strainIndex) · \(estimate.strainLabel.capitalized)", color: record.mode.color) {
                Text(environment).font(.subheadline.bold())
                if record.mode == .steam || (record.mode != .ice && record.effectiveHumidityPct >= 60) {
                    Text("High humidity slows sweat evaporation and can increase strain, even at lower temperatures.")
                }
                if record.mode == .contrast && record.splits.isEmpty {
                    Text("No stages recorded. Estimates assume equal heat and cold exposure.")
                }
                Text(pulse?.heartRate == nil && record.manualAverageBPM == nil
                     ? "Estimated from time and conditions without a heart rate adjustment."
                     : "Estimated from exposure time, conditions and average heart rate.")
            }
            metric("Fluid & electrolytes", icon: "drop.fill",
                   value: String(format: "%d mL · %.1f fl oz", estimate.fluidML, estimate.fluidOz), color: Mode.ice.color) {
                if record.mode != .ice {
                    Text("\(estimate.electrolyteTier.rawValue.capitalized) replacement")
                        .font(.subheadline.bold())
                    Text(record.mode == .steam
                         ? "This estimate assumes less fluid loss in steam than in dry heat."
                         : "This estimate assumes greater sweat loss in dry heat than in steam.")
                }
                Text(estimate.electrolyteTier.guidance)
                Text("Sweat loss varies. This estimate is for comparison only.")
            }
            if let breathing = pulse?.respiratoryRate {
                metric("Respiratory rate", icon: "lungs.fill",
                       value: String(format: "%.1f breaths/min", breathing), color: .mint) {
                    Text(pulse?.respiratoryWindowLabel ?? "Around this session")
                    if record.mode == .ice || record.mode == .contrast {
                        Text("Cold entry can briefly speed breathing. An average can miss this change.")
                    }
                }
            }
            if let change = pulse?.skinTemperatureDeltaC {
                let fahrenheit = settings.temperatureUnit == "F"
                let delta = String(format: "%+.1f°%@", change * (fahrenheit ? 1.8 : 1), fahrenheit ? "F" : "C")
                metric("Sleeping skin temperature", icon: "moon.stars.fill",
                       value: delta + " vs baseline", color: .mint) {
                    Text("Relative change at the wrist during sleep before this session compared with prior nights.")
                }
            }
        } header: { Text("Thermal exposure").swEyebrow() }
    }

    private var environment: String {
        var parts = [String]()
        if let name = record.venueName, !name.isEmpty { parts.append(name) }
        if record.mode == .contrast { parts.append("Heat stages") }
        let fahrenheit = settings.temperatureUnit == "F"
        let c = record.mode.defaultTemperatureCelsius
        let fallback = String(format: "%.0f°%@ assumed", fahrenheit ? c * 1.8 + 32 : c, fahrenheit ? "F" : "C")
        parts.append(record.temperatureCelsius == nil ? fallback : record.temperature)
        let qualifier = record.humidityPct == nil ? " assumed" : ""
        parts.append(record.mode == .ice ? "Water" : "\(record.effectiveHumidityPct)% humidity" + qualifier)
        return parts.joined(separator: " · ")
    }

    private func metric<Detail: View>(_ title: String, icon: String, value: String, color: Color,
                                      @ViewBuilder detail: () -> Detail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.subheadline.bold()).foregroundStyle(color)
            Text(value).font(.title2.bold().monospacedDigit())
            VStack(alignment: .leading, spacing: 6) { detail() }
                .font(.footnote).foregroundStyle(.secondary)
        }
        .swCard().privacySensitive().swCardRow()
    }
}

private struct ContrastRecap: View {
    let record: Session
    @EnvironmentObject private var store: JournalStore
    @State private var editing = false
    @State private var draft = ContrastDraft()
    @State private var failed = false

    var body: some View {
        let durations = record.roundDurations
        Section {
            VStack(alignment: .leading, spacing: 12) {
                if let ending = record.contrastEnding {
                    Text("Ended on \(ending.label.lowercased())").font(.title3.bold())
                    Text(ending.framing).font(.footnote).foregroundStyle(.secondary)
                }
                if record.transitionLags != nil {
                    LabeledContent("Transition lag", value: clock(Double(record.totalTransitionSeconds)))
                        .font(.headline.monospacedDigit())
                } else {
                    Text("No transitions recorded").foregroundStyle(.secondary)
                }
                ForEach(durations.indices, id: \.self) { index in
                    let mode: Mode = index.isMultiple(of: 2) ? .sauna : .ice
                    LabeledContent {
                        Text(clock(durations[index])).font(.headline.monospacedDigit())
                    } label: {
                        Label("\(index + 1) · \(mode.rawValue)", systemImage: mode.icon).foregroundStyle(mode.color)
                    }
                    if let lags = record.transitionLags, lags.indices.contains(index) {
                        LabeledContent("Transition", value: clock(Double(lags[index])))
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if record.timeline == nil {
                    Button("Edit stages") { draft = ContrastDraft(record: record); editing = true }
                        .buttonStyle(.borderless)
                }
            }
            .swCard().swCardRow()
        } header: { Text("Contrast stages").swEyebrow() }
        .sheet(isPresented: $editing) {
            NavigationStack {
                Form {
                    ContrastEditor(draft: $draft)
                    if failed { Text("Couldn’t save stages. Check the times and try again.") }
                }
                .navigationTitle("Edit stages")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            var updated = record
                            let end = record.intervals?.last?.end
                            guard draft.apply(to: &updated) else { failed = true; return }
                            if let end {
                                updated.date = end.addingTimeInterval(-updated.saved - Double(updated.totalTransitionSeconds))
                                updated.intervals = updated.manualIntervals
                            }
                            failed = !store.edit(record.id) { $0 = updated }
                            if !failed { editing = false }
                        }.disabled(!draft.valid)
                    }
                }
            }
        }
    }
}
#endif
