import Foundation

enum Mode: String, Codable, CaseIterable {
    case sauna = "Sauna", steam = "Steam room", ice = "Ice bath", contrast = "Contrast"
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
        saved + (start.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }
}

struct Journal: Codable, Equatable {
    var current: Session?
    var history: [Session] = []

    enum MergeResult { case rejected, duplicate, inserted }

    // A replay can be acknowledged without a write. A running or paused timer
    // still owns its ID, even if the Watch claims to have finished it.
    mutating func merge(_ completion: GuestCompletion, account: String) -> MergeResult {
        let record = completion.record
        guard account.isEmpty, current?.id != record.id else { return .rejected }
        if history.contains(where: { $0.id == record.id }) { return .duplicate }
        history.append(record)
        history.sort { $0.date > $1.date }
        return .inserted
    }

    func acceptsReceipt(for id: UUID) -> Bool {
        current?.id != id && history.contains { $0.id == id && $0.start == nil }
    }
}

// Both sides of the v1 transfer use the same checks. Local journal decoding
// stays independent so it can also restore in-progress sessions.
struct GuestCompletion {
    static let identifier = "guest.id.v1"
    private static let payload = "guest.completed.v1"
    private static let receiptKey = "guest.received.v1"
    let record: Session

    init?(_ record: Session) {
        guard record.start == nil, record.saved.isFinite, record.saved >= 0,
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
    }

    init?(userInfo: [String: Any]) {
        guard userInfo.count == 2, let id = userInfo[Self.identifier] as? String,
              let data = userInfo[Self.payload] as? Data,
              let record = try? JSONDecoder().decode(Session.self, from: data),
              id == record.id.uuidString else { return nil }
        self.init(record)
    }

    var userInfo: [String: Any]? {
        guard let data = try? JSONEncoder().encode(record) else { return nil }
        return [Self.identifier: record.id.uuidString, Self.payload: data]
    }

    var receipt: [String: Any] { [Self.receiptKey: record.id.uuidString] }

    static func receiptID(from userInfo: [String: Any]) -> UUID? {
        guard userInfo.count == 1, let text = userInfo[receiptKey] as? String,
              let id = UUID(uuidString: text), id.uuidString == text else { return nil }
        return id
    }
}
