import Foundation

@main
enum FeedTests {
    static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @MainActor
    static func main() throws {
        let suite = "Feed-\(UUID())"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func store(_ account: String) -> JournalStore {
            JournalStore(account: account, directory: directory, defaults: defaults)
        }

        let account = UUID().uuidString
        let phone = store(account)
        precondition(Community().posts.isEmpty && phone.community.posts.isEmpty)

        // Exercise the same timer transitions and successful commit as the phone.
        let id = UUID(), host = UUID()
        let venue = VenuePreset(name: "Studio", mode: .sauna, temperature: "78°C", humidityPct: 15)
        let begin = TimerCommand(sequence: 1, issuedAt: start, action: .start(.sauna, rounds: nil), venue: venue)
        var journal = phone.journal
        precondition(journal.apply(begin, to: id, host: host, at: start) && phone.save(journal))
        precondition(phone.community.posts.isEmpty)
        let end = start.addingTimeInterval(125)
        let finish = journal.current!.command(.finish, at: end)
        precondition(journal.apply(finish, to: id, host: host, at: end))
        precondition(phone.save(journal) && phone.save(journal))
        precondition(phone.community.posts.map(\.id) == [id])
        let post = phone.community.posts[0]
        precondition(post.mode == .sauna && post.date == start && post.duration == 125)
        precondition(post.venueName == venue.name && post.temperature == venue.temperature)

        // A backdated phone-outside log and a later Recap edit update the same post.
        let manual = Session(date: start - 600, mode: .ice, saved: 90, temperature: "9°C", manualAverageBPM: 94)
        journal.history.append(manual)
        precondition(phone.save(journal))
        precondition(phone.community.posts.map(\.id) == [id, manual.id])
        precondition(phone.community.posts[1].manualAverageBPM == 94)
        phone.community.posts[1].comments.append("My comment")
        journal.history[1].manualAverageBPM = 96
        precondition(phone.save(journal))
        precondition(phone.community.posts[1].manualAverageBPM == 96)
        precondition(phone.community.posts[1].comments == ["My comment"])

        phone.community.delete(manual.id)
        let restored = store(account)
        precondition(restored.journal.history.count == 2 && restored.community.posts.map(\.id) == [id])
        let watch = Session(date: end + 60, mode: .steam, saved: 240, temperature: "45°C")
        let packet = GuestCompletion(userInfo: GuestCompletion(watch)!.userInfo!)!
        let guest = store("")
        precondition(guest.importWatch(packet, into: restored) && guest.importWatch(packet, into: restored))
        precondition(restored.community.posts.map(\.id) == [watch.id, id])
        precondition(guest.community.posts.isEmpty)
        restored.community.delete(watch.id)
        let reopened = store(account)
        precondition(guest.importWatch(packet, into: reopened))
        precondition(reopened.community.posts.map(\.id) == [id], "Watch retries must not undo deletions")
        reopened.community.share(manual, caption: "Back", visibility: "followers", photo: nil)
        reopened.community.share(manual, caption: "Updated", visibility: "followers", photo: nil)
        let shared = store(account).community.posts
        precondition(shared.map(\.id) == [id, manual.id] && shared.last?.caption == "Updated")

        // A cold delivery arrives before sign-in. Only the claiming profile keeps it.
        let other = UUID().uuidString
        let cold = Session(date: end + 120, mode: .contrast, saved: 30)
        precondition(guest.importWatch(GuestCompletion(cold), into: nil))
        let inbox = store("")
        precondition(inbox.community.posts.map(\.id) == [cold.id])
        let destination = store(other)
        precondition(destination.community.posts.isEmpty)
        precondition(inbox.importWatch(nil, into: destination) && inbox.importWatch(nil, into: destination))
        precondition(destination.community.posts.map(\.id) == [cold.id])
        precondition(store("").community.posts.isEmpty && store(other).community == destination.community)
        precondition(store(account).community.posts == shared)

        try migrateLegacyFeed(defaults: defaults, directory: directory)
        print("Passed Feed tests (empty state, legacy cleanup, timer, manual logs, Watch imports, deletion and re-sharing)")
    }

    @MainActor
    static func migrateLegacyFeed(defaults: UserDefaults, directory: URL) throws {
        let empty = UUID().uuidString
        let seeds = """
        {"username":"you","bio":"","following":["eli"],"posts":[
          {"id":"\(UUID())","author":"eli","mode":"Ice bath","duration":90,"caption":"Seed","likes":5,"liked":false,"comments":[]}]}
        """
        defaults.set(Data(seeds.utf8), forKey: "community.v1." + empty)
        precondition(Community.read(empty, defaults: defaults).posts.isEmpty)
        let cleaned = defaults.data(forKey: "community.v1." + empty)!
        precondition(!String(decoding: cleaned, as: UTF8.self).contains("eli"))

        let account = UUID().uuidString
        let key = "community.v1." + account
        let saved = Session(date: start, mode: .steam, saved: 200)
        let older = Session(date: start - 900, mode: .ice, saved: 45)
        let legacy = Journal(history: [older, saved, saved])
        defaults.set(try JSONEncoder().encode(legacy), forKey: "journal.v1" + account)
        // v1 authored rows and orphan UUIDs are seeds. Preserve actual profile
        // data and the user's post metadata, even beside a malformed sample ID.
        let json = """
        {"username":"local","bio":"My profile","following":["maya"],"posts":[
          {"id":"\(UUID())","author":"maya","mode":"Sauna","duration":900,"caption":"Seed","likes":8,"liked":true,"comments":[]},
          {"id":"sample-1","mode":"Sauna","duration":900,"caption":"Seed","likes":8,"liked":true,"comments":[]},
          {"id":"\(UUID())","mode":"Contrast","duration":60,"caption":"Orphan","likes":0,"liked":false,"comments":[]},
          {"id":"\(saved.id)","mode":"Sauna","duration":10,"caption":"Keep","visibility":"public","photo":"AQI=",
           "likes":0,"liked":true,"comments":["Great"]}]}
        """
        defaults.set(Data(json.utf8), forKey: key)
        let community = JournalStore(account: account, directory: directory, defaults: defaults).community
        precondition(community.username == "local" && community.bio == "My profile")
        precondition(community.posts.map(\.id) == [saved.id, older.id])
        let post = community.posts[0]
        precondition(post.date == saved.date && post.mode == saved.mode && post.duration == saved.saved)
        precondition(post.caption == "Keep" && post.photo == Data([1, 2]) && post.visibility == "public")
        precondition(post.liked && post.comments == ["Great"])
        let migrated = defaults.data(forKey: key)!
        let persisted = try JSONDecoder().decode(Community.self, from: migrated)
        precondition(persisted == community && !String(decoding: migrated, as: UTF8.self).contains("maya"))
    }
}
