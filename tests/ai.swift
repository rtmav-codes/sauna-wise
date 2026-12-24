import Foundation
#if os(macOS) && canImport(FoundationModels)
import FoundationModels
#endif

@main struct RecapTests {
    // The app's clock lives in the SwiftUI target. Use the same whole seconds here.
    static func clock(_ seconds: TimeInterval) -> String {
        String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }

    static func example(_ mode: Mode, _ seconds: Double, _ prior: [Double]) -> RecapAnalysis {
        let date = Date(timeIntervalSince1970: 10000)
        let record = Session(date: date, mode: mode, saved: seconds, temperature: "private")
        let history = [record, Session(date: date + 1, mode: mode, saved: 999),
                       Session(date: date - 1, mode: mode == .sauna ? .ice : .sauna, saved: 999)]
            + prior.enumerated().map { index, time in
                Session(date: date - Double(index + 1), mode: mode, saved: time)
            }
        return RecapAnalysis(record: record, history: history, format: clock)
    }

    // Feed a real Watch packet through the signed-in phone journal and use
    // the reopened record for both model tests and the native HTTP request.
    @MainActor static func watchRecap() throws -> RecapAnalysis {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let account = UUID().uuidString
        let defaults = UserDefaults(suiteName: account)!
        let inbox = JournalStore(account: "", directory: temp, defaults: defaults)
        let profile = JournalStore(account: account, directory: temp, defaults: defaults)
        let date = Date(timeIntervalSince1970: 10000)
        let prior = Session(date: date - 600, mode: .ice, saved: 129.99)
        precondition(profile.save(Journal(history: [prior])))
        let watch = Session(date: date, mode: .ice, saved: 130.01,
                            intervals: [DateInterval(start: date, duration: 130)], temperature: "private")
        let packet = GuestCompletion(watch)!.userInfo!
        let received = GuestCompletion(userInfo: packet)!
        precondition(inbox.importWatch(received, into: profile))
        let saved = JournalStore(account: account, directory: temp, defaults: defaults).journal.history
        precondition(saved == [watch, prior])
        return RecapAnalysis(record: saved[0], history: saved, format: clock)
    }

    static func main() async throws {
        let first = example(.sauna, 65, [])
        let shorter = example(.contrast, 540, [600, 720])
        let longer = try watchRecap()
        precondition(longer == example(.ice, 130.01, [129.99]))
        let matched = example(.steam, 600.01, [600.99])
        try await checkSummaryRequests(longer)
        try await checkModelImport()
        precondition(first.count == 1 && first.facts.contains("first recorded sauna"))
        precondition(shorter.count == 3 && shorter.facts.contains("02:00 shorter than your previous average of 11:00"))
        precondition(longer.facts.contains("00:01 longer than your previous average of 02:09"))
        precondition(matched.facts.contains("matched"))

        let good = "Your ice bath session lasted 02:10, which was 00:01 longer than your previous average of 02:09."
        let valid = await longer.summary { input in
            precondition(input == "Your ice bath session lasted 02:10. It was 00:01 longer than your previous average of 02:09.")
            return "  " + good + "\n"
        }
        precondition(valid == good)
        let gemma = await longer.localSummary(gemmaInstalled: true, gemma: { _ in good },
                                              apple: { _ in fatalError("Redundant Apple inference") })
        precondition(gemma == .gemma(good))
        let fallback = await longer.localSummary(gemmaInstalled: true, gemma: { _ in "Wrong timing" },
                                                 apple: { _ in good })
        precondition(fallback == .apple(good))
        let unavailable = await longer.localSummary(gemmaInstalled: false,
                                                     gemma: { _ in fatalError("Missing model") },
                                                     apple: { _ in throw CocoaError(.fileReadUnknown) })
        precondition(unavailable == nil)
        print("Watch transfer → signed-in journal → recap and on-device provider fallback passed.")
        let invalid: [String?] = [nil, "  ", good + " Repeat tomorrow.",
            "Your previous average of 02:10 was 00:01 longer than your ice bath session of 02:09.",
            good.replacingOccurrences(of: "ice bath", with: "sauna"),
            good.replacingOccurrences(of: "longer", with: "shorter"),
            good.replacingOccurrences(of: "00:01", with: "00:10"),
            good.replacingOccurrences(of: "02:10", with: "02:01"),
            good.replacingOccurrences(of: "02:09", with: "02:19"),
            good.replacingOccurrences(of: "lasted", with: "improved your health for")]
        for value in invalid {
            let result = await longer.summary { _ in value }
            precondition(result == nil)
        }
        let error = await longer.summary { _ in throw CocoaError(.fileReadUnknown) }
        precondition(error == nil)
        let cancelled = await Task {
            await longer.summary { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return good
            }
        }.value
        precondition(cancelled == nil)
        print("Swift calculated comparisons and simulated model responses passed, including errors and cancellation.")

        guard CommandLine.arguments.contains("--live") else { return }
        #if os(macOS) && canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let availability = SystemLanguageModel.default.availability
            print("Mac on-device availability", availability)
            guard availability == .available else { return }
            var accepted = 0
            for analysis in [first, shorter, longer, matched] {
                if let text = await analysis.summary() {
                    print("Generated", text)
                    accepted += 1
                } else {
                    print("Calculated fallback", analysis.facts)
                }
            }
            print("Accepted \(accepted) of 4 real model requests.")
            if accepted == 0 { exit(1) }
            return
        }
        #endif
        print("Live check skipped because this runtime lacks Foundation Models.")
    }
}
