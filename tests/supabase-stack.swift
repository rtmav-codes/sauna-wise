// Called only by tests/local-stack.mjs. Forward the app's requests to the same
// private PostgREST socket as Playwright, with the same synthetic account.
import Foundation

private struct PipeTransport: SupabaseTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let packet = try JSONSerialization.data(withJSONObject: [
            "url": request.url!.absoluteString, "method": request.httpMethod!,
            "prefer": request.value(forHTTPHeaderField: "Prefer") ?? "",
            "body": request.httpBody?.base64EncodedString() ?? ""
        ])
        FileHandle.standardOutput.write(packet + Data([10]))
        guard let answer = readLine()?.split(separator: ":", omittingEmptySubsequences: false),
              answer.count == 2, let status = Int(answer[0]), let body = Data(base64Encoded: String(answer[1])),
              let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)
        else { throw URLError(.badServerResponse) }
        return (body, response)
    }
}

@main @MainActor private struct CrossDeviceCheck {
    static func main() async {
        let user = UUID(uuidString: CommandLine.arguments[1])!
        let directory = URL(fileURLWithPath: CommandLine.arguments[2])
        let defaults = UserDefaults(suiteName: user.uuidString)!
        defer { defaults.removePersistentDomain(forName: user.uuidString) }
        let provider = ProviderSignIn(environment: [:], bundleInfo: [
            "SUPABASE_URL": "https://test.invalid", "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_fixture"
        ])!
        let rest = SupabaseREST(provider: provider, transport: PipeTransport()) { "fixture" }
        let sync = SupabaseSync(userID: user, client: rest, defaults: defaults, directory: directory)
        let phone = JournalStore(account: user.uuidString, directory: directory, defaults: defaults)
        phone.connect(sync)
        await phone.refresh()
        precondition(phone.syncMessage == nil)
        let shared = phone.community.posts.first { $0.caption == "Two browser test" }!
        var journal = phone.journal
        if CommandLine.arguments[3] == "write" {
            precondition(phone.community.username == "test.author" && phone.community.visibility == "followers")
            precondition(journal.history.count == 2 && phone.community.posts.count == 2)
            precondition(journal.history.allSatisfy { $0.notes == "owner only" && $0.temperature == "82°C" })
            precondition(shared.replies?.first?.body == "Well done" && shared.likes == 1)
            phone.addComment("Hi from phone", to: shared.id)
            phone.toggleLike(shared.id)
            let contrast = Session(mode: .contrast, saved: 721.25, splits: [600.125, 721.25], temperature: "80°C",
                                   humidityPct: 0, venueName: "Baths", manualAverageBPM: 103, timeCapMinutes: 16,
                                   thermalComfort: 4, moodTag: "Calm", endingModality: .cold,
                                   transitionLags: [17], notes: "Only me")
            journal.history.insert(contrast, at: 0)
        } else {
            // Verify the web edits and restore the two-browser test's original rows.
            let contrast = journal.history.first { $0.mode == .contrast }!
            precondition(contrast.notes == "From browser" && contrast.moodTag == "Calm")
            let card = phone.post(for: contrast)!
            precondition(card.caption == "Edited in browser")
            phone.removeComment(shared.replies!.first { $0.userID == user }!.id, from: shared.id)
            phone.toggleLike(shared.id)
            phone.deletePost(card.id)
            journal.history.removeAll { $0.id == contrast.id }
        }
        precondition(phone.save(journal))
        await phone.refresh()
        precondition(phone.syncMessage == nil && sync.pending.isEmpty)
        precondition(phone.community.posts.count == journal.history.count)
    }
}
