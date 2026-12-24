#if os(iOS) || os(macOS)
import Foundation

protocol SupabaseTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

extension URLSession: SupabaseTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (body, response) = try await data(for: request, delegate: ProviderSignIn.NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (body, http)
    }
}

/// PostgREST uses the same configured origin and rotating Keychain session as sign-in.
/// No credentials or request headers enter the local outbox.
@MainActor
struct SupabaseREST {
    struct Failure: Error { let status: Int }

    private let provider: ProviderSignIn
    private let transport: SupabaseTransport
    private let accessToken: @MainActor () async throws -> String
    private let refresh: (@MainActor (String) async -> Void)?

    init(provider: ProviderSignIn, transport: SupabaseTransport = ProviderSignIn.transport,
         refresh: (@MainActor (String) async -> Void)? = nil,
         accessToken: @escaping @MainActor () async throws -> String) {
        self.provider = provider
        self.transport = transport
        self.accessToken = accessToken
        self.refresh = refresh
    }

    @discardableResult
    func request(_ table: String, method: String = "GET", query: [String: String] = [:],
                 body: [String: Any]? = nil, prefer: String? = nil) async throws -> Data {
        let endpoint = provider.endpoint.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "rest/v1").appending(path: table)
        let url = endpoint.appending(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) })
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        request.httpMethod = method
        request.setValue(provider.key, forHTTPHeaderField: "apikey")
        request.setValue(prefer, forHTTPHeaderField: "Prefer")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        for attempt in 0...1 {
            try Task.checkCancellation()
            let token = try await accessToken()
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (data, response) = try await transport.send(request)
            if response.statusCode == 401, attempt == 0, let refresh {
                await refresh(token)
                continue
            }
            guard (200..<300).contains(response.statusCode) else { throw Failure(status: response.statusCode) }
            return data
        }
        throw URLError(.userAuthenticationRequired)
    }

    func rows<Row: Decodable>(_ table: String, query: [String: String], pageSize: Int = 500) async throws -> [Row] {
        var result: [Row] = []
        var filters = query
        filters["limit"] = String(pageSize)
        while true {
            filters["offset"] = String(result.count)
            let data = try await request(table, query: filters)
            let page = try JSONDecoder().decode([Row].self, from: data)
            result.append(contentsOf: page)
            if page.count < pageSize { return result }
        }
    }

    func upsert(_ table: String, _ body: [String: Any], conflict: String, ignore: Bool = false) async throws {
        try await request(table, method: "POST", query: ["on_conflict": conflict], body: body,
                          prefer: "resolution=\(ignore ? "ignore" : "merge")-duplicates,return=minimal")
    }
}

private func imageURI(_ data: Data?) -> String? {
    guard let data, !data.isEmpty else { return nil }
    let type = data.starts(with: [0x89, 0x50, 0x4e, 0x47]) ? "png"
        : data.starts(with: "RIFF".utf8) ? "webp" : "jpeg"
    return "data:image/\(type);base64," + data.base64EncodedString()
}

private func imageBytes(_ uri: String?) -> Data? {
    guard let uri, uri.hasPrefix("data:image/"), let comma = uri.firstIndex(of: ",") else { return nil }
    return Data(base64Encoded: String(uri[uri.index(after: comma)...]))
}

// PostgreSQL length() counts Unicode scalars. Avoid sending invalid partial strings.
private extension String {
    func limited(_ count: Int) -> String { String(unicodeScalars.prefix(count)) }
}

private func nullable(_ value: Any?) -> Any { value ?? NSNull() }

struct SyncProfile: Codable, Equatable {
    var name: String
    var username: String?
    var bio: String
    var avatar: String?
    var visibility: String
    var unit: String?
    var favorite: Int
    var goal: Int?
    var venuePresets: [VenuePreset]

    private enum CodingKeys: String, CodingKey {
        case name, username, bio, avatar, visibility, unit, favorite, goal
        case venuePresets = "venue_presets"
    }

    init(community: Community, account: String, defaults: UserDefaults = .standard) {
        name = community.name.limited(30)
        username = community.username.isEmpty ? nil : community.username
        bio = community.bio.limited(160)
        avatar = imageURI(community.avatar)
        visibility = community.visibility
        let preference = defaults.string(forKey: "unit" + account)
        unit = preference == "F" || preference == "C" ? preference : nil
        let mode = defaults.string(forKey: "favorite" + account)
        favorite = Mode.allCases.firstIndex { $0.rawValue == mode } ?? 0
        let value = defaults.integer(forKey: "goal" + account)
        // A Watch delivery can create the profile before the phone's first
        // onboarding. Leave the goal unset until preferences are saved.
        goal = (1...30).contains(value) ? value : nil
        // Other people can read shared profile rows. Keep private notes on this device.
        venuePresets = ThermalStore(account: account, defaults: defaults).presets.dropFirst(VenuePreset.starters.count)
            .map { var preset = $0; preset.notes = nil; return preset }
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        name = try fields.decodeIfPresent(String.self, forKey: .name) ?? ""
        username = try fields.decodeIfPresent(String.self, forKey: .username)
        bio = try fields.decodeIfPresent(String.self, forKey: .bio) ?? ""
        avatar = try fields.decodeIfPresent(String.self, forKey: .avatar)
        visibility = try fields.decodeIfPresent(String.self, forKey: .visibility) ?? "private"
        unit = try fields.decodeIfPresent(String.self, forKey: .unit)
        favorite = try fields.decodeIfPresent(Int.self, forKey: .favorite) ?? 0
        goal = try fields.decodeIfPresent(Int.self, forKey: .goal)
        venuePresets = try fields.decodeIfPresent([VenuePreset].self, forKey: .venuePresets) ?? []
    }

    fileprivate func body(_ id: UUID) throws -> [String: Any] {
        // Explicit SQL nulls clear a removed avatar, handle or preference.
        ["id": id.uuidString, "name": name, "username": nullable(username), "bio": bio,
         "avatar": nullable(avatar), "visibility": visibility, "unit": nullable(unit),
         "favorite": favorite, "goal": nullable(goal),
         "venue_presets": try JSONSerialization.jsonObject(with: JSONEncoder().encode(venuePresets)),
         "updated_at": Date().ISO8601Format()]
    }

    // An offline settings change should not replace profile fields edited on web.
    fileprivate func applyingChanges(from old: Self, to update: Self) -> Self {
        var result = self
        if old.name != update.name { result.name = update.name }
        if old.username != update.username { result.username = update.username }
        if old.bio != update.bio { result.bio = update.bio }
        if old.avatar != update.avatar { result.avatar = update.avatar }
        if old.visibility != update.visibility { result.visibility = update.visibility }
        if old.unit != update.unit { result.unit = update.unit }
        if old.favorite != update.favorite { result.favorite = update.favorite }
        if old.goal != update.goal { result.goal = update.goal }
        // Merge by ID so independently saved venues survive a concurrent edit.
        let removed = Set(old.venuePresets.map(\.id)).subtracting(update.venuePresets.map(\.id))
        result.venuePresets.removeAll { removed.contains($0.id) }
        for preset in update.venuePresets where !old.venuePresets.contains(preset) {
            result.venuePresets.removeAll { $0.id == preset.id }
            result.venuePresets.append(preset)
        }
        return result
    }

    func savePreferences(account: String, defaults: UserDefaults = .standard) {
        if let unit { defaults.set(unit, forKey: "unit" + account) }
        if let goal { defaults.set(goal, forKey: "goal" + account) }
        if Mode.allCases.indices.contains(favorite) {
            defaults.set(Mode.allCases[favorite].rawValue, forKey: "favorite" + account)
        }
        let store = ThermalStore(account: account, defaults: defaults)
        let previous = store.presets.dropFirst(VenuePreset.starters.count)
        for preset in previous where !venuePresets.contains(where: { $0.id == preset.id }) {
            store.delete(preset.id)
        }
        for var preset in venuePresets {
            preset.notes = previous.first { $0.id == preset.id }?.notes
            store.save(preset)
        }
    }
}

private extension Date {
    var epochMS: Int64 { Int64((timeIntervalSince1970 * 1_000).rounded()) }
    init(epochMS: Int64) { self.init(timeIntervalSince1970: Double(epochMS) / 1_000) }
}

private extension Mode {
    var index: Int { Mode.allCases.firstIndex(of: self)! }
}

private extension Session {
    func applyingChanges(from old: Session, to update: Session) -> Session {
        var result = update
        if old.date == update.date && old.mode == update.mode && old.saved == update.saved &&
            old.splits == update.splits && old.transitionLags == update.transitionLags &&
            old.endingModality == update.endingModality {
            result = self
            result.id = update.id
        }
        result.notes = old.notes == update.notes ? notes : update.notes
        result.temperature = old.temperature == update.temperature ? temperature : update.temperature
        result.temperatures = old.temperatures == update.temperatures ? temperatures : update.temperatures
        result.venueName = old.venueName == update.venueName ? venueName : update.venueName
        result.humidityPct = old.humidityPct == update.humidityPct ? humidityPct : update.humidityPct
        result.manualAverageBPM = old.manualAverageBPM == update.manualAverageBPM ? manualAverageBPM : update.manualAverageBPM
        result.timeCapMinutes = old.timeCapMinutes == update.timeCapMinutes ? timeCapMinutes : update.timeCapMinutes
        result.thermalComfort = old.thermalComfort == update.thermalComfort ? thermalComfort : update.thermalComfort
        result.moodTag = old.moodTag == update.moodTag ? moodTag : update.moodTag
        return result
    }

    var cloudTemperatures: [String] {
        let label = (mode == .contrast ? Mode.sauna : mode).rawValue + " "
        var readings = temperatures ?? []
        if let index = readings.firstIndex(where: { $0.hasPrefix(label) }) {
            if temperature.isEmpty { readings.remove(at: index) }
            else { readings[index] = label + temperature }
        } else if !temperature.isEmpty, readings.first != temperature {
            readings.insert(label + temperature, at: 0)
        }
        return readings
    }

    var milliseconds: Int64 { max(1, Int64((saved * 1_000).rounded())) }

    func workoutBody(_ id: UUID) -> [String: Any] {
        ["user_id": id.uuidString, "date": date.epochMS, "mode": mode.index, "ms": milliseconds,
         "splits": splits.map { Int64(($0 * 1_000).rounded()) }, "temps": cloudTemperatures,
         "notes": (notes ?? "").limited(160), "session_id": self.id.uuidString,
         "venue_name": (venueName ?? "").limited(80), "humidity_pct": nullable(humidityPct),
         "manual_avg_bpm": nullable(manualAverageBPM.flatMap { (30...240).contains($0) ? $0 : nil }),
         "time_cap_minutes": nullable(timeCapMinutes.flatMap { (1...180).contains($0) ? $0 : nil }),
         "thermal_comfort": nullable(thermalComfort), "mood_tag": (moodTag ?? "").limited(40),
         "ending_modality": nullable(endingModality == .warmRest ? "heat" : endingModality?.rawValue),
         "transition_lags": transitionLags ?? [], "updated_at": Date().ISO8601Format()]
    }
}

private struct WorkoutRow: Decodable {
    let date, ms: Int64
    let mode: Int
    let splits: [Double]
    let temps: [String]
    let session_id: UUID?
    let notes, venue_name, mood_tag: String?
    let humidity_pct, manual_avg_bpm, time_cap_minutes, thermal_comfort: Int?
    let ending_modality: EndingModality?
    let transition_lags: [Int]?

    func session(previous: Session?) -> Session {
        let type = Mode.allCases[mode]
        let label = (type == .contrast ? Mode.sauna : type).rawValue + " "
        let primary = temps.first { $0.hasPrefix(label) }
        let temperature = primary.map { String($0.dropFirst(label.count)) }
            ?? temps.first.flatMap { $0.first?.isNumber == true ? $0 : nil } ?? ""
        var record = Session(id: session_id ?? previous?.id ?? UUID(), date: Date(epochMS: date), mode: type,
                             saved: Double(ms) / 1_000, splits: splits.map { $0 / 1_000 }, temperature: temperature,
                             humidityPct: humidity_pct, venueName: venue_name, manualAverageBPM: manual_avg_bpm,
                             timeCapMinutes: time_cap_minutes, thermalComfort: thermal_comfort, moodTag: mood_tag,
                             endingModality: ending_modality, transitionLags: transition_lags)
        if record.transitionLags?.isEmpty == true { record.transitionLags = nil }
        record.notes = notes
        record.temperatures = temps
        return record
    }
}

private struct FeedRow: Decodable {
    struct Author: Decodable {
        let name, username, avatar: String?
    }
    struct Like: Decodable { let user_id: UUID }
    struct Comment: Decodable {
        let id, user_id: UUID
        let body: String
        let profiles: Author?
    }
    let id, user_id: UUID
    let date, ms: Int64
    let mode: Int
    let caption, visibility: String
    let photo, venue_name, temperature: String?
    let workout_date: Int64?
    let humidity_pct: Int?
    let profiles: Author?
    let likes: [Like]?
    let comments: [Comment]?

    func post(viewer: UUID, blocked: Set<UUID>, record: Session?) -> Community.Post {
        let mine = viewer == user_id
        let hearts = Set((likes ?? []).map(\.user_id)).subtracting(blocked)
        let replies = (comments ?? []).filter { !blocked.contains($0.user_id) }.map {
            Community.Reply(id: $0.id, userID: $0.user_id, author: $0.profiles?.username ?? $0.profiles?.name,
                            body: $0.body)
        }
        return Community.Post(id: id, author: mine ? nil : profiles?.username, mode: Mode.allCases[mode],
                              duration: Double(ms) / 1_000, caption: caption, visibility: visibility,
                              photo: imageBytes(photo), likes: hearts.subtracting([viewer]).count,
                              liked: hearts.contains(viewer), date: Date(epochMS: date),
                              temperature: temperature == "" ? nil : temperature,
                              venueName: venue_name == "" ? nil : venue_name, manualAverageBPM: record?.manualAverageBPM,
                              userID: user_id, authorName: profiles?.name, authorAvatar: imageBytes(profiles?.avatar),
                              workoutDate: workout_date, humidityPct: humidity_pct, replies: replies,
                              sessionID: record?.id)
    }
}

enum SyncOperation: Codable, Equatable {
    case workout(Session), editWorkout(Session, Session), deleteWorkout(Session)
    case post(Community.Post), editPost(Community.Post), deletePost(UUID)
    case like(UUID, Bool), comment(UUID, Community.Reply), deleteComment(UUID)
    case follow(UUID, Bool), block(UUID, Bool)
    case profile(SyncProfile), editProfile(SyncProfile, SyncProfile)
}

struct SyncResult {
    var history: [Session]
    var community: Community
    var profile: SyncProfile
    var message: String?
}

@MainActor
final class SupabaseSync {
    private struct State: Codable {
        var operations: [SyncOperation] = []
        var aliases: [UUID: UUID] = [:]
        var known = Set<UUID>()
        var autoPublish = Set<UUID>()
    }
    private struct Link: Decodable { let target_id: UUID }
    private struct Identifier: Decodable { let id: UUID }

    let userID: UUID
    private let client: SupabaseREST
    private let defaults: UserDefaults
    private let storageKey: String
    private let file: URL?
    private var state: State
    private var syncing = false
    var pending: [SyncOperation] { state.operations }

    convenience init?(auth: AuthSessionManager, defaults: UserDefaults = .standard) {
        guard let provider = auth.provider, let id = auth.session?.userID else { return nil }
        let client = SupabaseREST(provider: provider, refresh: { [weak auth] rejected in
            guard let auth, auth.session?.userID == id, auth.session?.accessToken == rejected else { return }
            await auth.refreshIfNeeded(force: true)
        }) { [weak auth] in
            guard let auth, auth.session?.userID == id else { throw CancellationError() }
            await auth.refreshIfNeeded()
            guard let login = auth.session, login.userID == id, login.expiresAt > Date() else {
                throw URLError(.userAuthenticationRequired)
            }
            return login.accessToken
        }
        self.init(userID: id, client: client, defaults: defaults, directory: .applicationSupportDirectory)
    }

    init(userID: UUID, client: SupabaseREST, defaults: UserDefaults = .standard, directory: URL? = nil) {
        self.userID = userID
        self.client = client
        self.defaults = defaults
        storageKey = "supabase.v1." + userID.uuidString
        file = directory?.appendingPathComponent(storageKey + ".json")
        let data = defaults.data(forKey: storageKey) ?? file.flatMap { try? Data(contentsOf: $0) }
        state = data.flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    // The production queue can include photos. Use an atomic, protected file beside
    // the journal. Injectable defaults also support tests and fallback during file errors.
    private func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        if let file {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                var options: Data.WritingOptions = .atomic
                #if os(iOS)
                options.insert(.completeFileProtectionUntilFirstUserAuthentication)
                #endif
                try data.write(to: file, options: options)
                defaults.removeObject(forKey: storageKey)
                return
            } catch { /* Keep the failed write recoverable from preferences. */ }
        }
        defaults.set(data, forKey: storageKey)
    }

    func enqueue(_ operation: SyncOperation) {
        state.operations.append(operation)
        save()
    }

    // Index both identities once per snapshot. An imported legacy timestamp
    // can be rounded to the adjacent second on a different device.
    private struct SessionIndex {
        private var byID: [UUID: Session] = [:]
        private var bySecond: [Int64: [Session]] = [:]

        init(_ records: [Session] = []) {
            for record in records { insert(record) }
        }

        mutating func insert(_ record: Session) {
            byID[record.id] = record
            bySecond[record.date.epochMS / 1_000, default: []].append(record)
        }

        func match(_ id: UUID?, _ date: Int64, tolerance: Int64 = 1_000) -> Session? {
            if let id, let exact = byID[id] { return exact }
            let second = date / 1_000
            var candidate: Session?
            var distance = tolerance
            for bucket in (second - 1)...(second + 1) {
                for item in bySecond[bucket] ?? [] {
                    let delta = abs(item.date.epochMS - date)
                    if delta == 0 { return item }
                    if delta <= distance { candidate = item; distance = delta }
                }
            }
            return candidate
        }
    }

    // The cloud stores millisecond precision and fewer fields than a Watch timeline.
    // Preserve local timing and thermal details that can't round-trip through the schema.
    static func merge(local: [Session], remote: [Session]) -> [Session] {
        let previous = SessionIndex(local)
        var merged = SessionIndex()
        var result: [Session] = []
        for var item in remote {
            // Web preserves simultaneous saves by advancing a colliding PK by 1 ms.
            // Keep two distinct server rows even when their start times are close.
            guard merged.match(item.id, item.date.epochMS, tolerance: 0) == nil else { continue }
            if let original = previous.match(item.id, item.date.epochMS) {
                if original.date.epochMS == item.date.epochMS && original.mode == item.mode &&
                    original.milliseconds == item.milliseconds &&
                    original.splits.map({ Int64(($0 * 1_000).rounded()) }) == item.splits.map({ Int64(($0 * 1_000).rounded()) }) {
                    item.date = original.date
                    item.saved = original.saved
                    item.splits = original.splits
                    item.timeline = original.timeline
                    item.intervals = original.intervals
                    item.plannedRounds = original.plannedRounds
                }
                if item.endingModality == .heat, original.endingModality == .warmRest { item.endingModality = .warmRest }
                if let bpm = original.manualAverageBPM, !(30...240).contains(bpm), item.manualAverageBPM == nil {
                    item.manualAverageBPM = bpm
                }
                if let cap = original.timeCapMinutes, cap > 180, item.timeCapMinutes == nil { item.timeCapMinutes = cap }
            }
            merged.insert(item)
            result.append(item)
        }
        for item in local where merged.match(item.id, item.date.epochMS) == nil {
            merged.insert(item)
            result.append(item)
        }
        return result.sorted { $0.date > $1.date }
    }

    private var owner: String { "eq." + userID.uuidString }
    private func postID(_ id: UUID) -> UUID { state.aliases[id] ?? id }

    private func link(_ table: String, key: String, id: UUID, enabled: Bool) async throws {
        if enabled {
            // These tables grant INSERT and DELETE only. A retry must not request UPDATE.
            try await client.upsert(table, ["user_id": userID.uuidString, key: id.uuidString],
                                    conflict: "user_id," + key, ignore: true)
        } else {
            try await client.request(table, method: "DELETE", query: ["user_id": owner, key: "eq." + id.uuidString])
        }
    }

    private func publish(_ post: Community.Post, edit: Bool, audience: String) async throws {
        guard let date = post.date?.epochMS ?? post.workoutDate else { throw URLError(.badURL) }
        let workoutDate = post.workoutDate ?? date
        var body: [String: Any] = [
            "date": date, "workout_date": workoutDate, "mode": post.mode.index,
            "ms": max(1, Int64((post.duration * 1_000).rounded())), "venue_name": (post.venueName ?? "").limited(80),
            "temperature": (post.temperature ?? "").limited(24), "humidity_pct": nullable(post.humidityPct)
        ]
        let id = postID(post.id)
        if edit {
            // Journal edits must never restore a deleted post or overwrite another device's caption.
            try await client.request("posts", method: "PATCH", query: ["user_id": owner, "id": "eq." + id.uuidString],
                                     body: body)
            return
        }
        body["caption"] = post.caption.limited(400)
        body["visibility"] = (post.visibility ?? audience) == "followers" ? "followers" : "public"
        body["photo"] = nullable(imageURI(post.photo))
        body["id"] = id.uuidString
        body["user_id"] = userID.uuidString
        do {
            try await client.upsert("posts", body, conflict: "id", ignore: post.visibility == nil)
        } catch let error as SupabaseREST.Failure where error.status == 409 {
            // (user_id, workout_date) is a partial unique index. It cannot be named
            // by PostgREST on_conflict. Resolve a concurrent web publish by its real ID.
            let existing: [Identifier] = try await client.rows("posts", query: [
                "select": "id", "user_id": owner, "workout_date": "eq.\(workoutDate)"
            ])
            guard let actual = existing.first?.id else { throw SupabaseREST.Failure(status: 409) }
            state.aliases[post.id] = actual
            if post.visibility != nil {
                body["id"] = actual.uuidString
                try await client.upsert("posts", body, conflict: "id")
            }
        }
    }

    private func ensureProfile(_ community: Community) async throws -> (SyncProfile, String?) {
        let query = ["id": owner, "select": "*"]
        let rows: [SyncProfile] = try await client.rows("profiles", query: query)
        var profile = SyncProfile(community: community, account: userID.uuidString, defaults: defaults)
        if var current = rows.first {
            if !community.hasSyncedFeed {
                // Migrate custom venues from pre-sync installs once, without
                // replacing venues already stored by another device.
                let existing = Set(current.venuePresets.map(\.id))
                let additions = profile.venuePresets.filter { !existing.contains($0.id) }
                if !additions.isEmpty {
                    current.venuePresets += additions
                    try await client.upsert("profiles", current.body(userID), conflict: "id")
                }
            }
            return (current, nil)
        }
        var message: String?
        do {
            try await client.upsert("profiles", profile.body(userID), conflict: "id", ignore: true)
        } catch let error as SupabaseREST.Failure where [400, 409].contains(error.status) {
            // A legacy local profile can have a short or taken handle, or an oversized avatar.
            // A rejected migration must not prevent the account from syncing its journal.
            profile.username = nil
            profile.avatar = nil
            try await client.upsert("profiles", profile.body(userID), conflict: "id", ignore: true)
            message = "Check your username and avatar in Edit profile."
        }
        // A simultaneous first sign-in on another device may have won the insert.
        let stored: [SyncProfile] = try await client.rows("profiles", query: query)
        return (stored.first ?? profile, message)
    }

    private func workouts(local: [Session]) async throws -> [Session] {
        let rows: [WorkoutRow] = try await client.rows("workouts", query: [
            "user_id": owner, "order": "date.desc", "select": "*"
        ])
        let previous = SessionIndex(local)
        let dates = Set(rows.map(\.date))
        let ids = Set(rows.compactMap(\.session_id))
        var assigned = ids
        return rows.map { row in
            guard row.session_id == nil, let original = previous.match(nil, row.date),
                  original.date.epochMS == row.date || !dates.contains(original.date.epochMS),
                  assigned.insert(original.id).inserted else { return row.session(previous: nil) }
            return row.session(previous: original)
        }
    }

    private func feed(profile: SyncProfile, history: [Session]) async throws -> Community {
        let targets = ["user_id": owner, "select": "target_id", "order": "target_id.asc"]
        let follows: [Link] = try await client.rows("follows", query: targets)
        let blocks: [Link] = try await client.rows("blocks", query: targets)
        // Use left embeds because a public post may have a private author profile.
        let columns = "*,profiles!posts_user_id_fkey(name,username,avatar),likes(user_id)," +
            "comments(id,user_id,body,created_at,profiles!comments_user_id_fkey(name,username))"
        let rows: [FeedRow] = try await client.rows("posts", query: [
            "select": columns, "order": "date.desc,id.asc", "comments.order": "created_at.asc,id.asc"
        ], pageSize: 25)
        var community = Community()
        community.name = profile.name
        community.username = profile.username ?? ""
        community.bio = profile.bio
        community.visibility = profile.visibility
        community.avatar = imageBytes(profile.avatar)
        community.blocked = Set(blocks.map(\.target_id))
        community.following = Set(follows.map(\.target_id)).subtracting(community.blocked)
        let index = SessionIndex(history)
        var seen = Set<UUID>()
        community.posts = rows.compactMap { row in
            guard !community.blocked.contains(row.user_id),
                  row.user_id == userID || row.visibility == "public" || community.following.contains(row.user_id),
                  seen.insert(row.id).inserted else { return nil }
            let record = row.user_id == userID ? index.match(nil, row.workout_date ?? row.date) : nil
            return row.post(viewer: userID, blocked: community.blocked, record: record)
        }
        community.sortPosts()
        community.hiddenPostIDs = Set(history.map(\.id)).subtracting(community.posts.compactMap(\.sessionID))
        return community
    }

    private func insert(_ item: Session, remote: inout [Session]) async throws {
        try await client.upsert("workouts", item.workoutBody(userID), conflict: "user_id,date", ignore: true)
        remote.append(item)
        state.known.insert(item.id)
    }

    private func apply(_ operation: SyncOperation, profile: inout SyncProfile, remote: inout [Session]) async throws {
        switch operation {
        case .profile(let update), .editProfile(_, let update):
            var update = update
            if case .editProfile(let old, _) = operation {
                update = profile.applyingChanges(from: old, to: update)
            }
            try await client.upsert("profiles", update.body(userID), conflict: "id")
            profile = update
        case .workout(let item):
            // Distinguish a replay on a newly paired phone from a lost HTTP
            // response. Persist the intent before the first network write.
            guard !remote.contains(where: { $0.id == item.id || $0.date.epochMS == item.date.epochMS }) else { return }
            state.autoPublish.insert(item.id)
            save()
            try await insert(item, remote: &remote)
        case .editWorkout(let original, let update):
            let previous = remote.first { $0.id == update.id } ?? remote.first { $0.date.epochMS == original.date.epochMS }
            let item = previous?.applyingChanges(from: original, to: update) ?? update
            if let previous, previous.date.epochMS != item.date.epochMS {
                // A changed start time moves the PK. Update in one transaction so a
                // failure cannot leave the session deleted or violate the UUID index.
                try await client.request("workouts", method: "PATCH",
                                         query: ["user_id": owner, "date": "eq.\(previous.date.epochMS)"],
                                         body: item.workoutBody(userID))
            } else {
                try await client.upsert("workouts", item.workoutBody(userID), conflict: "user_id,date")
            }
            remote.removeAll { $0.id == item.id || $0.id == previous?.id || $0.date.epochMS == item.date.epochMS }
            remote.append(item)
            state.known.insert(item.id)
        case .deleteWorkout(let item):
            // Another device may have replaced the deleted workout at this
            // timestamp. Avoid removing an unrelated row on a delayed retry.
            let previous = remote.first { $0.id == item.id } ?? item
            if remote.contains(where: { $0.id != item.id && $0.date.epochMS == previous.date.epochMS }) {
                state.known.insert(item.id)
                return
            }
            try await client.request("workouts", method: "DELETE",
                                     query: ["user_id": owner, "date": "eq.\(previous.date.epochMS)"])
            remote.removeAll { $0.id == item.id || $0.date.epochMS == previous.date.epochMS }
            state.known.insert(item.id)
        case .post(let post):
            let session = post.sessionID ?? post.id
            // An existing workout without a post may have been deliberately
            // unshared. Only an explicit share may restore a missing post.
            guard post.visibility != nil || state.autoPublish.contains(session) else { return }
            try await publish(post, edit: false, audience: profile.visibility)
            state.autoPublish.remove(session)
        case .editPost(let post):
            let item = remote.first { $0.id == post.sessionID }
            let current = item.map { Community.Post.workout($0, preserving: post) } ?? post
            try await publish(current, edit: true, audience: profile.visibility)
        case .deletePost(let id):
            try await client.request("posts", method: "DELETE",
                                     query: ["user_id": owner, "id": "eq." + postID(id).uuidString])
        case .like(let id, let enabled):
            try await link("likes", key: "post_id", id: postID(id), enabled: enabled)
        case .comment(let id, let reply):
            try await client.upsert("comments", [
                "id": reply.id.uuidString, "user_id": userID.uuidString,
                "post_id": postID(id).uuidString, "body": reply.body.limited(500)
            ], conflict: "id", ignore: true)
        case .deleteComment(let id):
            try await client.request("comments", method: "DELETE", query: ["user_id": owner, "id": "eq." + id.uuidString])
        case .follow(let id, let enabled):
            try await link("follows", key: "target_id", id: id, enabled: enabled)
        case .block(let id, let enabled):
            try await link("blocks", key: "target_id", id: id, enabled: enabled)
        }
    }

    func sync(history: [Session], community: Community) async throws -> SyncResult {
        guard !syncing else { throw URLError(.resourceUnavailable) }
        syncing = true
        defer { syncing = false }
        // Snapshot before suspension. JournalStore repeats the pass for actions
        // arriving during a request, without overwriting optimistic UI changes.
        let batch = pending
        var (profile, message) = try await ensureProfile(community)
        // Legacy records have no server UUID. Match their original timestamps
        // even after a local edit moved or deleted the journal entry.
        let originals = batch.compactMap { operation -> Session? in
            switch operation {
            case .editWorkout(let item, _), .deleteWorkout(let item): return item
            default: return nil
            }
        }
        var remote = try await workouts(local: history + originals)
        for operation in batch {
            do {
                try await apply(operation, profile: &profile, remote: &remote)
            } catch let error as SupabaseREST.Failure where [400, 403, 409, 413, 422].contains(error.status) {
                // Reconcile rejected social actions from the authoritative feed.
                // Never drop unsuccessful journal writes or ambiguous network failures.
                switch operation {
                case .workout, .editWorkout, .deleteWorkout: throw error
                case .profile, .editProfile: message = "Couldn’t save your profile. Check your username and avatar."
                default: message = "Couldn’t save a feed change. The feed has been refreshed."
                }
            }
            try Task.checkCancellation()
            state.operations.removeFirst()
            save()
        }

        // Migrate real, previously unsynced history privately. A missing record
        // that was already synced is a deletion on another device.
        var existing = SessionIndex(remote)
        for item in history where item.start == nil && item.saved > 0 && !state.known.contains(item.id) {
            if existing.match(item.id, item.date.epochMS) == nil {
                try await insert(item, remote: &remote)
                existing.insert(item)
            }
        }
        let present = Set(remote.map(\.id))
        let surviving = history.filter { !state.known.contains($0.id) || present.contains($0.id) }
        let merged = Self.merge(local: surviving, remote: remote)
        let community = try await feed(profile: profile, history: merged)
        try Task.checkCancellation()
        state.known.formUnion(present)
        save()
        return SyncResult(history: merged, community: community, profile: profile, message: message)
    }
}
#endif
