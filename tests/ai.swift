import Foundation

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
    // the reopened record for the native HTTP request.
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
        profile.didPrepareRecap(prior.id)
        let packet = GuestCompletion(watch)!.userInfo!
        let received = GuestCompletion(userInfo: packet)!
        precondition(inbox.importWatch(received, into: profile))
        precondition(inbox.pendingRecaps.isEmpty && inbox.latestInsertion == nil)
        precondition(profile.pendingRecaps == [watch.id] && profile.latestInsertion == watch)
        profile.didPrepareRecap(watch.id)
        precondition(inbox.importWatch(received, into: profile) && profile.pendingRecaps.isEmpty)
        let reopened = JournalStore(account: account, directory: temp, defaults: defaults)
        precondition(reopened.pendingRecaps.isEmpty && reopened.latestInsertion == nil)
        let saved = reopened.journal.history
        precondition(saved == [watch, prior])
        return RecapAnalysis(record: saved[0], history: saved, format: clock)
    }

    static func main() async throws {
        let first = example(.sauna, 65, [])
        let shorter = example(.contrast, 540, [600, 720])
        let longer = try watchRecap()
        precondition(longer == example(.ice, 130.01, [129.99]))
        let matched = example(.steam, 600.01, [600.99])
        precondition(first.count == 1 && first.facts.contains("first recorded sauna"))
        precondition(shorter.count == 3 && shorter.facts.contains("02:00 shorter than your previous average of 11:00"))
        precondition(longer.facts.contains("00:01 longer than your previous average of 02:09"))
        precondition(matched.facts.contains("matched"))
        print("Passed Watch import, duplicate receipt, cold launch and timing comparisons")

        let response = """
        Session overview
        Your ice bath lasted 02:10, one second longer than your previous average of 02:09.

        Heart-rate response
        You started at 84 BPM and finished at 101 BPM. The average was 104 BPM and the peak was 127 BPM.
        There were too few readings to estimate drift.

        Zones and load
        Only a small portion of the session was covered. Avoid drawing conclusions about intensity from the gaps.

        Cool-down
        The reading a minute later was 89 BPM, down 12 BPM from your last reading.

        Recovery and next session
        Take time to rest and rehydrate. For the next session, compare the same interval after your finish.
        """
        let sections = SummarySection.parse(response)
        precondition(sections.count == 5 && sections[1].text.contains("\nThere were"))
        precondition(sections.last?.heading == "Recovery and next session")
        let rebuilt = sections.map { [$0.heading, $0.text].compactMap { $0 }.joined(separator: "\n") }
            .joined(separator: "\n\n")
        precondition(rebuilt == response)
        let input = SummaryRequest(longer)
        let heart = SummaryHeartRate(sampleCount: 3, entryBPM: 84, lowBPM: 84, averageBPM: 104, peakBPM: 127,
                                     endBPM: 101, series: [[0, 84], [10, 127], [129, 101]],
                                     zoneCutoffs: [100, 120], zoneSeconds: [5, 0, 5],
                                     recoveryBPM: 89, recoverySeconds: 60,
                                     recentAverageBPM: 102, recentPeakBPM: 118, recentCount: 1)
        let detailed = SummaryRequest(longer, heartRate: heart)
        precondition(detailed.validated(" \n" + response + "\n") == response)
        precondition(detailed.validated(response.replacingOccurrences(of: "104", with: "105")) == nil)
        precondition(detailed.validated(response.replacingOccurrences(of: "127", with: "126")) == nil)
        precondition(detailed.validated(response.replacingOccurrences(of: "BPM", with: "beats")) == nil)
        for invalid in ["", "   ", "Your ice bath lasted 02:10.", response.replacingOccurrences(of: "\n", with: " "),
                        response.replacingOccurrences(of: "02:10", with: "102:10"),
                        response.replacingOccurrences(of: "02:10", with: "02:10:15"),
                        response.replacingOccurrences(of: "ice bath", with: "sauna"),
                        response + String(repeating: "z", count: 12_000),
                        response + " <script>", response + "\u{202e}", response + "\u{0000}x",
                        response + " HTTPS://example.test", response + " javascript:run()"] {
            precondition(input.validated(invalid) == nil)
        }
        print("Passed multiline recap rendering, clock, pulse and unsafe output checks")
        try await checkSummaryRequests(input, detailed: detailed, response: response)
    }
}
