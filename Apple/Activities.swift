import Foundation

enum DashboardTab: String, CaseIterable {
    case home = "Home", feed = "Feed", start = "Start", activities = "Activities", insights = "Insights"

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .feed: "person.2.fill"
        case .start: "play.circle.fill"
        case .activities: "list.bullet.rectangle.portrait.fill"
        case .insights: "chart.xyaxis.line"
        }
    }
}

struct ActivityFilter: Hashable {
    let mode: Mode?
    static let all = Self(mode: nil)
    static let options = [all] + Mode.allCases.map { Self(mode: $0) }

    var title: String {
        switch mode {
        case .steam: "Steam"
        case .ice: "Ice"
        default: mode?.rawValue ?? "All"
        }
    }

    func records(in journal: Journal) -> [Session] {
        journal.history.filter { $0.start == nil && (mode == nil || $0.mode == mode) }
            .sorted { $0.date > $1.date }
    }
}

struct ActivityPreview {
    let averageBPM: Int?
    let hypertrophyAlert: Bool

    init(pulse: RecapPulse = .empty) {
        averageBPM = pulse.heartRate?.averageBPM
        hypertrophyAlert = pulse.postWorkout?.triggersHypertrophyAlert == true
    }

    func details(for record: Session) -> String {
        let average = averageBPM.map { "Avg \($0) bpm" }
            ?? record.manualAverageBPM.map { "Manual avg \($0) bpm" }
        let temperature = record.recordedTemperature.map { record.mode == .contrast ? "Heat \($0)" : $0 }
        let readings = record.mode == .contrast && (record.temperatures?.count ?? 0) > 1
            ? record.temperatures?.joined(separator: " · ") : temperature ?? record.temperatures?.first
        return [record.venueName, readings, average]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

#if os(iOS)
import SwiftUI

struct ActivityFilters: View {
    @Binding var selection: ActivityFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ActivityFilter.options, id: \.self) { filter in
                    let selected = filter == selection
                    Button { selection = filter } label: {
                        Text(filter.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? Color.black : .primary)
                            .padding(.horizontal, 11).padding(.vertical, 8)
                            .background(selected ? Color.swHeat : .swRaised, in: Capsule())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 6)
        .background(Color.black)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter activities")
    }
}

struct ActivityRow: View {
    let record: Session
    let showDetails: Bool
    @EnvironmentObject private var recaps: RecapResults
    @EnvironmentObject private var store: JournalStore
    @Environment(\.scenePhase) private var phase
    @State private var localPreview = ActivityPreview()

    var body: some View {
        let loadHealth = showDetails && phase == .active && recaps.previews[record.id] == nil
            && store.journal.current == nil && store.journal.handoff == nil
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                SWModeBadge(mode: record.mode)
                LabeledContent {
                    Text(clock(record.saved))
                        .font(.title3.bold().monospacedDigit()).foregroundStyle(.primary)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.mode.rawValue).font(.headline)
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            if showDetails {
                let preview = recaps.previews[record.id] ?? localPreview
                let details = preview.details(for: record)
                if !details.isEmpty {
                    Text(details).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        .privacySensitive()
                }
                if record.thermalComfort != nil || preview.hypertrophyAlert {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { badges(preview) }
                        VStack(alignment: .leading, spacing: 8) { badges(preview) }
                    }
                    .privacySensitive()
                }
            }
        }
        .padding(.vertical, showDetails ? 10 : 6)
        .contentShape(Rectangle())
        .task(id: loadHealth ? record : nil) {
            guard loadHealth else { return }
            let preview = await ActivityPreview.read(for: record)
            if !Task.isCancelled { localPreview = preview }
        }
    }

    @ViewBuilder private func badges(_ preview: ActivityPreview) -> some View {
        if let score = record.thermalComfort, let comfort = ThermalComfort(rawValue: score) {
            badge("Comfort \(score)/5", color: .mint)
                .accessibilityLabel("Comfort \(score) of 5, \(comfort.label)")
        }
        if preview.hypertrophyAlert {
            badge("Hypertrophy alert", color: .orange)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(color.opacity(0.12), in: Capsule())
    }
}
#endif
