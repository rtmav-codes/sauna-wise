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
    // Keep measured averages and guardrails local to this dashboard. Apple
    // Health readings never enter the persisted Journal or Community.
    @Published var previews: [UUID: ActivityPreview] = [:]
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
        let target: Session?
        let inserted: UUID?
        let readiness: NextDayReadiness?
        let revision: Int
        let cutoffs: [String]?
        let retry: Int
        let token: String?
    }

    func body(content: Content) -> some View {
        let active = enabled && phase == .active && !store.loadFailed
            && store.journal.current == nil && store.journal.handoff == nil
        // Look up the saved row again after a comfort tap or a manual edit.
        let id = visible?.id ?? store.latestInsertion?.id
        let target = store.journal.history.first { $0.id == id }
        let thermal = ThermalStore(account: account)
        let load = active ? Load(target: target, inserted: store.latestInsertion?.id,
                                 readiness: target.flatMap { thermal.readiness(after: $0) },
                                 revision: settings.recapRevision, cutoffs: settings.cutoffs?.fields,
                                 retry: results.retry, token: token) : nil
        let observe = active && settings.requestedHealth ? target : nil
        content
            .environmentObject(results)
            .task(id: observe?.intervals) {
                if let observe { await settings.observeRecapPulse(record: observe) }
            }
            .task(id: load) {
                guard active, let target else { return }
                let history = store.journal.history
                let pending = history.filter { store.pendingRecaps.contains($0.id) && $0.id != target.id }
                for record in [target] + pending {
                    guard !Task.isCancelled else { return }
                    let pulse = await settings.recapPulse(record: record, history: history, nextStart: nil)
                    guard !Task.isCancelled else { return }
                    results.previews[record.id] = ActivityPreview(pulse: pulse)
                    let analysis = RecapAnalysis(record: record, history: history, format: clock)
                    let input = SummaryRequest(analysis, record: record, pulse: pulse,
                                               readiness: thermal.readiness(after: record))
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
    static let disclosure = "For each AI summary, SaunaWise sends session timing, heart rate and zones, recovery, breathing, relative skin temperature change, workout timing and type, thermal estimates and check-in scores when available. Names, notes and mood tags stay private."

    let analysis: RecapAnalysis
    let snapshot: RecapSnapshot?
    let retry: () -> Void

    var body: some View {
        Section {
            if let text = snapshot?.text {
                let sections = SummarySection.parse(text)
                ForEach(sections.indices, id: \.self) { index in
                    SummarySectionView(section: sections[index])
                        .listRowSeparatorTint(.white.opacity(0.12))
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
            Text("AI summary").swEyebrow()
        } footer: {
            Text(Self.disclosure).font(.caption).foregroundStyle(.secondary)
        }
        .listRowBackground(Color.swSurface)
    }
}

private extension SummaryTopic {
    var accent: Color {
        switch self {
        case .overview: .swHeat
        case .heart: .pink
        case .zones: Color(red: 0.66, green: 0.58, blue: 1)
        case .recovery: .mint
        case .thermal: .orange
        case .venue: .yellow
        case .hydration: .cyan
        case .contrast: Color(red: 0.46, green: 0.67, blue: 1)
        case .respiratory: Color(red: 0.42, green: 0.89, blue: 0.93)
        case .hypertrophy: Color(red: 0.78, green: 0.64, blue: 1)
        case .comfort: Color(red: 1, green: 0.72, blue: 0.55)
        case .next: .green
        case .other: .secondary
        }
    }
}

private struct SummarySectionView: View {
    let section: SummarySection
    @ScaledMetric(relativeTo: .headline) private var iconSize = 32

    var body: some View {
        let topic = section.topic
        let blocks = section.blocks
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Group {
                    if Int(section.symbol) != nil {
                        Text(verbatim: section.symbol)
                            .font(.caption.bold().monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .frame(width: iconSize * 0.7, height: iconSize * 0.7)
                            .overlay(Circle().strokeBorder(lineWidth: 1.5))
                    } else {
                        Image(systemName: section.symbol)
                    }
                }
                .foregroundStyle(topic.accent)
                .frame(width: iconSize, height: iconSize)
                .background(topic.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
                Text(section.title)
                    .accessibilityAddTraits(.isHeader)
            }
            .font(.headline.bold())
            ForEach(blocks.indices, id: \.self) { index in
                let block = blocks[index]
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if block.isBullet {
                        Text("•").bold().foregroundStyle(topic.accent).accessibilityHidden(true)
                    }
                    Text(block.content)
                        .font(.body.monospacedDigit())
                        .lineSpacing(4)
                        .textSelection(.enabled)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
    }
}
#endif
