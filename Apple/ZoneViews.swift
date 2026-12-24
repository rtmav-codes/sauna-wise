#if canImport(Combine)
import Combine
import Foundation

/// Profile settings persist locally. Health access lasts for this dashboard only.
@MainActor
final class PulseSettings: ObservableObject {
    private let account: String
    private let defaults: UserDefaults
    private let file: ZoneFile?
    @Published private(set) var estimate: AgeWeightZones?
    @Published private(set) var manualCutoffs: ZoneCutoffs?
    @Published private(set) var loadFailed = false
    @Published private(set) var requestedHealth = false
    private(set) var healthRequest: Task<Void, Never>?
    @Published private(set) var requestingHealth = false
    @Published private(set) var healthRequestFailed = false
    @Published private(set) var metricsRequestID: UUID?
    #if os(iOS)
    @Published private(set) var recapRevision = 0
    func recapReadingsDidChange() { recapRevision += 1 }
    #endif

    var temperatureUnit: String { defaults.string(forKey: "unit" + account) ?? "C" }

    // A locked or corrupt file may contain an override. Only fall back to the
    // profile estimate when we know there are no saved cutoffs.
    var cutoffs: ZoneCutoffs? {
        loadFailed ? nil : manualCutoffs ?? estimate?.cutoffs
    }

    init(account: String, directory: URL = .applicationSupportDirectory, defaults: UserDefaults = .standard) {
        self.account = account
        self.defaults = defaults
        file = ZoneFile(account: account, directory: directory)
        reload()
    }

    deinit { healthRequest?.cancel() }

    // The timer row can disappear while the system sheet is open. Own the
    // request here so a redraw or pause cannot cancel it or start a second one.
    func requestHealth(includingMetrics: Bool = false,
                       authorize: @escaping @MainActor () async throws -> Void) {
        guard healthRequest == nil else { return }
        healthRequestFailed = false
        requestingHealth = true
        healthRequest = Task { [weak self] in
            defer {
                self?.healthRequest = nil
                self?.requestingHealth = false
            }
            do {
                try Task.checkCancellation()
                try await authorize()
                try Task.checkCancellation()
                self?.requestedHealth = true
                if includingMetrics { self?.metricsRequestID = UUID() }
            } catch {
                self?.healthRequestFailed = true
            }
        }
    }

    // A timer, the completion preload and the visible recap may all start
    // together. Join the dashboard's in-flight permission check or prompt.
    func prepareHeartRate(authorize: @escaping @MainActor () async throws -> Void) async -> Bool {
        guard file != nil, !Task.isCancelled else { return false }
        if !requestedHealth {
            requestHealth(authorize: authorize)
            await healthRequest?.value
        }
        return requestedHealth && !Task.isCancelled
    }

    func reload() {
        estimate = file == nil ? nil : AgeWeightZones.load(account: account, defaults: defaults)
        do {
            manualCutoffs = try file?.load()
            loadFailed = file == nil
        } catch {
            manualCutoffs = nil
            loadFailed = true
        }
    }

    func save(_ value: ZoneCutoffs?) -> Bool {
        guard let file else { return false }
        do {
            try file.save(value)
            manualCutoffs = value
            loadFailed = false
            return true
        } catch {
            return false
        }
    }
}
#endif

#if os(iOS) || os(watchOS)
import SwiftUI

#if os(watchOS)
extension Color {
    // Spread custom zone counts over the same scale as the five estimated zones.
    static func watchZone(index: Int, count: Int) -> Color {
        let palette: [Color] = [.watchIce, .mint, .yellow, .orange, .watchHeat]
        let fraction = Double(index) / Double(max(1, count - 1))
        return palette[Int((fraction * Double(palette.count - 1)).rounded())]
    }
}
#endif

struct ZoneSettingsLink: View {
    @EnvironmentObject private var settings: PulseSettings

    var body: some View {
        NavigationLink {
            ZoneEditor(cutoffs: settings.cutoffs)
        } label: {
            #if os(iOS)
            HStack(spacing: 12) {
                Image(systemName: "heart.text.square")
                    .font(.title2).foregroundStyle(Color.swHeat)
                    .frame(width: 42, height: 42)
                    .background(Color.swHeat.opacity(0.13), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Heart rate zones").font(.headline)
                    status.foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.vertical, 6)
            #else
            VStack(alignment: .leading, spacing: 3) {
                Label("Heart rate zones", systemImage: "heart.text.square")
                    .font(.footnote.bold())
                    .foregroundStyle(Color.watchHeat)
                status.monospacedDigit().foregroundStyle(.secondary)
            }
            .watchCard()
            #endif
        }
        #if os(watchOS)
        .buttonStyle(.plain)
        .watchRow()
        #endif
    }

    @ViewBuilder private var status: some View {
        if settings.loadFailed {
            Text("Settings unavailable").font(.caption)
        } else if let manual = settings.manualCutoffs {
            Text("\(manual.fields.count + 1) zones · Manual").font(.caption)
        } else if settings.estimate != nil {
            Text("5 zones · Age & weight").font(.caption)
        } else {
            Text("Off · Set cutoffs or preview").font(.caption)
        }
    }
}

private struct ZoneEditor: View {
    private struct Field: Identifiable {
        let id: Int
        var value: String
    }

    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var fields: [Field]
    @State private var confirmingClear = false
    @State private var saveFailed = false

    init(cutoffs: ZoneCutoffs?) {
        _fields = State(initialValue: Self.fields(for: cutoffs))
    }

    private static func fields(for cutoffs: ZoneCutoffs?) -> [Field] {
        (cutoffs?.fields ?? [""]).enumerated().map { Field(id: $0.offset, value: $0.element) }
    }

    private func commit(_ value: ZoneCutoffs?) {
        if settings.save(value) { dismiss() }
        else { saveFailed = true }
    }

    private var canClear: Bool {
        settings.manualCutoffs != nil || settings.loadFailed
    }

    private var surface: Color {
        #if os(iOS)
        .swSurface
        #else
        .watchSurface
        #endif
    }

    private func estimatedZones(_ estimate: AgeWeightZones) -> some View {
        let cutoffs = estimate.cutoffs
        return Section("Age & weight") {
            VStack(alignment: .leading, spacing: 6) {
                Label("Estimated max HR", systemImage: "heart.fill")
                    .font(.subheadline.bold())
                    #if os(iOS)
                    .foregroundStyle(Color.swHeat)
                    #else
                    .foregroundStyle(Color.watchHeat)
                    #endif
                Text("\(estimate.maxHR, format: .number.precision(.fractionLength(0...2))) bpm")
                    .font(.title2.bold().monospacedDigit())
                Text("These estimates use your age and weight. They are not medical advice.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .privacySensitive()
            ForEach(0...cutoffs.fields.count, id: \.self) { index in
                LabeledContent("Zone \(index + 1)", value: cutoffs.range(for: index))
                    .font(.subheadline.monospacedDigit())
                    .privacySensitive()
                    #if os(watchOS)
                    .foregroundStyle(Color.watchZone(index: index, count: cutoffs.fields.count + 1))
                    #endif
            }
            if canClear {
                Button("Use age & weight zones") { confirmingClear = true }
                    #if os(iOS)
                    .buttonStyle(SWPrimaryButtonStyle())
                    #else
                    .buttonStyle(WatchPillStyle(fill: .watchHeat))
                    .watchRow()
                    #endif
            } else {
                Label("Using age & weight zones", systemImage: "checkmark.circle.fill")
                    .font(.footnote.bold())
            }
        }
        .listRowBackground(surface)
    }

    var body: some View {
        let entries = fields.map(\.value)
        let draft = ZoneCutoffs(entries, decimalSeparator: locale.decimalSeparator ?? ".")
        Form {
            if let estimate = settings.estimate { estimatedZones(estimate) }
            Section("Your cutoffs") {
                #if TIMER_ONLY
                Text("Apple Health is off in this build. Only the synthetic preview is available.")
                    .font(.footnote)
                #endif
                Text("Enter positive bpm values in increasing order. Each cutoff starts the next zone.")
                    .font(.footnote)
                if settings.estimate != nil {
                    Text("Saving manual cutoffs keeps them fixed when your age or weight changes.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach($fields) { $field in
                    TextField("Cutoff \(field.id + 1) (bpm)", text: $field.value)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .font(.headline.monospacedDigit())
                        .privacySensitive()
                }
                Button("Add cutoff") { fields.append(Field(id: fields.count, value: "")) }
                    .disabled(draft == nil)
                if fields.count > 1 {
                    Button("Remove last cutoff") { fields.removeLast() }
                }
                if draft == nil && entries != [""] {
                    Text("Check for empty fields, invalid numbers or cutoffs out of order.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .listRowBackground(surface)
            Section {
                #if os(iOS)
                Text("Recaps use this profile’s cutoffs. Each AI summary includes numeric zone boundaries and estimated time by zone.")
                    .font(.footnote)
                #else
                Text("Cutoffs stay with this profile on this device.").font(.footnote)
                #endif
                #if !TIMER_ONLY
                Text("Saving updates zones for available Apple Health readings in timers and past recaps.")
                    .font(.footnote)
                #endif
                if settings.loadFailed {
                    Text("Couldn’t read saved cutoffs. Zones are off.").font(.caption)
                    Button("Try again") {
                        settings.reload()
                        fields = Self.fields(for: settings.cutoffs)
                    }
                }
                Button("Save zones") {
                    if let draft { commit(draft) }
                }.disabled(draft == nil)
                #if os(iOS)
                .buttonStyle(SWPrimaryButtonStyle())
                #else
                .buttonStyle(WatchPillStyle(fill: .watchHeat))
                .watchRow()
                #endif
                if canClear {
                    Button("Clear zones", role: .destructive) { confirmingClear = true }
                }
                if saveFailed { Text("Couldn’t update zones. Try again.").font(.caption) }
            }
            .listRowBackground(surface)
            Section("Local preview · Synthetic") {
                Text("Try cutoffs without saving. These sample values are made up.").font(.footnote)
                if let report = PulseReport.syntheticPreview {
                    let values = report.samples.map { $0.bpm.formatted() }.joined(separator: ", ")
                    Text("Synthetic bpm · \(values)").font(.caption)
                    if let draft, let last = report.samples.last, let counts = report.counts(for: draft) {
                        Text("Last example · \(last.bpm.formatted()) bpm")
                        ZoneReadout(cutoffs: draft, bpm: last.bpm)
                        ZoneDistribution(cutoffs: draft, counts: counts, title: "Synthetic readings by zone")
                    }
                }
            }
            .listRowBackground(surface)
            .monospacedDigit()
        }
        .alert("Remove saved cutoffs?", isPresented: $confirmingClear) {
            Button("Clear zones", role: .destructive) { commit(nil) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(settings.estimate == nil ? "This turns off heart rate zones." :
                    "Your zones will follow your age and weight.")
        }
        .navigationTitle("Heart rate zones")
        #if os(iOS)
        .swList()
        .scrollDismissesKeyboard(.immediately)
        #else
        .scrollContentBackground(.hidden)
        .background(Color.black)
        #endif
    }
}

struct ZoneReadout: View {
    let cutoffs: ZoneCutoffs
    let bpm: Double

    var body: some View {
        if let zone = cutoffs.zones.zoneIndex(for: bpm) {
            Text("Zone \(zone + 1) · \(cutoffs.range(for: zone))")
                .font(.footnote.bold()).privacySensitive()
                #if os(watchOS)
                .monospacedDigit()
                .foregroundStyle(Color.watchZone(index: zone, count: cutoffs.fields.count + 1))
                #endif
        }
    }
}

struct ZoneDistribution: View {
    let cutoffs: ZoneCutoffs
    let counts: [Int]
    let title: String

    var body: some View {
        let total = counts.reduce(0, +)
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ForEach(counts.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 3) {
                    #if os(watchOS)
                    let color = Color.watchZone(index: index, count: counts.count)
                    HStack(spacing: 3) {
                        Text("Zone \(index + 1)").foregroundStyle(color)
                        Spacer(minLength: 0)
                        Text("\(counts[index]) of \(total)")
                    }
                    .font(.caption.bold().monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    Text(cutoffs.range(for: index))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(counts[index]), total: Double(total))
                        .progressViewStyle(.linear).tint(color).accessibilityHidden(true)
                    #else
                    HStack {
                        Text("Zone \(index + 1)").bold()
                        Spacer()
                        Text("\(counts[index]) of \(total)").monospacedDigit()
                    }
                    Text(cutoffs.range(for: index)).foregroundStyle(.secondary)
                    ProgressView(value: Double(counts[index]), total: Double(total))
                        .progressViewStyle(.linear).tint(Color.swHeat).accessibilityHidden(true)
                        .padding(.vertical, 4)
                    #endif
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
            }
            Text("Individual readings can’t tell us time in each zone.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .privacySensitive()
    }
}
#endif

#if os(iOS)
struct ReadinessCard: View {
    let account: String
    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.scenePhase) private var phase
    @State private var day = Date()
    @State private var sleep = 0
    @State private var soreness = 0
    @State private var energy = 0
    @State private var saved = false
    @State private var failed = false

    private var store: ThermalStore { ThermalStore(account: account) }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(day.formatted(date: .abbreviated, time: .omitted)).font(.headline)
                    Spacer()
                    if saved { Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.mint) }
                }
                rating("Sleep quality", value: $sleep)
                rating("Soreness", value: $soreness)
                rating("Mood & energy", value: $energy)
                Text("1 is low and 5 is high. Higher soreness means more discomfort.")
                    .font(.caption).foregroundStyle(.secondary)
                if failed { Text("Couldn’t save check-in. Try again.").font(.footnote) }
            }
            .swCard()
            .privacySensitive()
            .swCardRow()
            .onAppear { load() }
            .onChange(of: phase) { _, state in
                if state == .active && !Calendar.current.isDateInToday(day) { load() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in load() }
        } header: { Text("Next-day readiness").swEyebrow() }
    }

    private func load() {
        day = Date()
        let existing = store.readiness(on: day)
        sleep = existing?.sleepQuality ?? 0
        soreness = existing?.soreness ?? 0
        energy = existing?.moodEnergy ?? 0
        saved = existing != nil
        failed = false
    }

    private func rating(_ name: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.subheadline.bold())
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { score in
                    let selected = value.wrappedValue == score
                    Button {
                        if !Calendar.current.isDateInToday(day) { load() }
                        value.wrappedValue = score
                        guard min(sleep, soreness, energy) > 0 else { return }
                        saved = store.save(NextDayReadiness(date: day, sleepQuality: sleep, soreness: soreness, moodEnergy: energy))
                        failed = !saved
                        if saved { settings.recapReadingsDidChange() }
                    } label: {
                        Text("\(score)").font(.headline.monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(selected ? Color.black : Color.primary)
                            .background(selected ? Color.swHeat : Color.swRaised, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(name) \(score) of 5")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
#endif
