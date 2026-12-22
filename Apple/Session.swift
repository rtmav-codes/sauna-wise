import Foundation

enum Mode: String, Codable, CaseIterable {
    case sauna = "Sauna", steam = "Steam room", ice = "Ice bath", contrast = "Contrast"
}

struct TimerCommand: Codable, Equatable {
    enum Action: Codable, Equatable {
        case start(Mode, rounds: Int?)
        case pause, resume, nextStage, finish
    }

    var id = UUID()
    let sequence: Int
    let issuedAt: Date
    let action: Action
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
                  (.distantPast ... Date.distantFuture).contains(command.issuedAt),
                  event.appliedAt >= previous, event.appliedAt <= .distantFuture else { return false }
            previous = event.appliedAt
            switch command.action {
            case .start: guard index == 0 else { return false }
            case .pause:
                guard running else { return false }
                running = false
            case .resume:
                guard !running else { return false }
                running = true
            case .nextStage: guard running && mode == .contrast else { return false }
            case .finish: return finished && index == events.count - 1 && start == nil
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
        let record = completion.record
        guard account.isEmpty, current?.id != record.id else { return .rejected }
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
    private var file: URL { directory.appendingPathComponent("GuestJournal-v1.json") }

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

// An explicit replay to a newly paired phone gets a fresh token. A delayed
// receipt from the old phone cannot retire a session from the new replay.
struct GuestReceipt: Equatable {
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
              record.mode == .contrast || record.splits.isEmpty else { return nil }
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

    func pending(in journal: Journal, outstanding: [[String: Any]]) -> [GuestCompletion] {
        var queued = Set(outstanding.compactMap { packet -> UUID? in
            guard let completion = GuestCompletion(userInfo: packet),
                  completion.receipt.replay == replay else { return nil }
            return completion.record.id
        })
        return journal.history.compactMap { record in
            guard record.id != journal.current?.id, !delivered.contains(record.id.uuidString),
                  !waiting.contains(record.id), let completion = GuestCompletion(record, replay: replay),
                  queued.insert(record.id).inserted else { return nil }
            return completion
        }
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
