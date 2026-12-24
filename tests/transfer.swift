import Foundation

@main
enum TransferTests {
    static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static let watchID = UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!

    static func main() throws {
        var watch = Session(id: watchID, date: start, mode: .contrast, start: start, plannedRounds: 1)
        precondition(GuestCompletion(watch) == nil, "A running session cannot be sent")
        precondition(watch.stageCount(defaultRounds: 5) == 2)
        watch.advanceStage(at: start, defaultRounds: 5)
        precondition(watch.splits.isEmpty, "A zero-length stage cannot advance")
        watch.advanceStage(at: start.addingTimeInterval(60), defaultRounds: 5)
        precondition(watch.stage == .ice)
        watch.advanceStage(at: start.addingTimeInterval(60.1), defaultRounds: 5)
        precondition(watch.splits == [60], "A local setting cannot add rounds to a running timer")
        watch.pause(at: start.addingTimeInterval(60.25))
        var legacyTimer = watch
        legacyTimer.plannedRounds = nil
        precondition(legacyTimer.stageCount(defaultRounds: 2) == 4)
        legacyTimer.advanceStage(at: start.addingTimeInterval(75), defaultRounds: 2)
        precondition(legacyTimer.splits == [60], "Paused timers cannot advance")
        watch.start = start.addingTimeInterval(90)
        watch.pause(at: start.addingTimeInterval(120.5))
        watch.splits.append(watch.saved)
        precondition(watch.saved == 90.75 && watch.intervals?.map(\.duration) == [60.25, 30.5])

        guard let message = GuestCompletion(watch)?.userInfo,
              let received = GuestCompletion(userInfo: message) else { fatalError("Watch round trip") }
        precondition(received.record == watch)
        precondition(received.receipt.userInfo["guest.received.v1"] as? String == watchID.uuidString)
        precondition(GuestReceipt(userInfo: received.receipt.userInfo)?.id == watchID)
        precondition(Journal(history: [watch]).acceptsReceipt(for: watchID))
        precondition(!Journal().acceptsReceipt(for: watchID))
        try testRestoredTimer()
        try testSessionTemperature()
        try testMerge(received)
        try testRecovery(received)
        try testNewPhone(received)
        testRetries(received)
        testIsolation(received)
        try testInvalidMessages(message)
        print("Passed Watch guest transfer tests (v1, relaunch, lost receipts, retries, repair, re-pairing, ordering, timers, temperature, isolation, invalid messages)")
    }

    static func testSessionTemperature() throws {
        var timer = Session(mode: .sauna, start: start)
        precondition(timer.recordedTemperature == nil)
        timer.setTemperature(" 165 ", unit: "F")
        precondition(timer.recordedTemperature == "165°F")
        timer.pause(at: start.addingTimeInterval(60))
        let data = try JSONEncoder().encode(Journal(current: timer))
        guard var restored = try JSONDecoder().decode(Journal.self, from: data).current else {
            fatalError("Missing paused session")
        }
        precondition(restored.recordedTemperature == "165°F")
        precondition(restored.temperatureEntry.value == "165" && restored.temperatureEntry.unit == "F")
        guard let message = GuestCompletion(restored)?.userInfo else { fatalError("Missing completion") }
        precondition(GuestCompletion(userInfo: message)?.record.recordedTemperature == "165°F")

        restored.setTemperature("  ", unit: "F")
        precondition(restored.temperature.isEmpty && restored.recordedTemperature == nil)
        let cleared = try JSONEncoder().encode(Journal(current: restored))
        let reopened = try JSONDecoder().decode(Journal.self, from: cleared)
        precondition(reopened.current == restored)

        var ice = Session(mode: .ice, start: start)
        for value in ["0", "-1.5", "10,5"] {
            ice.setTemperature(value, unit: "C")
            precondition(ice.recordedTemperature == value + "°C")
        }
        ice.setTemperature("10°C", unit: "C")
        precondition(ice.recordedTemperature == "10°C")
        for invalid in ["", "  ", "°F", "NaN°C", "inf°F", "unknown"] {
            ice.temperature = invalid
            precondition(ice.recordedTemperature == nil)
        }
    }

    static func testRecovery(_ completion: GuestCompletion) throws {
        let watch = Journal(history: [completion.record])
        var outbox = GuestOutbox(delivered: [])
        let message = outbox.pending(in: watch, outstanding: []).first!.userInfo!
        let received = GuestCompletion(userInfo: message)!
        let phone = Journal()
        precondition(phone.receiving(received, account: "") { _ in false } == nil,
                     "No receipt if the phone cannot save")
        precondition(phone.receiving(received, account: "profile") { _ in fatalError() } == nil)

        // The first delivery commits. Simulate a lost receipt and reload the
        // phone from the exact bytes written before the Watch retries.
        var storage: Data?
        let saved = phone.receiving(received, account: "") { updated in
            storage = try? JSONEncoder().encode(updated)
            return storage != nil
        }
        precondition(saved?.history == [completion.record])
        let reloaded = try JSONDecoder().decode(Journal.self, from: storage!)
        precondition(outbox.scheduleRetry(for: completion.receipt, failed: false) == 120)
        precondition(outbox.pending(in: watch, outstanding: []).isEmpty)
        precondition(outbox.retryDue(for: completion.receipt))
        let retry = outbox.pending(in: watch, outstanding: []).first!
        let replayed = reloaded.receiving(retry, account: "") { _ in fatalError("A replay needs no write") }
        precondition(replayed?.history == [completion.record])

        // The second receipt arrives before the transport callback.
        let receipt = GuestReceipt(userInfo: retry.receipt.userInfo)!
        precondition(outbox.acknowledge(receipt, in: watch))
        precondition(!outbox.acknowledge(receipt, in: watch))
        precondition(outbox.scheduleRetry(for: receipt, failed: false) == nil)
        let restarted = GuestOutbox(delivered: Array(outbox.delivered))
        precondition(restarted.pending(in: watch, outstanding: []).isEmpty)

        // A journal already containing duplicates keeps the first copy only.
        var changed = completion.record
        changed.temperature = "different"
        let other = Session(mode: .ice, saved: 5)
        let duplicated = Journal(history: [completion.record, other, changed, changed])
        let restored = try Journal.restore(JSONEncoder().encode(duplicated))
        precondition(restored.history == [completion.record, other], "Already acknowledged rows cannot rely on replay")
        precondition(duplicated.receiving(received, account: "") { _ in false } == nil)
        let repaired = duplicated.receiving(received, account: "") { $0.history == [completion.record, other] }
        precondition(repaired?.history == [completion.record, other])
    }

    static func testNewPhone(_ old: GuestCompletion) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SaunaWise-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let phone = GuestJournalFile(directory: root.appendingPathComponent("Phone"))
        let watch = GuestJournalFile(directory: root.appendingPathComponent("Watch"))
        let previous = Session(date: start.addingTimeInterval(-60), mode: .ice, saved: 60)
        let legacy = try JSONEncoder().encode(Journal(history: [previous]))
        let active = Session(date: start, mode: .sauna, start: start)
        try watch.write(Journal(current: active, history: [old.record]))
        let source = try watch.read(legacy: nil)
        let original = GuestOutbox(delivered: [watchID.uuidString])
        precondition(original.pending(in: source, outstanding: []).isEmpty, "Pairing alone cannot replay history")

        // Explicit resend after replacing the iPhone. Simulate an outstanding
        // transfer and a receipt from the previous receiver.
        var outbox = GuestOutbox(delivered: [], replay: UUID())
        let message = outbox.pending(in: source, outstanding: [old.userInfo!]).first!.userInfo!
        precondition(outbox.pending(in: source, outstanding: [message]).isEmpty)
        let current = GuestCompletion(userInfo: message)!
        let receipt = GuestReceipt(userInfo: current.receipt.userInfo)!
        precondition(receipt.replay != nil && receipt.replay == outbox.replay)
        precondition(!outbox.acknowledge(old.receipt, in: source))
        precondition(outbox.scheduleRetry(for: old.receipt, failed: true) == nil)
        precondition(outbox.scheduleRetry(for: receipt, failed: false) == 120)
        precondition(!outbox.retryDue(for: old.receipt))
        precondition(outbox.pending(in: source, outstanding: []).isEmpty)

        // A background callback migrates the old journal. Terminate both apps
        // after committing but before the receipt or retry can run.
        let existing = try phone.read(legacy: legacy)
        precondition(existing.history == [previous])
        let first = existing.receiving(current, account: "") { (try? phone.write($0)) != nil }
        precondition(first?.history == [old.record, previous])
        let stored = try JSONEncoder().encode(outbox)
        var restarted = try JSONDecoder().decode(GuestOutbox.self, from: stored)
        let retry = restarted.pending(in: source, outstanding: []).first!
        precondition(retry.receipt == receipt)
        let reloaded = try phone.read(legacy: legacy)
        precondition(reloaded == first)
        for packet in [retry, old, current, retry] {
            let handled = reloaded.receiving(packet, account: "") { _ in fatalError("Repeated write") }
            precondition(handled?.history == [old.record, previous])
            precondition(reloaded.receiving(packet, account: UUID().uuidString) { _ in fatalError() } == nil)
        }
        precondition(!restarted.acknowledge(GuestReceipt(id: watchID, replay: UUID()), in: source))
        precondition(restarted.acknowledge(receipt, in: source))
        let final = try JSONDecoder().decode(GuestOutbox.self, from: JSONEncoder().encode(restarted))
        precondition(final.pending(in: source, outstanding: []).isEmpty)
        precondition(source.current == active)

        // A damaged journal must never be treated as empty or silently
        // replaced by the pre-migration defaults during a background import.
        try Data("bad data".utf8).write(to: phone.directory.appendingPathComponent("GuestJournal-v1.json"))
        do {
            _ = try phone.read(legacy: legacy)
            fatalError("An unreadable journal must fail closed")
        } catch is DecodingError { }
    }

    static func testRetries(_ completion: GuestCompletion) {
        let record = completion.record
        let manual = Session(mode: .ice, saved: 5)
        var watch = Journal(history: [record, record, manual])
        var outbox = GuestOutbox(delivered: [])
        let outstanding = [completion.userInfo!]
        precondition(outbox.pending(in: watch, outstanding: outstanding).map(\.record) == [manual])
        precondition(outbox.unacknowledged(in: watch).map(\.record) == [record, manual],
                     "A queued background copy must not block live delivery on reconnect")
        precondition(outbox.pending(in: watch, outstanding: []).map(\.record) == [record, manual])
        precondition(!outbox.acknowledge(GuestReceipt(id: UUID()), in: watch))
        watch.current = record
        precondition(!outbox.acknowledge(completion.receipt, in: watch))
        precondition(outbox.pending(in: watch, outstanding: []).map(\.record) == [manual])
        watch.current = nil

        precondition(outbox.scheduleRetry(for: completion.receipt, failed: true) == 30)
        precondition(outbox.unacknowledged(in: watch).first?.receipt == completion.receipt,
                     "A reachable phone can reply during background backoff")
        precondition(outbox.scheduleRetry(for: completion.receipt, failed: true) == nil,
                     "Duplicate callbacks cannot schedule overlapping retries")
        precondition(outbox.pending(in: watch, outstanding: []).map(\.record) == [manual])
        let relaunch = GuestOutbox(delivered: Array(outbox.delivered))
        precondition(relaunch.pending(in: watch, outstanding: []).map(\.record) == [record, manual])
        precondition(relaunch.pending(in: watch, outstanding: outstanding).map(\.record) == [manual])
        for delay: TimeInterval in [60, 120, 240, 480, 960, 1920, 3600, 3600] {
            precondition(outbox.retryDue(for: completion.receipt))
            precondition(outbox.scheduleRetry(for: completion.receipt, failed: true) == delay)
        }
        precondition(outbox.acknowledge(completion.receipt, in: watch))
        precondition(outbox.unacknowledged(in: watch).map(\.record) == [manual],
                     "An acknowledgement retires both delivery paths")
        precondition(!outbox.retryDue(for: completion.receipt), "A late receipt cancels the pending retry")
        precondition(outbox.pending(in: watch, outstanding: []).map(\.record) == [manual])
    }

    static func testRestoredTimer() throws {
        var timer = Session(id: watchID, date: start, mode: .contrast, start: start, plannedRounds: 2)
        timer.advanceStage(at: start.addingTimeInterval(45), defaultRounds: 2)
        timer.pause(at: start.addingTimeInterval(55))
        let data = try JSONEncoder().encode(Journal(current: timer))
        guard var restored = try JSONDecoder().decode(Journal.self, from: data).current else {
            fatalError("Missing current timer after reopening the journal")
        }

        let resume = start.addingTimeInterval(115)
        precondition(restored.start == nil && restored.elapsed(resume) == 55 && restored.stage == .ice,
                     "A minute spent paused must leave the clock and stage unchanged")
        restored.start = resume
        let next = resume.addingTimeInterval(5)
        restored.advanceStage(at: next, defaultRounds: 1)
        precondition(restored.splits == [45, 60] && restored.stage == .sauna,
                     "The second round must follow the saved plan and use cumulative active time")
        precondition(restored.start == resume && restored.elapsed(next.addingTimeInterval(2)) == 62,
                     "Changing stages must preserve the active interval and total")
    }

    static func testMerge(_ completion: GuestCompletion) throws {
        // Existing v1 data with an active phone timer and manual records without intervals.
        let fixture = Data("""
        {
          "current": {"id":"BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB","date":800000500,
                      "start":800000500,"mode":"Steam room","saved":0,"splits":[],"temperature":""},
          "history": [
            {"id":"CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC","date":800000200,
             "mode":"Ice bath","saved":120,"splits":[],"temperature":"10°C"},
            {"id":"DDDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD","date":799999000,
             "mode":"Sauna","saved":600,"splits":[],"temperature":""}
          ]
        }
        """.utf8)
        let original = try JSONDecoder().decode(Journal.self, from: fixture)
        let encoded = try JSONEncoder().encode(original)
        let oldJSON = try JSONSerialization.jsonObject(with: fixture) as! NSDictionary
        let newJSON = try JSONSerialization.jsonObject(with: encoded) as! NSDictionary
        precondition(oldJSON == newJSON, "Journal must retain the v1 schema")
        var phone = original
        precondition(phone.merge(completion, account: "") == .inserted)
        precondition(phone.current == original.current)
        precondition(phone.history == [original.history[0], completion.record, original.history[1]])

        // Simulate a restart after persistence but before the Watch gets its receipt.
        let stored = try JSONEncoder().encode(phone)
        var reloaded = try JSONDecoder().decode(Journal.self, from: stored)
        precondition(reloaded.merge(completion, account: "") == .duplicate)
        var changed = completion.record
        changed.date = start.addingTimeInterval(999)
        precondition(reloaded.merge(GuestCompletion(changed)!, account: "") == .duplicate)
        precondition(reloaded == phone, "Retry must preserve the first copy and the running timer")

        // A distinct ID at the same timestamp is a different session.
        var manual = original.history[0]
        manual.date = start
        var empty = Journal()
        let data = try JSONEncoder().encode(manual)
        let message: [String: Any] = ["guest.id.v1": manual.id.uuidString, "guest.completed.v1": data]
        let legacy = GuestCompletion(userInfo: message)!
        precondition(empty.merge(legacy, account: "") == .inserted)
        precondition(empty.merge(completion, account: "") == .inserted)
        precondition(empty.history.count == 2 && empty.history.contains(manual) && empty.current == nil)
    }

    static func testIsolation(_ completion: GuestCompletion) {
        var running = completion.record
        running.start = start
        for timer in [running, completion.record] {
            var phone = Journal(current: timer)
            let before = phone
            precondition(!phone.acceptsReceipt(for: timer.id))
            precondition(phone.merge(completion, account: "") == .rejected)
            precondition(phone == before, "A running or paused timer owns its ID")
        }
        var paused = Session(id: UUID(uuidString: "EEEEEEEE-EEEE-4EEE-8EEE-EEEEEEEEEEEE")!,
                             date: start, mode: .sauna, start: start)
        paused.pause(at: start.addingTimeInterval(5))
        var phone = Journal(current: paused)
        precondition(phone.merge(completion, account: "") == .inserted && phone.current == paused)
        for before in [Journal(), phone] {
            var localProfile = before
            precondition(localProfile.merge(completion, account: "profile") == .rejected)
            precondition(localProfile == before, "Profiles must reject even duplicate guest records")
        }
    }

    static func testInvalidMessages(_ message: [String: Any]) throws {
        let id = "guest.id.v1", payload = "guest.completed.v1", receipt = "guest.received.v1"
        let data = message[payload] as! Data
        let uuid = watchID.uuidString
        let invalid: [[String: Any]] = [
            [:], [id: uuid], [payload: data], [id: 42, payload: data], [id: uuid, payload: "text"],
            [id: uuid, payload: Data("{".utf8)], [id: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB", payload: data],
            [id: uuid, payload: data, receipt: uuid], [id: uuid, payload: data, "account": "profile"],
            [receipt: "broken"], [receipt: 42], [receipt: uuid, GuestReceipt.replayKey: "broken"],
            [id: uuid, payload: data, GuestReceipt.replayKey: 123],
            [receipt: uuid, GuestReceipt.replayKey: UUID().uuidString, "extra": true]
        ]
        for envelope in invalid {
            precondition(GuestCompletion(userInfo: envelope) == nil)
            precondition(GuestReceipt(userInfo: envelope) == nil)
        }

        let fields = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let invalidFields: [(String, Any)] = [
            ("start", 800_000_000), ("mode", "Unknown"), ("mode", "Sauna"),
            ("date", 1e100), ("saved", -1), ("saved", 1e100), ("plannedRounds", 0),
            ("plannedRounds", 6), ("splits", [10, 20, 30]),
            ("splits", [-1, 90]), ("splits", [70, 30]), ("splits", [100]),
            ("intervals", [["start": 800_000_000, "duration": -1]]),
            ("intervals", [["start": 800_000_000, "duration": 91]]),
            ("intervals", [["start": 800_000_000, "duration": 30], ["start": 800_000_010, "duration": 5]])
        ]
        for (field, value) in invalidFields {
            var malformed = fields
            malformed[field] = value
            let bytes = try JSONSerialization.data(withJSONObject: malformed)
            precondition(GuestCompletion(userInfo: [id: uuid, payload: bytes]) == nil, "Invalid \(field): \(value)")
        }
        for duration in [Double.nan, .infinity, -.infinity, -1] {
            let manual = Session(id: watchID, date: start, mode: .sauna, saved: duration)
            precondition(GuestCompletion(manual) == nil)
        }
    }
}
