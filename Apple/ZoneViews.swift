#if canImport(Combine)
import Combine
import Foundation

/// Owned by the account-identified Dashboard. Only the cutoffs survive logout.
@MainActor
final class PulseSettings: ObservableObject {
    private let file: ZoneFile?
    @Published private(set) var cutoffs: ZoneCutoffs?
    @Published private(set) var loadFailed = false
    @Published private(set) var requestedHealth = false
    private(set) var healthRequest: Task<Void, Never>?
    @Published private(set) var requestingHealth = false
    @Published private(set) var healthRequestFailed = false
    @Published private(set) var metricsRequestID: UUID?

    init(account: String, directory: URL = .applicationSupportDirectory) {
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

    func reload() {
        do {
            cutoffs = try file?.load()
            loadFailed = file == nil
        } catch {
            cutoffs = nil
            loadFailed = true
        }
    }

    func save(_ value: ZoneCutoffs?) -> Bool {
        guard let file else { return false }
        do {
            try file.save(value)
            cutoffs = value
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

struct ZoneSettingsLink: View {
    @EnvironmentObject private var settings: PulseSettings

    var body: some View {
        NavigationLink {
            ZoneEditor(cutoffs: settings.cutoffs)
        } label: {
            VStack(alignment: .leading) {
                Label("Heart rate zones", systemImage: "heart.text.square")
                if settings.loadFailed {
                    Text("Settings unavailable").font(.caption)
                } else if let cutoffs = settings.cutoffs {
                    Text("\(cutoffs.fields.count + 1) zones · Edit or preview").font(.caption)
                } else {
                    Text("Off · Set cutoffs or preview").font(.caption)
                }
            }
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

    var body: some View {
        let entries = fields.map(\.value)
        let draft = ZoneCutoffs(entries, decimalSeparator: locale.decimalSeparator ?? ".")
        Form {
            Section("Your cutoffs") {
                #if TIMER_ONLY
                Text("Apple Health is off in this build. Only the synthetic preview is available.")
                    .font(.footnote)
                #endif
                Text("Enter positive bpm values in increasing order. Each cutoff starts the next zone.")
                    .font(.footnote)
                ForEach($fields) { $field in
                    TextField("Cutoff \(field.id + 1) (bpm)", text: $field.value)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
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
            Section {
                Text("Cutoffs stay with this profile on this device.").font(.footnote)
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
                if settings.cutoffs != nil || settings.loadFailed {
                    Button("Clear zones", role: .destructive) { confirmingClear = true }
                        .alert("Remove saved cutoffs?", isPresented: $confirmingClear) {
                            Button("Clear zones", role: .destructive) { commit(nil) }
                            Button("Cancel", role: .cancel) {}
                        }
                }
                if saveFailed { Text("Couldn’t update zones. Try again.").font(.caption) }
            }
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
        }
        .navigationTitle("Heart rate zones")
        #if os(iOS)
        .scrollDismissesKeyboard(.immediately)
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
                    HStack {
                        Text("Zone \(index + 1)").bold()
                        Spacer()
                        Text("\(counts[index]) of \(total)").monospacedDigit()
                    }
                    Text(cutoffs.range(for: index)).foregroundStyle(.secondary)
                    ProgressView(value: Double(counts[index]), total: Double(total))
                        .progressViewStyle(.linear).tint(.orange).accessibilityHidden(true)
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
