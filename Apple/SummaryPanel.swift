#if os(iOS)
import SwiftUI

struct RecapSnapshot {
    let id: UUID
    let pulse: RecapPulse
    let input: SummaryRequest
    var text: String?
    var failure: CloudSummary.Failure?
}

@MainActor
final class RecapResults: ObservableObject {
    @Published var current: RecapSnapshot?
    @Published var retry = 0

    func snapshot(for id: UUID) -> RecapSnapshot? {
        current?.id == id ? current : nil
    }
}

// Keep loading on the dashboard. A lazy list row may never appear, and a
// Watch import can arrive while another tab is selected or the phone is locked.
struct RecapPreloader: ViewModifier {
    @ObservedObject var store: JournalStore
    let account: String
    let visible: Session?
    let enabled: Bool
    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.scenePhase) private var phase
    @Environment(\.summaryAccess) private var token
    @StateObject private var results = RecapResults()

    private struct Load: Equatable {
        let visible: UUID?
        let inserted: UUID?
        let nextStart: Date?
        let revision: Int
        let cutoffs: [String]?
        let retry: Int
        let token: String?
    }

    func body(content: Content) -> some View {
        let active = enabled && phase == .active && !store.loadFailed
        let target = visible ?? store.latestInsertion
        let nextStart = store.journal.current?.date ?? store.journal.handoff?.snapshot?.date
        let load = active ? Load(visible: visible?.id, inserted: store.latestInsertion?.id,
                                 nextStart: nextStart, revision: settings.recapRevision, cutoffs: settings.cutoffs?.fields,
                                 retry: results.retry, token: token) : nil
        let observe = active && settings.requestedHealth ? target : nil
        content
            .environmentObject(results)
            .task(id: observe?.id) {
                if let observe { await settings.observeRecapPulse(record: observe) }
            }
            .task(id: load) {
                guard active, let target else { return }
                let history = store.journal.history
                let pending = history.filter { store.pendingRecaps.contains($0.id) && $0.id != target.id }
                for record in [target] + pending {
                    guard !Task.isCancelled else { return }
                    let pulse = await settings.recapPulse(record: record, history: history, nextStart: nextStart)
                    guard !Task.isCancelled else { return }
                    let analysis = RecapAnalysis(record: record, history: history, format: clock)
                    let input = SummaryRequest(analysis, heartRate: pulse.heartRate)
                    var snapshot = RecapSnapshot(id: record.id, pulse: pulse, input: input)
                    // Keep the summary visible during a refresh even if the
                    // full-resolution chart changed between selected points.
                    if let existing = results.snapshot(for: record.id),
                       existing.input == input, let text = existing.text {
                        snapshot.text = text
                        if record.id == target.id { results.current = snapshot }
                        continue
                    }
                    if record.id == target.id { results.current = snapshot }
                    do {
                        guard let service = CloudSummary.configured else { throw CloudSummary.Failure.unconfigured }
                        snapshot.text = try await SummaryCache.shared.summary(
                            id: record.id, account: account, input: input, service: service, token: token)
                    } catch {
                        snapshot.failure = (error as? CloudSummary.Failure) ?? .unavailable
                    }
                    guard !Task.isCancelled else { return }
                    store.didPrepareRecap(record.id)
                    if record.id == target.id { results.current = snapshot }
                }
            }
    }
}

struct SummaryPanel: View {
    static let disclosure = "For automatic recaps, SaunaWise sends session timing and available heart rate trends and zones to generate an AI summary. Your name, age and weight stay out of the request."

    let analysis: RecapAnalysis
    let snapshot: RecapSnapshot?
    let retry: () -> Void

    var body: some View {
        Section {
            if let text = snapshot?.text {
                let sections = SummarySection.parse(text)
                ForEach(sections.indices, id: \.self) { index in
                    let section = sections[index]
                    VStack(alignment: .leading, spacing: 8) {
                        if let heading = section.heading {
                            Text(verbatim: heading).font(.headline).foregroundStyle(Color.swHeat)
                                .accessibilityAddTraits(.isHeader)
                        }
                        Text(verbatim: section.text)
                            .font(.body.monospacedDigit()).lineSpacing(3)
                            .textSelection(.enabled)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                    .privacySensitive()
                }
            } else {
                Text(analysis.facts).font(.body.monospacedDigit())
                if let failure = snapshot?.failure {
                    Label(failure.message, systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                    if failure != .signIn && failure != .unconfigured {
                        Button("Summarize with AI", action: retry)
                    }
                } else if snapshot != nil {
                    ProgressView("Preparing AI summary…").tint(Color.swHeat)
                }
            }
        } header: {
            Text(snapshot?.text == nil ? "Session analysis" : "AI summary").swEyebrow()
        } footer: {
            Text(Self.disclosure).font(.caption).foregroundStyle(.secondary)
        }
        .listRowBackground(Color.swSurface)
    }
}
#endif
