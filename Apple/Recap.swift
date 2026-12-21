import SwiftUI
#if os(iOS)
import FoundationModels
#endif

struct Recap: View {
    let record: Session
    let history: [Session]
    let done: () -> Void
    @State private var summary: String?

    var body: some View {
        let prior = history.filter { $0.mode == record.mode && $0.id != record.id }
        let mean = prior.reduce(0) { $0 + $1.saved } / Double(max(1, prior.count))
        let facts = prior.isEmpty ? "Your first recorded session in this mode." :
            "Compared with your previous average of " + clock(mean) + ", this session was " +
            (Int(mean) == Int(record.saved) ? "the same length." : clock(abs(record.saved - mean)) + (record.saved > mean ? " longer." : " shorter."))
        Section("Session complete") {
            Label(record.mode.rawValue, systemImage: record.mode.icon).foregroundStyle(record.mode.color)
            Label(clock(record.saved), systemImage: "timer").font(.title2.monospacedDigit())
            Label("\(prior.count + 1) sessions in this mode", systemImage: "chart.bar.fill")
            if let intervals = record.intervals { SessionPulse(intervals: intervals) }
            if !record.temperature.isEmpty { Label(record.temperature, systemImage: "thermometer.medium") }
            ForEach(record.splits.indices, id: \.self) { i in
                let start = i == 0 ? 0 : record.splits[i-1]
                Label(clock(record.splits[i]-start), systemImage: i.isMultiple(of: 2) ? "flame.fill" : "snowflake")
            }
        }
        Section(summary == nil ? "Session analysis · Calculated" : "AI summary · On device") {
            Text(summary ?? facts)
                .task {
                    #if os(iOS)
                    if #available(iOS 26.0, *), SystemLanguageModel.default.availability == .available {
                        let prompt = "Give a neutral one-sentence recap using only these facts. Times are minutes:seconds. No advice or medical claims. \(record.mode.rawValue) lasted \(clock(record.saved)). \(facts)"
                        summary = try? await LanguageModelSession().respond(to: prompt).content
                    }
                    #endif
                }
            Button("Return to main menu", action: done)
        }
    }
}
