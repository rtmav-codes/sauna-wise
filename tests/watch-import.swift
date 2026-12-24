import Foundation

@main
enum WatchImportTests {
    static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func finished(host: UUID) -> Session {
        let begin = TimerCommand(sequence: 1, issuedAt: start, action: .start(.sauna, rounds: nil))
        let end = start.addingTimeInterval(60)
        let finish = TimerCommand(sequence: 2, issuedAt: end, action: .finish)
        let timeline = TimerTimeline(host: host, events: [
            .init(command: begin, appliedAt: start), .init(command: finish, appliedAt: end)
        ])
        return Session(date: start, mode: .sauna, saved: 60, intervals: [DateInterval(start: start, end: end)],
                       temperature: "65°C", timeline: timeline)
    }

    @MainActor
    static func main() throws {
        let suite = "WatchImport-\(UUID())"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func store(_ account: String = "") -> JournalStore {
            JournalStore(account: account, directory: directory, defaults: defaults)
        }

        // Existing installations can have a v1 guest file and a separate
        // defaults-backed profile, both containing a copy of the same ID.
        let account = UUID().uuidString
        let phoneHost = UUID()
        defaults.set(phoneHost.uuidString, forKey: "timer.host.v1")
        let phone = finished(host: phoneHost)
        let watch = finished(host: UUID())
        let manual = Session(date: start.addingTimeInterval(-90), mode: .ice, saved: 60)
        let local = Session(date: start.addingTimeInterval(100), mode: .steam, saved: 10)
        let active = Session(mode: .ice, start: start)
        var edited = manual
        edited.temperature = "8°C"
        defaults.set(try JSONEncoder().encode(Journal(current: active, history: [local, edited])),
                     forKey: "journal.v1" + account)
        let guestFile = GuestJournalFile(directory: directory)
        try guestFile.write(Journal(history: [phone, watch, manual, watch]))
        let guest = store()
        let profile = store(account)
        precondition(guest.importWatch(nil, into: profile))
        precondition(profile.journal.history == [local, watch, edited], "Keep first copy and sort by date")
        precondition(profile.journal.current == active && guest.journal.history == [phone])
        precondition(store(account).journal == profile.journal && store().journal == guest.journal)

        // Delivery with no account in the Watch envelope must immediately
        // publish to the same object the signed-in dashboard already observes.
        let fresh = Session(date: start.addingTimeInterval(120), mode: .steam, saved: 120)
        let transfer = GuestCompletion(userInfo: GuestCompletion(fresh)!.userInfo!)!
        precondition(guest.importWatch(transfer, into: profile))
        precondition(profile.journal.history == [fresh, local, watch, edited])
        precondition(store(account).journal == profile.journal, "Don't acknowledge an in-memory-only import")
        let restarted = store()
        let restored = store(account)
        var changed = fresh
        changed.temperature = "66°C"
        precondition(restarted.importWatch(GuestCompletion(changed), into: restored))
        precondition(restored.journal == profile.journal)

        // Neither a lost acknowledgement nor a stale application context
        // may copy the same Watch session into another local account.
        let second = store(UUID().uuidString)
        precondition(restarted.importWatch(transfer, into: nil))
        precondition(restarted.importWatch(transfer, into: second))
        precondition(restarted.importWatch(nil, into: second))
        precondition(second.journal.history.isEmpty && restarted.journal.history == [phone])

        // Simulate a cold background launch before the Keychain has restored.
        let cold = finished(host: UUID())
        precondition(restarted.importWatch(GuestCompletion(cold), into: nil))
        let afterLaunch = store()
        precondition(afterLaunch.journal.history.contains(cold))
        precondition(afterLaunch.importWatch(nil, into: second))
        precondition(afterLaunch.importWatch(nil, into: second))
        precondition(second.journal.history == [cold] && afterLaunch.journal.history == [phone])
        precondition(store(account).journal == profile.journal)

        // A failed profile write leaves an owner-bound staged copy. A retry
        // after a sign-out can't acknowledge it early or move it elsewhere.
        let failingID = UUID()
        let failing = store(failingID.uuidString)
        let blocked = directory.appendingPathComponent("Journal-v1-\(failingID.uuidString).json")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        let delayed = GuestCompletion(finished(host: UUID()))!
        precondition(!afterLaunch.importWatch(delayed, into: failing))
        precondition(failing.journal.history.isEmpty)
        precondition(failing.community.posts.isEmpty, "A failed write must not post the workout")
        let pending = store()
        precondition(pending.community.posts.map(\.id) == [phone.id], "Reserved rows stay out of the guest Feed")
        precondition(!pending.importWatch(delayed, into: second))
        precondition(pending.importWatch(nil, into: second) && second.journal.history == [cold])
        try FileManager.default.removeItem(at: blocked)
        precondition(pending.importWatch(nil, into: failing))
        precondition(store(failingID.uuidString).journal.history == [delayed.record])
        precondition(failing.community.posts.map(\.id) == [delayed.record.id])
        precondition(pending.importWatch(delayed, into: failing))
        precondition(pending.journal.history == [phone])

        var collision = active
        collision.start = nil
        precondition(!pending.importWatch(GuestCompletion(collision), into: restored))
        precondition(restored.journal.current == active)
        precondition(!pending.importWatch(GuestCompletion(finished(host: UUID())), into: store("invalid-account")))
        print("Passed Watch imports (signed-in journal, legacy claims, cold launch, deduplication, isolation, failed writes)")
    }
}
