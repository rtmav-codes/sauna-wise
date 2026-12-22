import Foundation

private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

// Use the actual message and persistence formats. Delivery is deliberately
// separate from sending so tests can drop a request, a reply, or both.
private struct Pair {
    var phone = Journal()
    var watch = Journal()
    var host = WatchTimerHost(id: UUID())
    let id = UUID()
    let instant = ContinuousClock.now
    var time = base

    mutating func deliver(_ operation: TimerRequest.Operation, delay: Int = 0, canStart: Bool = true,
                          temperature: String = "") -> TimerReply {
        let bytes = try! JSONEncoder().encode(TimerRequest(sessionID: id, operation: operation))
        let packet = try! JSONDecoder().decode(TimerRequest.self, from: bytes)
        let reply = host.respond(to: packet, journal: &watch, canStart: canStart, at: time,
                                 instant: instant.advanced(by: .seconds(delay)), temperature: temperature)
        return try! JSONDecoder().decode(TimerReply.self, from: JSONEncoder().encode(reply))
    }

    mutating func prepare(_ action: TimerCommand.Action) -> TimerRequest.Operation {
        let issued = time.addingTimeInterval(300) // The phone clock is ahead.
        let command = phone.handoff?.snapshot?.command(action, at: issued)
            ?? TimerCommand(sequence: 1, issuedAt: issued, action: action)
        let reply = deliver(.prepare)
        precondition(phone.prepare(command, with: reply))
        precondition(!phone.prepare(command, with: reply), "One outstanding command at a time")
        return .apply(permit: reply.permit!, command: command)
    }

    mutating func restart() throws {
        host = WatchTimerHost(id: host.id)
        phone = try Journal.restore(JSONEncoder().encode(phone))
        watch = try Journal.restore(JSONEncoder().encode(watch))
    }

    mutating func confirm(_ action: TimerCommand.Action, seconds: Double) {
        time = base.addingTimeInterval(seconds)
        let request = prepare(action)
        let reply = deliver(request)
        precondition(phone.reconcile(reply))
    }
}

@main
enum TimerHandoffTests {
    static func main() throws {
        try staleStart()
        try lostReplies()
        try offlineFinish()
        try remoteFinish()
        try lostWatch()
        replay()
        print("Passed timer handoff tests (single host, ordering, timeouts, relaunch, clock changes, offline finish and lost Watch)")
    }

    static func staleStart() throws {
        var pair = Pair()
        let start = TimerCommand.Action.start(.contrast, rounds: 1)
        precondition(pair.deliver(.prepare, canStart: false).permit == nil)
        let delayed = pair.prepare(start)
        let status = pair.deliver(.check)
        precondition(pair.phone.reconcile(status) && pair.phone.handoff == nil)
        _ = pair.deliver(delayed)
        precondition(pair.watch.current == nil, "A check invalidates a late start")

        for reason in ["disconnect", "restart", "expired"] {
            let request = pair.prepare(start)
            if reason == "restart" { try pair.restart() }
            if reason == "disconnect" { pair.host.disconnect() }
            pair.time = base.addingTimeInterval(-300)
            let reply = pair.deliver(request, delay: reason == "expired" ? 7 : 0)
            precondition(pair.phone.reconcile(reply) && pair.phone.handoff == nil)
            precondition(pair.watch.current == nil, "A delayed start must never run after \(reason)")
        }

        let local = TimerCommand(sequence: 1, issuedAt: base, action: start)
        let offer = pair.deliver(.prepare)
        precondition(pair.phone.apply(local, to: UUID(), host: UUID(), at: base))
        precondition(!pair.phone.prepare(local, with: offer), "A local phone timer already owns the slot")
        precondition(pair.watch.apply(local, to: UUID(), host: pair.host.id, at: base))
        precondition(pair.deliver(.prepare).permit == nil, "The Watch is busy")
    }

    static func lostReplies() throws {
        var pair = Pair()
        let request = pair.prepare(.start(.contrast, rounds: 1))
        let start = pair.deliver(request)
        _ = pair.deliver(request)
        try pair.restart()
        let link = pair.phone.handoff!
        precondition(link.pending?.sequence == 1 && link.snapshot == nil && pair.phone.current == nil)
        precondition(!pair.phone.apply(link.pending!, to: UUID(), host: UUID(), at: base))
        precondition(!pair.phone.reconcile(TimerReply(sessionID: pair.id, host: UUID(), status: .missing)))
        precondition(!pair.phone.reconcile(TimerReply(sessionID: UUID(), host: pair.host.id, status: .missing)))
        let status = pair.deliver(.check)
        precondition(pair.phone.reconcile(status) && pair.phone.handoff?.pending == nil)
        precondition(pair.phone.handoff?.snapshot == pair.watch.current && pair.watch.current?.date == base)

        pair.confirm(.pause, seconds: 10)
        precondition(!pair.phone.reconcile(start), "Older acknowledgments cannot undo a pause")
        let lateResume = pair.prepare(.resume)
        let check = pair.deliver(.check)
        precondition(pair.phone.reconcile(check) && pair.phone.handoff?.pending == nil)
        _ = pair.deliver(lateResume)
        precondition(pair.watch.current?.start == nil)
        pair.confirm(.resume, seconds: 15)
        pair.confirm(.nextStage, seconds: 20)
        pair.confirm(.finish, seconds: 30)
        try pair.restart()
        precondition(pair.phone.handoff == nil && pair.watch.current == nil)
        precondition(pair.watch.history == pair.phone.history && pair.phone.history.count == 1)
        let run = pair.phone.history[0]
        precondition(run.id == pair.id && run.saved == 25 && run.splits == [15, 25])
        precondition(run.timeline?.host == pair.host.id)
        precondition(run.timeline?.events.map(\.command.sequence) == [1, 2, 3, 4, 5])
        precondition(run.timeline?.events.last?.appliedAt == base.addingTimeInterval(30))
        precondition(run.timeline?.events.last?.command.issuedAt == base.addingTimeInterval(330))
        precondition(pair.phone.merge(GuestCompletion(run)!, account: "") == .duplicate)
        precondition(pair.phone.history.count == 1, "Live finish followed by background transfer")
    }

    static func offlineFinish() throws {
        var pair = Pair()
        let start = pair.prepare(.start(.steam, rounds: nil))
        var unconfirmed = pair.phone
        let ack = pair.deliver(start)
        precondition(pair.phone.reconcile(ack))
        let request = pair.prepare(.pause)
        let lost = pair.deliver(request)
        pair.host.disconnect()
        try pair.restart()
        let finish = pair.watch.current!.command(.finish, at: base.addingTimeInterval(60))
        precondition(pair.watch.apply(finish, to: pair.id, host: pair.host.id, at: finish.issuedAt))
        try pair.restart()
        let completion = GuestCompletion(pair.watch.history[0])!
        var conflicting = completion.record
        let differentStart = TimerCommand(sequence: 1, issuedAt: base, action: .start(.steam, rounds: nil))
        conflicting.timeline?.events[0] = .init(command: differentStart, appliedAt: base)
        precondition(unconfirmed.merge(GuestCompletion(conflicting)!, account: "") == .rejected)
        precondition(unconfirmed.merge(completion, account: "") == .inserted)
        precondition(unconfirmed.handoff == nil && !unconfirmed.reconcile(ack))
        var checking = pair.phone
        let reply = pair.deliver(.check)
        precondition(checking.reconcile(reply) && checking.handoff == nil && checking.history == pair.watch.history)
        precondition(pair.phone.merge(completion, account: "profile") == .rejected)
        precondition(pair.phone.handoff?.pending != nil)
        precondition(pair.phone.merge(completion, account: "") == .inserted)
        precondition(!pair.phone.reconcile(lost) && pair.phone.handoff == nil)
        precondition(pair.phone == checking && pair.phone.history.count == 1)
    }

    static func remoteFinish() throws {
        var pair = Pair()
        pair.confirm(.start(.ice, rounds: nil), seconds: 0)
        pair.time = base.addingTimeInterval(12)
        let request = pair.prepare(.finish)
        let reply = pair.deliver(request, temperature: "10°C")
        _ = pair.deliver(request)
        try pair.restart()
        let completion = GuestCompletion(pair.watch.history[0])!
        precondition(pair.phone.merge(completion, account: "") == .inserted)
        precondition(!pair.phone.reconcile(reply))
        precondition(pair.phone.history == pair.watch.history && pair.phone.history.count == 1)
        precondition(pair.phone.history.first?.temperature == "10°C")
    }

    static func lostWatch() throws {
        for state in ["pending start", "running", "paused", "pending finish"] {
            var pair = Pair()
            let earlier = Session(date: base.addingTimeInterval(-600), mode: .steam, saved: 120)
            pair.phone.history = [earlier]
            let start = pair.prepare(.start(.sauna, rounds: nil))
            let pending = pair.phone.handoff!
            let reply = pair.deliver(start)
            if state != "pending start" {
                precondition(pair.phone.reconcile(reply))
                precondition(pair.phone.disconnecting(pending, account: "") { _ in true } == nil,
                             "A stale prompt cannot disconnect a newly confirmed timer")
            }
            if state == "paused" { pair.confirm(.pause, seconds: 10) }
            if state == "pending finish" { _ = pair.prepare(.finish) }
            pair.host.disconnect()
            try pair.restart()

            let locked = pair.phone
            let link = locked.handoff!
            precondition(!pair.phone.reconcile(TimerReply(sessionID: pair.id, host: UUID(), status: .missing)))
            precondition(pair.phone == locked, "A replacement Watch cannot clear the lock")
            precondition(locked.disconnecting(link, account: "profile") { _ in true } == nil)
            precondition(locked.disconnecting(link, account: "") { _ in false } == nil, "Write failure")
            let local = TimerCommand(sequence: 1, issuedAt: base, action: .start(.ice, rounds: nil))
            precondition(!pair.phone.apply(local, to: UUID(), host: UUID(), at: base))
            pair.phone = locked.disconnecting(link, account: "") { _ in true }!
            try pair.restart()
            precondition(pair.phone.handoff == nil && pair.phone.current == nil && pair.phone.history == [earlier])
            precondition(!pair.phone.acceptsReceipt(for: pair.id) && !pair.phone.reconcile(reply))
            precondition(!pair.phone.prepare(local, with: TimerReply(sessionID: pair.id, host: pair.host.id,
                                                                     status: .missing, permit: UUID())))
            precondition(!pair.phone.apply(local, to: pair.id, host: UUID(), at: base), "Reserved ID")

            // Both a fresh local timer and a new Watch handoff must survive
            // delayed status replies and a valid completion from the old host.
            var next = Pair()
            next.phone = pair.phone
            next.confirm(.start(.steam, rounds: nil), seconds: 60)
            let newLink = next.phone.handoff!
            precondition(next.phone.disconnecting(link, account: "") { _ in true } == nil)
            precondition(!next.phone.reconcile(reply))
            precondition(pair.phone.apply(local, to: UUID(), host: UUID(), at: base))
            let fresh = pair.phone.current!
            let finish = pair.watch.current!.command(.finish, at: base.addingTimeInterval(30))
            precondition(pair.watch.apply(finish, to: pair.id, host: pair.host.id, at: finish.issuedAt))
            let record = pair.watch.history[0]
            var other = record
            other.timeline = TimerTimeline(host: UUID(), events: record.timeline!.events)
            precondition(pair.phone.merge(GuestCompletion(other)!, account: "") == .rejected)
            other = record
            let differentStart = TimerCommand(sequence: 1, issuedAt: base, action: .start(.sauna, rounds: nil))
            other.timeline?.events[0] = .init(command: differentStart, appliedAt: base)
            precondition(pair.phone.merge(GuestCompletion(other)!, account: "") == .rejected)
            other.timeline = nil
            precondition(pair.phone.merge(GuestCompletion(other)!, account: "") == .rejected)
            let completion = GuestCompletion(record)!
            var arrivedFirst = locked
            precondition(arrivedFirst.merge(completion, account: "") == .inserted)
            precondition(arrivedFirst.disconnecting(link, account: "") { _ in true } == nil)
            precondition(pair.phone.receiving(completion, account: "") { _ in false } == nil)
            precondition(pair.phone.merge(completion, account: "") == .inserted)
            precondition(pair.phone.merge(completion, account: "") == .duplicate)
            precondition(pair.phone.current == fresh && pair.phone.history == [record, earlier])
            precondition(pair.phone.disconnected == nil)
            precondition(next.phone.merge(completion, account: "") == .inserted && next.phone.handoff == newLink)
        }
    }

    static func replay() {
        var journal = Journal()
        let host = UUID(), id = UUID()
        let start = TimerCommand(sequence: 1, issuedAt: base, action: .start(.contrast, rounds: 1))
        precondition(journal.apply(start, to: id, host: host, at: base))
        let stage = journal.current!.command(.nextStage, at: base.addingTimeInterval(5))
        let gap = TimerCommand(sequence: 3, issuedAt: base, action: .pause)
        let reused = TimerCommand(id: start.id, sequence: 2, issuedAt: base, action: .nextStage)
        precondition(!journal.apply(gap, to: id, host: host, at: stage.issuedAt))
        precondition(!journal.apply(reused, to: id, host: host, at: stage.issuedAt))
        precondition(!journal.apply(stage, to: id, host: UUID(), at: stage.issuedAt))
        precondition(journal.apply(stage, to: id, host: host, at: stage.issuedAt))
        precondition(!journal.apply(stage, to: id, host: host, at: stage.issuedAt))
        precondition(journal.current?.elapsed(base) == 5)
        precondition(journal.apply(gap, to: id, host: host, at: base), "Clock moved backwards")
        precondition(journal.current?.saved == 5)
        let finish = journal.current!.command(.finish, at: base)
        precondition(journal.apply(finish, to: id, host: host, at: base))
        precondition(!journal.apply(finish, to: id, host: host, at: base))
        precondition(!journal.apply(start, to: id, host: host, at: base))
        precondition(journal.history.count == 1 && GuestCompletion(journal.history[0]) != nil)
        var broken = journal.history[0]
        broken.timeline?.events.remove(at: 1)
        precondition(GuestCompletion(broken) == nil)
    }
}
