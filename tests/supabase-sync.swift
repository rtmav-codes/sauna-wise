import Foundation

private typealias Row = [String: Any]

// Supply PostgREST response shapes and capture the actual URLRequests without
// accessing the Keychain, a developer account or the network.
@MainActor private final class RESTStub: SupabaseTransport {
    struct Call {
        let method, table, prefer: String
        let query: [String: String]
        let body: Row
    }

    let user = UUID()
    let key = "sb_publishable_" + UUID().uuidString
    var token = UUID().uuidString
    var calls: [Call] = []
    var rows: [String: [Row]] = [:]
    var rejectNext = false
    var offline = false
    var loseResponse: String?
    var conflict: String?

    var client: SupabaseREST {
        let provider = ProviderSignIn(environment: [:], bundleInfo: [
            "SUPABASE_URL": "https://account.example.test", "SUPABASE_PUBLISHABLE_KEY": key
        ])!
        return SupabaseREST(provider: provider, transport: self, refresh: { rejected in
            precondition(rejected == self.token)
            self.token = UUID().uuidString
        }) { self.token }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        precondition(url.scheme == "https" && url.host == "account.example.test")
        precondition(url.path == "/rest/v1/" + url.lastPathComponent && !request.httpShouldHandleCookies)
        precondition(request.value(forHTTPHeaderField: "apikey") == key)
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
        let table = url.lastPathComponent
        let method = request.httpMethod!
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value!) })
        var body = Row()
        if let data = request.httpBody {
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            body = try JSONSerialization.jsonObject(with: data) as! Row
        }
        let prefer = request.value(forHTTPHeaderField: "Prefer") ?? ""
        calls.append(Call(method: method, table: table, prefer: prefer, query: query, body: body))
        func response(_ status: Int, _ records: [Row]? = nil) throws -> (Data, HTTPURLResponse) {
            let data = try records.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
            return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        if offline { throw URLError(.notConnectedToInternet) }
        if rejectNext { rejectNext = false; return try response(401) }
        if method == "GET" {
            if table == "workouts" { precondition(query["user_id"] == "eq." + user.uuidString) }
            if table == "profiles" { precondition(query["id"] == "eq." + user.uuidString) }
            return try response(200, rows[table] ?? [])
        }
        if conflict == table { conflict = nil; return try response(409) }
        if method == "POST" {
            precondition(body[table == "profiles" ? "id" : "user_id"] as? String == user.uuidString)
            if table == "profiles" { rows[table] = [body] }
            if table == "workouts" || table == "posts" {
                let key = table == "posts" ? "id" : "date"
                rows[table, default: []].removeAll { ($0[key] as? NSObject) == (body[key] as? NSObject) }
                rows[table, default: []].append(body)
            }
            if loseResponse == table {
                loseResponse = nil
                throw URLError(.networkConnectionLost)
            }
        }
        if method == "DELETE" {
            precondition(query["user_id"] == "eq." + user.uuidString)
            if table == "posts" || table == "workouts" { rows[table] = [] }
        }
        return try response(204)
    }

    func last(_ method: String, _ table: String) -> Call {
        guard let request = calls.last(where: { $0.table == table && $0.method == method }) else {
            fatalError("Missing \(method) \(table)")
        }
        return request
    }
}

@main @MainActor private struct SupabaseChecks {
    static let date = Date(timeIntervalSince1970: 1_800_000_000.123)
    static let epoch = 1_800_000_000_123
    static let suite = "SupabaseChecks-" + UUID().uuidString
    static let defaults = UserDefaults(suiteName: suite)!
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)

    static func main() async throws {
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        checkMerge()
        try await pull()
        await publishAndRetry()
        await replayOnReplacementPhone()
        await concurrentPublication()
        await socialActions()
        print("Passed Supabase tests (authenticated REST, thermal round trip, merge, offline replay, auto-post and social actions)")
    }

    static func engine(_ api: RESTStub) -> SupabaseSync {
        SupabaseSync(userID: api.user, client: api.client, defaults: defaults, directory: directory)
    }

    static func store(_ sync: SupabaseSync) -> JournalStore {
        let phone = JournalStore(account: sync.userID.uuidString, directory: directory, defaults: defaults)
        phone.connect(sync)
        return phone
    }

    static func checkMerge() {
        let local = Session(date: date, mode: .ice, saved: 65)
        var remote = local
        remote.date = date + 20
        let legacy = Session(date: date + 60, mode: .sauna, saved: 100)
        let near = Session(date: date + 61, mode: .sauna, saved: 100)
        let later = Session(date: date + 62.001, mode: .steam, saved: 120)
        let merged = SupabaseSync.merge(local: [local, legacy, later], remote: [near, remote, remote])
        precondition(merged.map(\.id) == [later.id, near.id, local.id])
        precondition(merged.last?.date == remote.date)
        // Distinct server rows can be saved within the same second. The
        // tolerance is for matching the phone's copy against a remote row.
        let adjacent = Session(date: date + 61.001, mode: .sauna, saved: 100)
        precondition(SupabaseSync.merge(local: [], remote: [near, adjacent]).count == 2)
        var precise = local
        precise.saved += 0.0001
        precise.intervals = [DateInterval(start: date, duration: 65)]
        precondition(SupabaseSync.merge(local: [precise], remote: [local]) == [precise])
    }

    static func pull() async throws {
        let api = RESTStub()
        let author = UUID(), blocked = UUID(), session = UUID(), post = UUID()
        let preset = VenuePreset(name: "Studio", mode: .sauna, temperature: "80°C", humidityPct: 0)
        let venues = ThermalStore(account: api.user.uuidString, defaults: defaults)
        var local = VenuePreset(name: "Pool", mode: .ice, temperature: "9°C", humidityPct: 100, notes: "Private")
        precondition(venues.save(local))
        api.rows["profiles"] = [[
            "name": "Alice", "username": "alice", "bio": "Hello", "visibility": "followers",
            "avatar": "data:image/png;base64,AQI=", "unit": "C", "favorite": 3, "goal": 5,
            "venue_presets": try JSONSerialization.jsonObject(with: JSONEncoder().encode([preset]))
        ]]
        api.rows["workouts"] = [[
            "date": epoch, "session_id": session.uuidString, "mode": 3, "ms": 721250,
            "splits": [600125, 721250], "temps": ["Sauna 80°C", "Ice bath 9°C"], "notes": "Private",
            "venue_name": "Baths", "humidity_pct": 0, "manual_avg_bpm": 103, "time_cap_minutes": 16,
            "thermal_comfort": 4, "mood_tag": "Calm", "ending_modality": "cold", "transition_lags": [17]
        ]]
        let row: Row = [
            "id": post.uuidString, "user_id": author.uuidString, "date": epoch + 10, "workout_date": epoch,
            "mode": 3, "ms": 721250, "caption": "Morning", "visibility": "followers", "venue_name": "Baths",
            "temperature": "80°C", "humidity_pct": 0, "photo": "data:image/jpeg;base64,AQI=",
            "profiles": ["username":"friend", "name":"Friend", "avatar":"data:image/png;base64,AQI="],
            "likes": [api.user, author, blocked].map { ["user_id":$0.uuidString] },
            "comments": [author,blocked].map { ["id":UUID().uuidString, "user_id":$0.uuidString,
                "body":"Hello", "profiles":["username":"friend"]] as Row }
        ]
        api.rows["posts"] = [row]
        api.rows["follows"] = [["target_id":author.uuidString]]
        api.rows["blocks"] = [["target_id":blocked.uuidString]]
        let oldToken = api.token
        api.rejectNext = true
        let phone = store(engine(api))
        await phone.refresh()
        precondition(phone.syncMessage == nil && api.token != oldToken)
        let feed = phone.community
        precondition(feed.name == "Alice" && feed.bio == "Hello" && feed.username == "alice")
        precondition(feed.visibility == "followers" && feed.avatar == Data([1,2]))
        precondition(feed.following == [author] && feed.blocked == [blocked])
        let profile = SyncProfile(community: feed, account: api.user.uuidString, defaults: defaults)
        precondition(venues.presets.last == local)
        local.notes = nil
        precondition(profile.unit == "C" && profile.favorite == 3 && profile.goal == 5)
        precondition(profile.venuePresets == [preset, local])
        let uploaded = api.last("POST", "profiles").body["venue_presets"] as! [Row]
        precondition(uploaded.count == 2 && uploaded.allSatisfy { $0["notes"] == nil })
        precondition(feed.posts.count == 1 && feed.posts[0].id == post)
        let card = feed.posts[0]
        precondition(card.userID == author && card.authorName == "Friend" && card.author == "friend")
        precondition(card.photo == Data([1,2]) && card.authorAvatar == Data([1,2]) && card.temperature == "80°C")
        precondition(card.liked && card.likes == 1 && card.replies?.map(\.body) == ["Hello"])
        precondition(card.workoutDate == Int64(epoch) && card.sessionID == nil && card.manualAverageBPM == nil)
        precondition(phone.journal.history.count == 1 && phone.pendingRecaps.isEmpty)
        let workout = phone.journal.history[0]
        precondition(workout.id == session && workout.date == date && workout.mode == .contrast)
        precondition(workout.saved == 721.25 && workout.splits == [600.125,721.25] && workout.temperature == "80°C")
        precondition(workout.venueName == "Baths" && workout.humidityPct == 0 && workout.manualAverageBPM == 103)
        precondition(workout.timeCapMinutes == 16 && workout.thermalComfort == 4 && workout.moodTag == "Calm")
        precondition(workout.transitionLags == [17] && workout.endingModality == .cold && workout.notes == "Private")
        var edit = phone.journal
        api.rows["workouts"]![0]["notes"] = "Edited on web"
        edit.history[0].moodTag = "Relaxed"
        precondition(phone.save(edit))
        await phone.refresh()
        let write = api.last("POST", "workouts")
        precondition(write.query["on_conflict"] == "user_id,date" && write.prefer.contains("merge-duplicates"))
        precondition(write.body["temps"] as? [String] == ["Sauna 80°C", "Ice bath 9°C"])
        precondition(write.body["splits"] as? [Int] == [600125,721250] && write.body["ms"] as? Int == 721250)
        precondition(write.body["transition_lags"] as? [Int] == [17] && write.body["ending_modality"] as? String == "cold")
        precondition(write.body["mood_tag"] as? String == "Relaxed" && write.body["notes"] as? String == "Edited on web")
        precondition(api.calls.allSatisfy { $0.table != "posts" || $0.method == "GET" })
    }

    static func publishAndRetry() async {
        let api = RESTStub()
        let sync = engine(api)
        let phone = store(sync)
        let guest = JournalStore(account: "", directory: directory, defaults: defaults)
        let item = Session(date: date, mode: .steam, saved: 130.25, temperature: "45°C",
                           humidityPct: 95, venueName: "Gym", manualAverageBPM: 120, notes: "Private")
        let packet = GuestCompletion(item)!
        api.offline = true
        precondition(guest.importWatch(packet, into: phone) && guest.importWatch(packet, into: phone))
        precondition(phone.community.posts.count == 1 && phone.journal.history.count == 1)
        await phone.refresh()
        precondition(phone.syncMessage != nil && !sync.pending.isEmpty)
        precondition(engine(RESTStub()).pending.isEmpty)
        let retry = engine(api)
        precondition(retry.pending == sync.pending)
        let reopened = store(retry)
        api.offline = false
        api.loseResponse = "posts"
        await reopened.refresh()
        precondition(api.rows["posts"]?.count == 1 && !retry.pending.isEmpty)
        precondition(api.calls.first { $0.method == "POST" }?.table == "profiles")
        precondition(api.last("POST", "profiles").body["goal"] is NSNull)
        let post = api.last("POST", "posts")
        precondition(post.query["on_conflict"] == "id" && post.body["workout_date"] as? Int == epoch)
        precondition(post.body["mode"] as? Int == 1 && post.body["ms"] as? Int == 130250)
        precondition(post.body["temperature"] as? String == "45°C" && post.body["venue_name"] as? String == "Gym")
        precondition(post.body["humidity_pct"] as? Int == 95 && post.body["visibility"] as? String == "public")
        precondition(post.body["notes"] == nil && post.body["manual_avg_bpm"] == nil)
        precondition(api.last("POST", "workouts").body["session_id"] as? String == item.id.uuidString)
        await reopened.refresh()
        precondition(retry.pending.isEmpty && engine(api).pending.isEmpty && reopened.syncMessage == nil)
        precondition(api.rows["posts"]?.count == 1 && api.rows["workouts"]?.count == 1)
        precondition(reopened.community.posts.count == 1 && reopened.post(for: item) != nil)
        let id = reopened.community.posts[0].id
        api.offline = true
        reopened.deletePost(id)
        precondition(reopened.community.posts.isEmpty && reopened.journal.history.count == 1)
        await reopened.refresh()
        precondition(!engine(api).pending.isEmpty)
        api.offline = false
        let restored = store(engine(api))
        await restored.refresh()
        precondition(api.last("DELETE", "posts").query["id"] == "eq." + id.uuidString)
        precondition(guest.importWatch(packet, into: restored))
        var edit = restored.journal
        edit.history[0].thermalComfort = 3
        precondition(restored.save(edit))
        await restored.refresh()
        precondition(restored.community.posts.isEmpty && api.rows["posts"]?.isEmpty == true)
        edit.history.removeAll()
        precondition(restored.save(edit))
        await restored.refresh()
        precondition(api.last("DELETE", "workouts").query["date"] == "eq.\(epoch)")
        precondition(restored.journal.history.isEmpty && engine(api).pending.isEmpty)
    }

    static func replayOnReplacementPhone() async {
        let api = RESTStub()
        let phone = store(engine(api))
        let guest = JournalStore(account: "", directory: directory, defaults: defaults)
        let watch = Session(date: date, mode: .ice, saved: 120)
        api.rows["workouts"] = [[
            "date":epoch, "session_id":watch.id.uuidString, "mode":2, "ms":120000,
            "notes":"Newer web edit", "splits":[], "temps":[]
        ]]
        precondition(guest.importWatch(GuestCompletion(watch), into: phone))
        await phone.refresh()
        precondition(phone.syncMessage == nil && phone.journal.history.map(\.id) == [watch.id])
        precondition(phone.journal.history[0].notes == "Newer web edit" && phone.community.posts.isEmpty)
        precondition(api.calls.allSatisfy { $0.method == "GET" || $0.table == "profiles" })
    }

    static func concurrentPublication() async {
        let api = RESTStub()
        let phone = store(engine(api))
        await phone.refresh()
        let item = Session(date: date, mode: .sauna, saved: 60)
        let actual = UUID()
        // The web client published the same session before the queued post arrived.
        api.rows["posts"] = [[
            "id":actual.uuidString, "user_id":api.user.uuidString, "date":epoch, "workout_date":epoch,
            "mode":0, "ms":60000, "caption":"Other device", "visibility":"followers"
        ]]
        api.conflict = "posts"
        precondition(phone.save(Journal(history: [item])))
        phone.toggleLike(phone.community.posts[0].id)
        await phone.refresh()
        precondition(api.last("POST", "likes").body["post_id"] as? String == actual.uuidString)
        precondition(phone.post(for: item)?.caption == "Other device" && phone.community.posts.count == 1)
        let lookup = api.calls.first { $0.table == "posts" && $0.query["workout_date"] != nil }
        precondition(lookup?.query["user_id"] == "eq." + api.user.uuidString)
        precondition(lookup?.query["workout_date"] == "eq.\(epoch)")
    }

    static func socialActions() async {
        let api = RESTStub()
        let sync = engine(api)
        let phone = store(sync)
        let author = UUID(), id = UUID()
        let row: Row = ["id": id.uuidString, "user_id": author.uuidString, "date": epoch, "mode": 0,
                        "ms": 45000, "caption": "", "visibility": "public", "profiles": NSNull()]
        api.rows["posts"] = [row]
        await phone.refresh()
        precondition(phone.community.posts.count == 1 && phone.community.posts.first?.author == nil)
        phone.deletePost(id)
        precondition(sync.pending.isEmpty)
        var profile = phone.community
        profile.username = "member"
        profile.visibility = "followers"
        profile.avatar = Data([1, 2])
        phone.saveProfile(profile)
        phone.toggleLike(id)
        phone.addComment("  Nice  ", to: id)
        phone.toggleFollow(author)
        let post = phone.community.posts[0]
        precondition(post.liked && post.replies?.first?.body == "Nice" && phone.community.following.contains(author))
        let comment = post.replies![0]
        api.rows["posts"] = [row.merging([
            "likes":[["user_id":api.user.uuidString]],
            "comments":[["id":comment.id.uuidString, "body":"Nice", "user_id":api.user.uuidString]]
        ]) { _, new in new }]
        api.rows["follows"] = [["target_id":author.uuidString]]
        await phone.refresh()
        let savedProfile = api.last("POST", "profiles").body
        precondition(savedProfile["username"] as? String == "member" && savedProfile["visibility"] as? String == "followers")
        precondition(savedProfile["avatar"] as? String == "data:image/jpeg;base64,AQI=")
        precondition(api.last("POST", "likes").body["post_id"] as? String == id.uuidString)
        precondition(api.last("POST", "follows").body["target_id"] as? String == author.uuidString)
        let request = api.last("POST", "comments")
        precondition(request.body["id"] as? String == comment.id.uuidString && request.body["created_at"] == nil)
        precondition(request.body["body"] as? String == "Nice" && request.body["post_id"] as? String == id.uuidString)
        for table in ["likes", "comments", "follows"] {
            precondition(api.last("POST", table).prefer.contains("ignore-duplicates"))
        }
        phone.toggleLike(id)
        phone.removeComment(comment.id, from: id)
        precondition(phone.community.posts[0].replies?.isEmpty == true && !phone.community.posts[0].liked)
        phone.toggleBlock(author)
        precondition(phone.community.posts.isEmpty && phone.community.blocked == [author] && phone.community.following.isEmpty)
        api.rows["follows"] = []
        api.rows["blocks"] = [["target_id":author.uuidString]]
        await phone.refresh()
        precondition(api.last("DELETE", "likes").query["post_id"] == "eq." + id.uuidString)
        precondition(api.last("DELETE", "comments").query["id"] == "eq." + comment.id.uuidString)
        precondition(api.last("DELETE", "follows").query["target_id"] == "eq." + author.uuidString)
        precondition(api.last("POST", "blocks").body["target_id"] as? String == author.uuidString)
        precondition(phone.community.posts.isEmpty)
        phone.toggleBlock(author)
        api.rows["blocks"] = []
        api.rows["posts"] = [row]
        await phone.refresh()
        precondition(api.last("DELETE", "blocks").query["target_id"] == "eq." + author.uuidString)
        api.conflict = "likes"
        phone.toggleLike(id)
        await phone.refresh()
        precondition(!phone.community.posts[0].liked && phone.syncMessage != nil && sync.pending.isEmpty)
    }
}
