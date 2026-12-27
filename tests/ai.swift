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

    static func checkIcons(_ sections: [SummarySection]) {
        let symbols = sections.map(\.symbol)
        precondition(!symbols.isEmpty && symbols.allSatisfy { !$0.isEmpty })
        precondition(Set(symbols).count == sections.count)
    }

    static func checkSectionIcons() {
        let mixed = """
        A few opening words.
        ## Overview
        This **stays** in the **paragraph**.
        ### Heart Rate & Zones
        **Zones**
        - **Two** zones
        **Recovery & Strain:**
        Body.
        **Cooldown**:
        More here.
        Observations:
        **One** and **two**
        ###### Something else ###
        Done.
        """
        let sections = SummarySection.parse(mixed)
        precondition(sections.map { String($0.title.characters) } == [
            "Overview", "Overview", "Heart Rate & Zones", "Zones", "Recovery & Strain", "Cooldown",
            "Observations", "Something else"
        ])
        precondition(sections.map(\.topic) == [.overview, .overview, .heart, .zones, .recovery, .recovery, .other, .other])
        precondition(sections[0].text == "A few opening words." && sections[3].blocks.first?.isBullet == true)
        precondition(sections[6].text == "**One** and **two**")
        checkIcons(sections)
        precondition(sections.map(\.symbol) == [
            "sparkles", "text.alignleft", "heart.fill", "chart.bar.fill", "arrow.down.heart.fill",
            "lightbulb.fill", "chart.line.uptrend.xyaxis", "clock.fill"
        ])

        let bold = SummarySection.parse("Opening words\n**Breathing**\nCalm.\n**Readiness:**\nReady.")
        precondition(bold.map(\.topic) == [.overview, .respiratory, .comfort])
        checkIcons(bold)

        // Cross both the fallback pool and the last numbered SF Symbol.
        let many = SummarySection.parse(String(repeating: "## Notes\nDetail.\n", count: 51) + "# Overview\nEnd.")
        precondition(many.count == 52 && many.first?.symbol == "text.alignleft" && many.last?.symbol == "sparkles")
        precondition(many[49].symbol == "50.circle" && many[50].symbol == "51")
        checkIcons(many)
    }

    static func checkMarkdown(_ request: SummaryRequest) {
        checkSectionIcons()
        let markdown = """
        ## Overview
        Your **ice bath** lasted **02:10**.

        Keep this paragraph
        with the same section.
        ## Heart Rate & Zones
        - **104 BPM** average
        - **127 BPM** peak
        We only measured a *short window* in `Zone 2`.

        ### Recovery & Strain
        Check how you feel before the next session.
        """
        precondition(request.validated(markdown) == markdown)
        let sections = SummarySection.parse(markdown)
        precondition(sections.map(\.topic) == [.overview, .heart, .recovery])
        precondition(sections[0].blocks.count == 2)
        let blocks = sections[1].blocks
        precondition(blocks.map(\.isBullet) == [true, true, false])
        let first = blocks[0].content
        precondition(String(first.characters) == "104 BPM average")
        precondition(first.runs.contains { run in
            run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
                && String(first[run.range].characters) == "104 BPM"
        })
        let last = blocks[2].content
        precondition(String(last.characters) == "We only measured a short window in Zone 2.")
        precondition(last.runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
        precondition(last.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
        let literal = "[tap](custom:action) <b>raw</b>"
        let inert = SummarySection.parse(literal)[0].blocks[0].content
        precondition(String(inert.characters) == literal && inert.runs.allSatisfy { $0.link == nil })
        precondition(SummarySection.parse(" \n\n ").isEmpty)
        let fallback = SummarySection.parse("One unheaded paragraph.\n\nA second.")
        precondition(fallback.count == 1 && fallback[0].topic == .overview && fallback[0].blocks.count == 2)
        precondition(fallback[0].symbol == "sparkles" && String(fallback[0].title.characters) == "Overview")
        let labels = SummarySection.parse("Summary:\r\nTiming only.\r\nVenue:\r\nSteam room.\n\nRecovery (HRR)\nNo readings.")
        precondition(labels.compactMap(\.heading) == ["Summary", "Venue", "Recovery (HRR)"])
        checkIcons(labels)
        let titles = SummarySection.parse("## **Overview**:\nSome notes.\n# Heart Rate & **Zones** #\nReadings.")
        precondition(titles.map { String($0.title.characters) } == ["Overview", "Heart Rate & Zones"])
        let topics: [(String, SummaryTopic, String)] = [
            ("Overview", .overview, "sparkles"), ("Summary", .overview, "sparkles"),
            ("Heart Rate & Zones", .heart, "heart.fill"), ("Heart-rate response", .heart, "heart.fill"),
            ("Zones", .zones, "chart.bar.fill"), ("Recovery & Strain", .recovery, "arrow.down.heart.fill"),
            ("Heart rate recovery (HRR)", .recovery, "arrow.down.heart.fill"),
            ("Thermal Strain", .thermal, "flame.fill"), ("Thermal strain & venue", .thermal, "flame.fill"),
            ("Venue", .venue, "mappin.circle.fill"), ("Environmental strain", .venue, "mappin.circle.fill"),
            ("Hydration & Electrolytes", .hydration, "drop.fill"), ("Hydration & Next Session", .hydration, "drop.fill"),
            ("Electrolytes", .hydration, "drop.fill"), ("Contrast rounds", .contrast, "arrow.triangle.2.circlepath"),
            ("Respiratory rate", .respiratory, "lungs.fill"), ("Breathing", .respiratory, "lungs.fill"),
            ("Hypertrophy Guardrails", .hypertrophy, "figure.strengthtraining.traditional"),
            ("Thermal comfort", .comfort, "face.smiling"), ("Readiness", .comfort, "face.smiling"),
            ("Next Session", .next, "arrow.right.circle.fill"), ("Takeaways", .next, "arrow.right.circle.fill"),
            ("Notes", .other, "text.alignleft")
        ]
        for (heading, expected, symbol) in topics {
            let topic = SummaryTopic(heading: heading)
            precondition(topic == expected && topic.symbol == symbol)
        }
        let allTopics = SummarySection.parse(topics.map { "## \($0.0)\nDetail." }.joined(separator: "\n"))
        precondition(allTopics.count == topics.count)
        checkIcons(allTopics)
        for unsafe in ["[tap](custom:action)", "[tap][ref]", "<img src=x>", "java**script**:x",
                       "&lt;script&gt;", "OpenAI", "GEMMA", "Open**AI**", "ge*mm*a", "core **temperature**"] {
            precondition(request.validated(markdown + " " + unsafe) == nil)
        }
        precondition(request.validated(markdown.replacingOccurrences(of: "**02:10**", with: "1**02:10**")) == nil)
        print("Passed Markdown sections, emphasis, code, lists, plain fallback, topic symbols and cached text safety")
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
        precondition(sections.map(\.topic) == [.overview, .heart, .zones, .recovery, .recovery])
        checkIcons(sections)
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
        checkMarkdown(detailed)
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
