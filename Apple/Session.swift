import Foundation

enum Mode: String, Codable, CaseIterable {
    case sauna = "Sauna", steam = "Steam room", ice = "Ice bath", contrast = "Contrast"
}

struct TimerCommand: Codable, Equatable {
    enum Action: Codable, Equatable {
        case start(Mode, rounds: Int?)
        case pause, resume, nextStage, beginTransition, finish, finishWarmRest

        var finishesSession: Bool { self == .finish || self == .finishWarmRest }
    }

    // The paired device needs the environment, never private preset notes or IDs.
    struct Venue: Codable, Equatable {
        let name: String
        let mode: Mode
        let temperature: String
        let humidityPct: Int

        init(_ preset: VenuePreset) {
            name = preset.name
            mode = preset.mode
            temperature = preset.temperature
            humidityPct = preset.humidityPct
        }
    }

    let id: UUID
    let sequence: Int
    let issuedAt: Date
    let action: Action
    let venue: Venue?

    init(id: UUID = UUID(), sequence: Int, issuedAt: Date, action: Action, venue: VenuePreset? = nil) {
        self.id = id
        self.sequence = sequence
        self.issuedAt = issuedAt
        self.action = action
        self.venue = venue.map(Venue.init)
    }
}

struct TimerTimeline: Codable, Equatable {
    struct Event: Codable, Equatable {
        let command: TimerCommand
        let appliedAt: Date
    }

    let host: UUID
    var events: [Event] = []
}

// A remote timer never occupies the phone's local current slot. A missing
// snapshot means the Watch has not yet confirmed whether Start took effect.
struct WatchHandoff: Codable, Equatable {
    let host: UUID
    let sessionID: UUID
    var snapshot: Session?
    var pending: TimerCommand?

    // A disconnected timer still needs the same origin checks for a late
    // completion, but has no active controls, pending work or session snapshot.
    struct Origin: Codable, Equatable {
        let host: UUID
        let confirmed: [TimerTimeline.Event]?
        let proposedStart: TimerCommand?

        func accepts(_ run: Session) -> Bool {
            guard let timeline = run.timeline, timeline.host == host else { return false }
            if let confirmed { return timeline.events.starts(with: confirmed) }
            // The Watch may finish before Start is acknowledged.
            return timeline.events.first?.command == proposedStart
        }
    }

    var origin: Origin {
        Origin(host: host, confirmed: snapshot?.timeline?.events, proposedStart: snapshot == nil ? pending : nil)
    }

    func accepts(_ run: Session) -> Bool {
        run.id == sessionID && origin.accepts(run)
    }
}

struct Session: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var mode: Mode
    var start: Date?
    var saved: TimeInterval = 0
    var splits: [TimeInterval] = []
    var intervals: [DateInterval]?
    var temperature = ""
    // Older journals use the local round preference until their timer finishes.
    var plannedRounds: Int?
    var timeline: TimerTimeline?
    // Optional so v1 journals and Watch transfers round-trip unchanged.
    var humidityPct: Int?
    var venueName: String?
    var manualAverageBPM: Int?
    var timeCapMinutes: Int?
    var thermalComfort: Int?
    var moodTag: String?
    var endingModality: EndingModality?
    var transitionLags: [Int]?
    var transitionStartedAt: Date?
    // Preserve web journal notes and readings for every stage on a round trip.
    var notes: String?
    var temperatures: [String]?

    // The timestamps of two devices can disagree. Only the host assigns
    // application times, and only the sequence decides command order.
    func hasValidTimeline(finished: Bool) -> Bool {
        guard let events = timeline?.events, let first = events.first,
              first.command.action == .start(mode, rounds: plannedRounds),
              first.appliedAt == date else { return false }
        var seen = Set<UUID>()
        var previous = date
        var running = true
        for (index, event) in events.enumerated() {
            let command = event.command
            guard command.sequence == index + 1, seen.insert(command.id).inserted,
                  command.venue.map({ index == 0 && $0.mode == mode && (0...100).contains($0.humidityPct) }) ?? true,
                  (.distantPast ... Date.distantFuture).contains(command.issuedAt),
                  event.appliedAt >= previous, event.appliedAt <= .distantFuture else { return false }
            previous = event.appliedAt
            switch command.action {
            case .start: guard index == 0 else { return false }
            case .pause, .beginTransition:
                guard running, command.action == .pause || mode == .contrast else { return false }
                running = false
            case .resume:
                guard !running else { return false }
                running = true
            case .nextStage: guard running && mode == .contrast else { return false }
            case .finish, .finishWarmRest:
                return finished && index == events.count - 1 && start == nil
                    && (command.action == .finish || mode == .contrast)
            }
        }
        return !finished && running == (start != nil)
    }

    // The journal keeps the unit with the reading. The input field edits just the number.
    var temperatureEntry: (value: String, unit: String?) {
        let text = temperature.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasSuffix("°C") || text.hasSuffix("°F") else { return (text, nil) }
        return (text.dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines), String(text.suffix(1)))
    }

    var recordedTemperature: String? {
        let number = temperatureEntry.value.replacingOccurrences(of: ",", with: ".")
        guard Double(number)?.isFinite == true else { return nil }
        return temperature.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func setTemperature(_ entry: String, unit: String) {
        temperature = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        if !temperature.isEmpty && temperatureEntry.unit == nil && !unit.isEmpty {
            temperature += "°" + unit
        }
    }

    mutating func pause(at now: Date) {
        guard let start else { return }
        saved = elapsed(now)
        if now > start { intervals = (intervals ?? []) + [DateInterval(start: start, end: now)] }
        self.start = nil
    }

    var stage: Mode { mode == .contrast ? (splits.count.isMultiple(of: 2) ? .sauna : .ice) : mode }
    func stageCount(defaultRounds: Int) -> Int {
        mode == .contrast ? min(5, max(1, plannedRounds ?? defaultRounds)) * 2 : 1
    }

    mutating func advanceStage(at now: Date, defaultRounds: Int) {
        guard start != nil, splits.count + 1 < stageCount(defaultRounds: defaultRounds) else { return }
        let total = elapsed(now)
        guard total > (splits.last ?? 0) else { return }
        splits.append(total)
    }

    func elapsed(_ now: Date) -> TimeInterval {
        let time = max(now, timeline?.events.last?.appliedAt ?? now)
        return saved + (start.map { max(0, time.timeIntervalSince($0)) } ?? 0)
    }
}

struct Journal: Codable, Equatable {
    var current: Session?
    var history: [Session] = []
    var handoff: WatchHandoff?
    private(set) var disconnected: [UUID: WatchHandoff.Origin]?
    // Only the phone's guest journal keeps this index. A delayed retry must
    // never expose an already claimed session to a different signed-in user.
    fileprivate var watchOwners: [UUID: UUID]?
    // A paired Watch can retry a completion after the session was deleted.
    fileprivate var removedWorkoutIDs: Set<UUID>?

    #if os(iOS) || os(macOS)
    // During a claim the guest file briefly holds another account's workouts.
    // Those reserved rows belong only in the destination's Feed.
    fileprivate var feedHistory: [Session] {
        guard let watchOwners else { return history }
        return history.filter { watchOwners[$0.id] == nil }
    }
    #endif

    // Confirm the exact link shown in the alert. A reply or a background
    // completion may already have changed the journal while it was open.
    func disconnecting(_ link: WatchHandoff, account: String, persist: (Journal) -> Bool) -> Journal? {
        guard account.isEmpty, current == nil, handoff == link else { return nil }
        var updated = self
        var origins = disconnected ?? [:]
        origins[link.sessionID] = link.origin
        updated.disconnected = origins
        updated.handoff = nil
        return persist(updated) ? updated : nil
    }

    // Acknowledged Watch entries may never replay. Repair older duplicates on
    // either device at launch as well, preserving the first copy and row order.
    static func restore(_ data: Data) throws -> Journal {
        var journal = try JSONDecoder().decode(Self.self, from: data)
        var seen = Set<UUID>()
        journal.history.removeAll { !seen.insert($0.id).inserted }
        return journal
    }

    enum MergeResult { case rejected, duplicate, inserted }

    // A running or paused local timer still owns its ID. Only its host can
    // resolve a pending remote finish.
    mutating func merge(_ completion: GuestCompletion, account: String) -> MergeResult {
        guard account.isEmpty else { return .rejected }
        return mergeWatch(completion)
    }

    // Only the phone chooses a destination. The Watch's v1 packet cannot
    // select an account or bypass the local timer and handoff checks.
    fileprivate mutating func mergeWatch(_ completion: GuestCompletion) -> MergeResult {
        let record = completion.record
        guard current?.id != record.id else { return .rejected }
        if let handoff, handoff.sessionID == record.id {
            guard handoff.accepts(record) else { return .rejected }
            self.handoff = nil
        } else if let origin = disconnected?[record.id] {
            guard origin.accepts(record) else { return .rejected }
            disconnected?[record.id] = nil
            if disconnected?.isEmpty == true { disconnected = nil }
        }
        if let first = history.firstIndex(where: { $0.id == record.id }) {
            // Repair older duplicate rows on replay, retaining the original.
            history[(first + 1)...].removeAll { $0.id == record.id }
            return .duplicate
        }
        history.append(record)
        history.sort { $0.date > $1.date }
        return .inserted
    }

    // A receipt is safe only for an existing row or a successful write. A
    // failed write leaves both the live journal and any handoff unchanged.
    func receiving(_ completion: GuestCompletion, account: String, persist: (Journal) -> Bool) -> Journal? {
        var updated = self
        guard updated.merge(completion, account: account) != .rejected,
              updated == self || persist(updated) else { return nil }
        return updated
    }

    func acceptsReceipt(for id: UUID) -> Bool {
        current?.id != id && history.contains { $0.id == id && $0.start == nil }
    }
}

// Receiving a completion must commit to disk before releasing a receipt.
// Older installs use the UserDefaults journal until the first successful write.
struct GuestJournalFile {
    let directory: URL
    var owner: UUID?
    private var file: URL {
        let name = owner.map { "Journal-v1-\($0.uuidString).json" } ?? "GuestJournal-v1.json"
        return directory.appendingPathComponent(name)
    }

    func read(legacy: Data?) throws -> Journal {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            guard let legacy else { return Journal() }
            data = legacy
        }
        return try Journal.restore(data)
    }

    func write(_ journal: Journal) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var options: Data.WritingOptions = .atomic
        #if os(iOS) || os(watchOS)
        // Permit locked-screen deliveries after the first unlock following a reboot.
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(journal).write(to: file, options: options)
    }
}

#if os(iOS) || os(macOS)
struct Community: Codable, Equatable {
    struct Reply: Codable, Identifiable, Equatable {
        var id: UUID
        var userID: UUID
        var author: String?
        var body: String
    }

    struct Post: Codable, Identifiable, Equatable {
        let id: UUID
        var author: String?
        var mode: Mode
        var duration: TimeInterval
        var caption: String
        var visibility: String?
        var photo: Data?
        var likes = 0
        var liked = false
        var comments: [String] = []
        var date: Date?
        var temperature: String?
        var venueName: String?
        var manualAverageBPM: Int?
        var userID: UUID?
        var authorName: String?
        var authorAvatar: Data?
        var workoutDate: Int64?
        var humidityPct: Int?
        var replies: [Reply]?
        var sessionID: UUID?

        static func workout(_ item: Session, preserving previous: Post?) -> Post {
            Post(id: previous?.id ?? item.id, mode: item.mode, duration: item.saved,
                 caption: previous?.caption ?? "", visibility: previous?.visibility, photo: previous?.photo,
                 likes: previous?.likes ?? 0, liked: previous?.liked ?? false, comments: previous?.comments ?? [],
                 date: item.date, temperature: item.recordedTemperature,
                 venueName: item.venueName, manualAverageBPM: item.manualAverageBPM,
                 userID: previous?.userID, workoutDate: Int64((item.date.timeIntervalSince1970 * 1000).rounded()),
                 humidityPct: item.humidityPct, replies: previous?.replies, sessionID: item.id)
        }
    }

    var username = ""
    var name = ""
    var bio = ""
    var avatar: Data?
    var visibility = "private"
    var posts: [Post] = []
    var hiddenPostIDs = Set<UUID>()
    var following = Set<UUID>()
    var blocked = Set<UUID>()
    var hasSyncedFeed = false

    // Decode each row independently so a non-session ID cannot discard the
    // user's profile, captions or hidden workouts along with the invalid row.
    private struct StoredPost: Decodable {
        let post: Post?
        init(from decoder: Decoder) { post = try? Post(from: decoder) }
    }

    private struct Stored: Decodable {
        let value: Community
        let migrated: Bool

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Community.CodingKeys.self)
            var profile = Community()
            profile.username = try fields.decodeIfPresent(String.self, forKey: .username) ?? profile.username
            profile.name = try fields.decodeIfPresent(String.self, forKey: .name) ?? ""
            profile.bio = try fields.decodeIfPresent(String.self, forKey: .bio) ?? profile.bio
            profile.avatar = try fields.decodeIfPresent(Data.self, forKey: .avatar)
            profile.visibility = try fields.decodeIfPresent(String.self, forKey: .visibility) ?? "private"
            profile.hiddenPostIDs = try fields.decodeIfPresent(Set<UUID>.self, forKey: .hiddenPostIDs) ?? []
            // v1 stored sample handles here. Only real profile UUIDs survive.
            profile.following = (try? fields.decode(Set<UUID>.self, forKey: .following)) ?? []
            profile.blocked = try fields.decodeIfPresent(Set<UUID>.self, forKey: .blocked) ?? []
            profile.hasSyncedFeed = try fields.decodeIfPresent(Bool.self, forKey: .hasSyncedFeed) ?? false
            if !profile.hasSyncedFeed && profile.username == "you" { profile.username = "" }
            let rows = try fields.decodeIfPresent([StoredPost].self, forKey: .posts) ?? []
            var seen = profile.hiddenPostIDs
            profile.posts = rows.compactMap(\.post).filter {
                ($0.userID != nil || $0.author == nil) && seen.insert($0.id).inserted
            }
            value = profile
            migrated = rows.count != profile.posts.count || !fields.contains(.hiddenPostIDs)
        }
    }

    init() {}
    init(from decoder: Decoder) throws { self = try Stored(from: decoder).value }

    static func read(_ account: String, history: [Session]? = nil, defaults: UserDefaults = .standard,
                     directory: URL? = nil) -> Self {
        if let file = cacheURL(account: account, directory: directory),
           let data = try? Data(contentsOf: file), let value = try? JSONDecoder().decode(Self.self, from: data) {
            return value
        }
        let stored = defaults.data(forKey: "community.v1." + account).flatMap {
            try? JSONDecoder().decode(Stored.self, from: $0)
        }
        var value = stored?.value ?? Self()
        // A signed-in feed can contain other users' posts, and journal entries
        // may have no post (including posts removed on another device).
        if let history, !value.hasSyncedFeed { value.sync(history) }
        if stored?.migrated == true || value.posts != (stored?.value.posts ?? []) {
            value.save(account, defaults: defaults)
        }
        return value
    }

    // Photos can grow well beyond the preferences store's size limit. Keep
    // the signed-in feed in a replaceable per-account cache beside the journal.
    private static func cacheURL(account: String, directory: URL?) -> URL? {
        guard let id = UUID(uuidString: account) else { return nil }
        return directory?.appendingPathComponent("Community-v2-" + id.uuidString + ".json")
    }

    func save(_ account: String, defaults: UserDefaults = .standard, directory: URL? = nil) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        if let directory, let file = Self.cacheURL(account: account, directory: directory) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        } else {
            defaults.set(data, forKey: "community.v1." + account)
        }
    }

    // History owns the workout data. Retain only the user's additions for
    // matching sessions, so a claimed Watch import also leaves the guest feed.
    mutating func sync(_ history: [Session]) {
        let existing = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = hiddenPostIDs
        posts = history.compactMap { item in
            guard item.start == nil, seen.insert(item.id).inserted else { return nil }
            return .workout(item, preserving: existing[item.id])
        }
        sortPosts()
    }

    mutating func delete(_ id: UUID) {
        hiddenPostIDs.insert(id)
        posts.removeAll { $0.id == id }
    }

    mutating func share(_ item: Session, caption: String, visibility: String, photo: Data?) {
        guard item.start == nil else { return }
        hiddenPostIDs.remove(item.id)
        var post = Post.workout(item, preserving: posts.first { $0.id == item.id })
        post.caption = caption
        post.visibility = visibility
        post.photo = photo
        posts.removeAll { $0.id == item.id }
        posts.append(post)
        sortPosts()
    }

    mutating func sortPosts() {
        posts.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }
}
#endif

#if canImport(Combine)
import Combine

// The dashboard, live messages and background deliveries all use the same
// main-actor store. Keep only the currently signed-in profile in memory.
@MainActor
final class JournalStore: ObservableObject {
    static let guest = JournalStore(account: "")
    private static var profile: JournalStore?
    #if os(watchOS) && !TIMER_ONLY
    static var trackWorkout: ((Session?) -> Void)?
    #endif

    static func store(for account: String) -> JournalStore {
        guard !account.isEmpty else { return guest }
        if let profile, profile.account == account { return profile }
        return JournalStore(account: account)
    }

    #if os(iOS) || SUPABASE_SYNC
    static func activate(account: String, sync: SupabaseSync?) {
        profile?.disconnectSync()
        profile = account.isEmpty ? nil : store(for: account)
        if let sync { profile?.connect(sync) }
        retryImports()
        profile?.requestRefresh()
    }
    #endif

    static func retryImports() {
        _ = guest.importWatch(nil, into: profile)
    }

    static func receiveWatch(_ completion: GuestCompletion) -> Bool {
        guest.importWatch(completion, into: profile)
    }

    private let account: String
    private let defaults: UserDefaults
    private let file: GuestJournalFile
    #if os(iOS) || SUPABASE_SYNC
    private var cloud: SupabaseSync?
    private var profileBaseline: SyncProfile?
    private var refreshing: Task<Void, Never>?
    private var changedDuringSync = false
    @Published private(set) var syncMessage: String?
    @Published private(set) var syncing = false
    private var feedDirectory: URL? { cloud == nil ? nil : file.directory }
    #elseif os(macOS)
    private var feedDirectory: URL? { nil }
    #endif
    #if os(iOS) || os(macOS)
    @Published var community = Community() {
        didSet {
            // read() already persists any migration during initial load.
            if !loadFailed && community != oldValue {
                community.save(account, defaults: defaults, directory: feedDirectory)
            }
        }
    }

    // Watch delivery can precede dashboard creation. Queue only new inserts,
    // never the entire restored journal or an acknowledged duplicate.
    private(set) var pendingRecaps = Set<UUID>()
    private(set) var latestInsertion: Session?

    func didPrepareRecap(_ id: UUID) {
        pendingRecaps.remove(id)
    }
    #endif
    @Published private(set) var journal = Journal()
    @Published private(set) var loadFailed = true

    init(account: String, directory: URL = .applicationSupportDirectory, defaults: UserDefaults = .standard) {
        self.account = account
        self.defaults = defaults
        file = GuestJournalFile(directory: directory, owner: UUID(uuidString: account))
        retryLoad()
    }

    func retryLoad() {
        guard loadFailed, account.isEmpty || file.owner != nil else { return }
        do {
            journal = try file.read(legacy: defaults.data(forKey: "journal.v1" + account))
            #if os(iOS) || os(macOS)
            community = Community.read(account, history: journal.feedHistory, defaults: defaults, directory: file.directory)
            #endif
            loadFailed = false
            #if os(iOS) || SUPABASE_SYNC
            if cloud != nil { prepareFeed() }
            #endif
            #if os(watchOS) && !TIMER_ONLY
            Self.trackWorkout?(journal.current)
            #endif
        } catch {
            // Don't replace an unreadable journal on a locked-screen launch.
            loadFailed = true
        }
    }

    func save(_ updated: Journal) -> Bool {
        guard !loadFailed else { return false }
        #if os(iOS) || SUPABASE_SYNC
        var updated = updated
        if cloud != nil { updated.rememberDeletions(from: journal) }
        #endif
        do {
            try file.write(updated)
            #if os(iOS) || os(macOS)
            // All local finishes, edits and Watch imports pass this commit point,
            // even when the dashboard hasn't opened yet.
            if updated.history != journal.history || updated.watchOwners != journal.watchOwners {
                #if os(iOS) || SUPABASE_SYNC
                if cloud != nil {
                    queueHistoryChanges(from: journal.history, to: updated.history)
                } else {
                    community.sync(updated.feedHistory)
                }
                #else
                community.sync(updated.feedHistory)
                #endif
            }
            if updated.history.count > journal.history.count {
                let previous = Set(journal.history.map(\.id))
                let inserted = updated.history.filter { !previous.contains($0.id) }
                pendingRecaps.formUnion(inserted.map(\.id))
                latestInsertion = inserted.first
            } else if updated.history.count < journal.history.count {
                // Claimed Watch rows have left the guest inbox.
                let remaining = Set(updated.history.map(\.id))
                pendingRecaps.formIntersection(remaining)
                if let latestInsertion, !remaining.contains(latestInsertion.id) {
                    self.latestInsertion = nil
                }
            }
            #endif
            journal = updated
            #if os(watchOS) && !TIMER_ONLY
            Self.trackWorkout?(journal.current)
            #endif
            return true
        } catch { return false }
    }

    func disconnect(_ link: WatchHandoff) -> Bool {
        journal.disconnecting(link, account: account, persist: save) != nil
    }

    // A cold background delivery can precede Keychain restoration. Commit
    // such rows to guest storage and claim them on sign-in. A nil completion
    // runs the same migration for already acknowledged legacy transfers.
    func importWatch(_ completion: GuestCompletion?, into profile: JournalStore?) -> Bool {
        retryLoad()
        profile?.retryLoad()
        guard account.isEmpty, !loadFailed else { return false }
        var inbox = journal
        if let completion {
            let id = completion.record.id
            if let owner = inbox.watchOwners?[id] {
                let pending = inbox.history.contains { $0.id == id }
                guard owner == profile?.file.owner else { return !pending }
                if !pending, profile?.journal.acceptsReceipt(for: id) == true { return true }
            }
            if profile?.journal.removedWorkoutIDs?.contains(id) == true { return true }
            guard inbox.merge(completion, account: "") != .rejected else { return false }
        }
        guard let profile else { return inbox == journal || save(inbox) }
        guard let owner = profile.file.owner else { return false }

        // v1 didn't mark imports. Exclude known local phone timers. Manual
        // and older Watch sessions can have no timeline at all.
        let phone = defaults.string(forKey: "timer.host.v1").flatMap(UUID.init(uuidString:))
        var destination = profile.journal
        var owners = inbox.watchOwners ?? [:]
        var moved = Set<UUID>()
        for record in inbox.history {
            if let host = record.timeline?.host, host == phone { continue }
            if let assigned = owners[record.id], assigned != owner { continue }
            guard let transfer = GuestCompletion(record),
                  destination.removedWorkoutIDs?.contains(record.id) == true ||
                    destination.mergeWatch(transfer) != .rejected else { continue }
            owners[record.id] = owner
            moved.insert(record.id)
        }
        if let completion, !moved.contains(completion.record.id) { return false }
        guard !moved.isEmpty else { return true }

        // Reserve ownership before writing the profile. If the app stops
        // between writes, only that account can resume the claim. Remove
        // staged rows only after the destination is durably on disk.
        inbox.watchOwners = owners
        guard inbox == journal || save(inbox), !profile.loadFailed,
              destination == profile.journal || profile.save(destination) else { return false }
        inbox.history.removeAll { moved.contains($0.id) }
        return save(inbox)
    }
}
#endif

#if os(iOS) || SUPABASE_SYNC
private extension Journal {
    mutating func rememberDeletions(from previous: Journal) {
        guard previous.history != history else { return }
        let remaining = Set(history.map(\.id))
        let removed = Set(previous.history.map(\.id)).subtracting(remaining)
        if !removed.isEmpty {
            removedWorkoutIDs = (removedWorkoutIDs ?? []).union(removed)
        }
        removedWorkoutIDs?.subtract(remaining)
    }
}

extension JournalStore {
    func connect(_ sync: SupabaseSync) {
        guard sync.userID == file.owner else { return }
        disconnectSync()
        cloud = sync
        if !loadFailed { prepareFeed() }
    }

    private func prepareFeed() {
        profileBaseline = SyncProfile(community: community, account: account, defaults: defaults)
        if !community.hasSyncedFeed {
            // Old journal previews were never published. Keep the v1 data
            // private and only show actual posts or pending new publications.
            var feed = community
            feed.posts.removeAll { $0.userID == nil }
            community = feed
        }
    }

    private func disconnectSync() {
        refreshing?.cancel()
        refreshing = nil
        syncing = false
        cloud = nil
        profileBaseline = nil
    }

    func refresh() async {
        requestRefresh()
        await refreshing?.value
    }

    // One writer per account. If the user changes data while a pull is in
    // flight, repeat with the new queue instead of replacing the edit.
    func requestRefresh() {
        guard let cloud, !loadFailed, refreshing == nil else { return }
        refreshing = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.syncing = true
            defer {
                if self.cloud === cloud {
                    self.refreshing = nil
                    self.syncing = false
                }
            }
            repeat {
                self.changedDuringSync = false
                do {
                    let result = try await cloud.sync(history: self.journal.history, community: self.community)
                    guard !Task.isCancelled, self.cloud === cloud else { return }
                    if self.changedDuringSync { continue }
                    // Do not replay completions, post, or put cloud imports in
                    // the recap queue. Preserve a timer started during the pull.
                    var updated = self.journal
                    updated.history = result.history
                    updated.rememberDeletions(from: self.journal)
                    if updated != self.journal {
                        try self.file.write(updated)
                        self.journal = updated
                    }
                    var feed = result.community
                    feed.hasSyncedFeed = true
                    self.community = feed
                    result.profile.savePreferences(account: self.account, defaults: self.defaults)
                    self.profileBaseline = SyncProfile(community: feed, account: self.account, defaults: self.defaults)
                    self.syncMessage = result.message
                } catch {
                    guard !Task.isCancelled, self.cloud === cloud else { return }
                    self.syncMessage = "Couldn’t sync. Changes are saved and will retry automatically."
                }
            } while self.changedDuringSync
        }
    }

    private func enqueue(_ operation: SyncOperation) {
        guard let cloud else { return }
        cloud.enqueue(operation)
        changedDuringSync = true
        requestRefresh()
    }

    func owns(_ post: Community.Post) -> Bool {
        post.userID == nil || post.userID == file.owner
    }

    func isViewer(_ userID: UUID) -> Bool { userID == file.owner }

    var myPostCount: Int { community.posts.filter(owns).count }

    func post(for item: Session) -> Community.Post? {
        let date = Int64((item.date.timeIntervalSince1970 * 1000).rounded())
        return community.posts.first {
            owns($0) && ($0.sessionID == item.id || $0.id == item.id || $0.workoutDate == date)
        }
    }

    private func queueHistoryChanges(from old: [Session], to new: [Session]) {
        var previous = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in new where item.start == nil {
            let original = previous.removeValue(forKey: item.id)
            guard item != original else { continue }
            if let original { enqueue(.editWorkout(original, item)) }
            else { enqueue(.workout(item)) }
            let existing = post(for: original ?? item)
            // A private journal entry or a previously deleted post must not be
            // published by editing a check-in or receiving a Watch replay.
            if original != nil && existing == nil { continue }
            guard !community.hiddenPostIDs.contains(item.id) else { continue }
            var post = Community.Post.workout(item, preserving: existing)
            post.userID = file.owner
            replacePost(post)
            if original == nil {
                enqueue(.post(post))
            } else if let original, original.date != item.date || original.mode != item.mode ||
                        original.saved != item.saved || original.venueName != item.venueName ||
                        original.humidityPct != item.humidityPct || original.temperature != item.temperature {
                enqueue(.editPost(post))
            }
        }
        for item in previous.values { enqueue(.deleteWorkout(item)) }
    }

    private func replacePost(_ post: Community.Post) {
        var feed = community
        feed.posts.removeAll { $0.id == post.id }
        feed.posts.append(post)
        feed.sortPosts()
        community = feed
    }

    func share(_ item: Session, caption: String, visibility: String, photo: Data?) {
        guard item.start == nil else { return }
        var post = Community.Post.workout(item, preserving: post(for: item))
        post.userID = file.owner
        post.caption = caption
        post.visibility = visibility
        post.photo = photo
        community.hiddenPostIDs.remove(item.id)
        community.hiddenPostIDs.remove(post.id)
        replacePost(post)
        enqueue(.post(post))
    }

    func deletePost(_ postID: UUID) {
        guard let post = community.posts.first(where: { $0.id == postID }), owns(post) else { return }
        community.delete(postID)
        if let sessionID = post.sessionID { community.hiddenPostIDs.insert(sessionID) }
        enqueue(.deletePost(postID))
    }

    func toggleLike(_ postID: UUID) {
        guard let index = community.posts.firstIndex(where: { $0.id == postID }) else { return }
        community.posts[index].liked.toggle()
        enqueue(.like(postID, community.posts[index].liked))
    }

    func addComment(_ text: String, to postID: UUID) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let userID = file.owner, !body.isEmpty, body.unicodeScalars.count <= 500,
              let index = community.posts.firstIndex(where: { $0.id == postID }) else { return }
        let reply = Community.Reply(id: UUID(), userID: userID, author: community.username, body: body)
        community.posts[index].replies = (community.posts[index].replies ?? []) + [reply]
        enqueue(.comment(postID, reply))
    }

    func removeComment(_ commentID: UUID, from postID: UUID) {
        guard let index = community.posts.firstIndex(where: { $0.id == postID }),
              community.posts[index].replies?.contains(where: { $0.id == commentID && $0.userID == file.owner }) == true
        else { return }
        community.posts[index].replies?.removeAll { $0.id == commentID }
        enqueue(.deleteComment(commentID))
    }

    func toggleFollow(_ userID: UUID) {
        guard userID != file.owner, !community.blocked.contains(userID) else { return }
        let follow = !community.following.contains(userID)
        if follow {
            community.following.insert(userID)
        } else {
            community.following.remove(userID)
            community.posts.removeAll { $0.userID == userID && $0.visibility == "followers" }
        }
        enqueue(.follow(userID, follow))
    }

    func toggleBlock(_ userID: UUID) {
        guard userID != file.owner else { return }
        var feed = community
        let block = !feed.blocked.contains(userID)
        if block {
            if feed.following.remove(userID) != nil { enqueue(.follow(userID, false)) }
            feed.blocked.insert(userID)
            feed.posts.removeAll { $0.userID == userID }
            for index in feed.posts.indices {
                feed.posts[index].replies?.removeAll { $0.userID == userID }
            }
        } else {
            feed.blocked.remove(userID)
        }
        community = feed
        enqueue(.block(userID, block))
    }

    func saveProfile(_ draft: Community, original: Community? = nil) {
        // Another device can change this profile while the editor is open.
        // Preserve any fields the editor did not touch.
        var updated = community
        let original = original ?? community
        if draft.username != original.username { updated.username = draft.username }
        if draft.name != original.name { updated.name = draft.name }
        if draft.bio != original.bio { updated.bio = draft.bio }
        if draft.avatar != original.avatar { updated.avatar = draft.avatar }
        if draft.visibility != original.visibility { updated.visibility = draft.visibility }
        community = updated
        preferencesChanged()
    }

    func preferencesChanged() {
        guard let original = profileBaseline else { return }
        let updated = SyncProfile(community: community, account: account, defaults: defaults)
        guard updated != original else { return }
        profileBaseline = updated
        enqueue(.editProfile(original, updated))
    }
}
#endif

// An explicit replay to a newly paired phone gets a fresh token. A delayed
// receipt from the old phone cannot retire a session from the new replay.
struct GuestReceipt: Hashable {
    private static let key = "guest.received.v1"
    static let replayKey = "guest.replay.v1"
    let id: UUID
    let replay: UUID?

    init(id: UUID, replay: UUID? = nil) {
        self.id = id
        self.replay = replay
    }

    init?(userInfo: [String: Any]) {
        guard let text = userInfo[Self.key] as? String,
              let id = UUID(uuidString: text), id.uuidString == text else { return nil }
        let replay = Self.replayID(in: userInfo)
        guard userInfo.count == (replay == nil ? 1 : 2) else { return nil }
        self.init(id: id, replay: replay)
    }

    static func replayID(in userInfo: [String: Any]) -> UUID? {
        guard let text = userInfo[replayKey] as? String,
              let id = UUID(uuidString: text), id.uuidString == text else { return nil }
        return id
    }

    var userInfo: [String: Any] {
        var values = [Self.key: id.uuidString]
        values[Self.replayKey] = replay?.uuidString
        return values
    }
}

// Both sides of the v1 transfer use the same checks. Local journal decoding
// stays independent so it can also restore in-progress sessions.
struct GuestCompletion {
    static let identifier = "guest.id.v1"
    private static let payload = "guest.completed.v1"
    let record: Session
    let receipt: GuestReceipt

    init?(_ record: Session, replay: UUID? = nil) {
        guard record.start == nil, record.saved.isFinite, record.saved >= 0,
              record.timeline == nil || record.hasValidTimeline(finished: true),
              record.date >= .distantPast, record.date.addingTimeInterval(record.saved) <= .distantFuture,
              record.mode == .contrast || record.splits.isEmpty,
              record.hasValidThermalDetails else { return nil }
        if let rounds = record.plannedRounds {
            guard record.mode == .contrast, (1...5).contains(rounds),
                  record.splits.count <= rounds * 2 else { return nil }
        }

        var previous: TimeInterval = 0
        for split in record.splits {
            guard split >= previous, split <= record.saved else { return nil }
            previous = split
        }

        // Manual and older records can lack intervals. Recorded time excludes pauses.
        var end = Date.distantPast
        var tracked: TimeInterval = 0
        for interval in record.intervals ?? [] {
            guard interval.start >= end, interval.duration > 0, interval.end <= .distantFuture else { return nil }
            end = interval.end
            tracked += interval.duration
        }
        guard tracked <= record.saved else { return nil }
        self.record = record
        receipt = GuestReceipt(id: record.id, replay: replay)
    }

    init?(userInfo: [String: Any]) {
        let replay = GuestReceipt.replayID(in: userInfo)
        guard userInfo.count == (replay == nil ? 2 : 3), let id = userInfo[Self.identifier] as? String,
              let data = userInfo[Self.payload] as? Data,
              let record = try? JSONDecoder().decode(Session.self, from: data),
              id == record.id.uuidString else { return nil }
        self.init(record, replay: replay)
    }

    var userInfo: [String: Any]? {
        guard let data = try? JSONEncoder().encode(record) else { return nil }
        var values: [String: Any] = [Self.identifier: record.id.uuidString, Self.payload: data]
        values[GuestReceipt.replayKey] = receipt.replay?.uuidString
        return values
    }
}

// Watch history is the durable queue. Retry delays are process-local so a
// relaunch can recover even if it interrupted a scheduled retry.
struct GuestOutbox: Codable {
    private enum CodingKeys: CodingKey { case delivered, replay }
    private(set) var delivered: Set<String>
    let replay: UUID?
    private var waiting = Set<UUID>()
    private var delays: [UUID: TimeInterval] = [:]

    init(delivered: [String], replay: UUID? = nil) {
        self.delivered = Set(delivered)
        self.replay = replay
    }

    // A pending background transfer or backoff must not suppress an immediate
    // delivery when the paired phone becomes reachable.
    func unacknowledged(in journal: Journal) -> [GuestCompletion] {
        var seen = Set<UUID>()
        return journal.history.compactMap { record in
            guard record.id != journal.current?.id, !delivered.contains(record.id.uuidString),
                  let completion = GuestCompletion(record, replay: replay),
                  seen.insert(record.id).inserted else { return nil }
            return completion
        }
    }

    func pending(in journal: Journal, outstanding: [[String: Any]]) -> [GuestCompletion] {
        pending(unacknowledged(in: journal), outstanding: outstanding)
    }

    func pending(_ completions: [GuestCompletion], outstanding: [[String: Any]]) -> [GuestCompletion] {
        let queued = Set(outstanding.compactMap { packet -> UUID? in
            guard let completion = GuestCompletion(userInfo: packet),
                  completion.receipt.replay == replay else { return nil }
            return completion.record.id
        })
        return completions.filter { !waiting.contains($0.record.id) && !queued.contains($0.record.id) }
    }

    // A successful transport still needs a phone receipt. Give it longer to
    // arrive than an explicit failure, then back off up to an hour.
    mutating func scheduleRetry(for receipt: GuestReceipt, failed: Bool) -> TimeInterval? {
        let id = receipt.id
        guard receipt.replay == replay, !delivered.contains(id.uuidString),
              waiting.insert(id).inserted else { return nil }
        let delay = min(3600, max(failed ? 30 : 120, (delays[id] ?? 0) * 2))
        delays[id] = delay
        return delay
    }

    mutating func retryDue(for receipt: GuestReceipt) -> Bool {
        receipt.replay == replay && waiting.remove(receipt.id) != nil
    }

    mutating func acknowledge(_ receipt: GuestReceipt, in journal: Journal) -> Bool {
        let id = receipt.id
        guard receipt.replay == replay, journal.acceptsReceipt(for: id),
              delivered.insert(id.uuidString).inserted else { return false }
        waiting.remove(id)
        delays.removeValue(forKey: id)
        return true
    }
}
