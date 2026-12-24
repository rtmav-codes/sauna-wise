import Foundation

extension Session {
    func command(_ action: TimerCommand.Action, at now: Date) -> TimerCommand {
        TimerCommand(sequence: (timeline?.events.count ?? 0) + 1, issuedAt: now, action: action)
    }
}

extension Journal {
    // Both local controls and live messages use this same host-side transition.
    // Legacy timers can still finish locally without inventing a command log.
    @discardableResult
    mutating func apply(_ command: TimerCommand, to id: UUID, host: UUID, at now: Date,
                        defaultRounds: Int = 2, temperature: String = "") -> Bool {
        guard handoff == nil, disconnected?[id] == nil, !history.contains(where: { $0.id == id }),
              (.distantPast ... Date.distantFuture).contains(command.issuedAt) else { return false }
        if case let .start(mode, rounds) = command.action {
            guard current == nil, command.sequence == 1,
                  command.venue.map({ $0.mode == mode && (0...100).contains($0.humidityPct) }) ?? true,
                  mode == .contrast ? (1...5).contains(rounds ?? 0) : rounds == nil else { return false }
            let first = TimerTimeline.Event(command: command, appliedAt: now)
            current = Session(id: id, date: now, mode: mode, start: now, plannedRounds: rounds,
                              timeline: TimerTimeline(host: host, events: [first]))
            if let venue = command.venue {
                current?.temperature = venue.temperature
                current?.humidityPct = venue.humidityPct
                current?.venueName = venue.name.isEmpty ? nil : venue.name
            }
            return true
        }

        guard var run = current, run.id == id, command.venue == nil else { return false }
        if let timeline = run.timeline {
            guard timeline.host == host, timeline.events.count + 1 == command.sequence,
                  !timeline.events.contains(where: { $0.command.id == command.id }) else { return false }
        }
        // A backwards clock adjustment cannot undo an accepted stage or
        // overlap the previous active interval.
        let time = max(now, run.timeline?.events.last?.appliedAt ?? run.start ?? run.intervals?.last?.end ?? run.date)
        switch command.action {
        case .start: return false
        case .pause:
            guard run.start != nil else { return false }
            run.pause(at: time)
        case .resume:
            guard run.start == nil else { return false }
            if let began = run.transitionStartedAt {
                run.recordTransition(seconds: time.timeIntervalSince(began))
                run.transitionStartedAt = nil
            }
            run.start = time
        case .nextStage, .beginTransition:
            let count = run.splits.count
            run.advanceStage(at: time, defaultRounds: defaultRounds)
            guard run.splits.count > count else { return false }
            if command.action == .beginTransition {
                // Split before pausing so the next stage is ready to start.
                run.pause(at: time)
                run.transitionStartedAt = time
            } else {
                run.recordTransition(seconds: 0)
            }
        case .finish, .finishWarmRest:
            guard command.action == .finish || run.mode == .contrast else { return false }
            run.pause(at: time)
            if run.mode == .contrast {
                run.finishContrast(warmRest: command.action == .finishWarmRest)
            }
            // Watch controls store the reading in the active session, including across relaunch.
            if run.mode != .contrast, !temperature.isEmpty { run.temperature = temperature }
        }
        run.timeline?.events.append(.init(command: command, appliedAt: time))
        if command.action.finishesSession {
            history.insert(run, at: 0)
            current = nil
        } else {
            current = run
        }
        return true
    }
}

// These messages only travel via sendMessageData. A check never includes a
// command, even if the caller still has an unresolved Start in its journal.
struct TimerRequest: Codable {
    enum Operation: Codable {
        case prepare
        case apply(permit: UUID, command: TimerCommand)
        case check
    }
    let sessionID: UUID
    let operation: Operation
}

struct TimerReply: Codable {
    enum Status: Codable { case missing, active(Session), completed(Session) }
    let sessionID: UUID
    let host: UUID
    let status: Status
    var permit: UUID?
}

struct WatchTimerHost {
    let id: UUID
    // A single-use offer lives for a few seconds on a monotonic clock. A
    // disconnect, process restart or status query invalidates a delayed packet.
    private var offer: (session: UUID, permit: UUID, expires: ContinuousClock.Instant)?

    init(id: UUID) { self.id = id }

    mutating func disconnect() { offer = nil }

    mutating func respond(to request: TimerRequest, journal: inout Journal, canStart: Bool,
                          at now: Date, instant: ContinuousClock.Instant = .now,
                          temperature: String = "") -> TimerReply {
        let id = request.sessionID
        let previous = offer
        offer = nil
        if case let .apply(permit, command) = request.operation,
           let previous, previous.session == id, previous.permit == permit, instant < previous.expires {
            let local = journal.current
            if (local == nil && canStart) || (local?.id == id && local?.timeline?.host == self.id) {
                journal.apply(command, to: id, host: self.id, at: now, temperature: temperature)
            }
        }

        let status: TimerReply.Status
        if let completed = journal.history.first(where: { $0.id == id }) {
            status = .completed(completed)
        } else if let run = journal.current, run.id == id {
            status = .active(run)
        } else {
            status = .missing
        }
        if case .prepare = request.operation,
           (journal.current == nil && canStart) || journal.current?.id == id {
            offer = (id, UUID(), instant.advanced(by: .seconds(6)))
        }
        return TimerReply(sessionID: id, host: self.id, status: status, permit: offer?.permit)
    }
}

extension Journal {
    // Persist the proposed command before sending. A stale phone control
    // cannot operate on another stage or a different paired Watch.
    mutating func prepare(_ command: TimerCommand, with reply: TimerReply) -> Bool {
        guard current == nil, reply.permit != nil, handoff?.pending == nil, disconnected?[reply.sessionID] == nil,
              !history.contains(where: { $0.id == reply.sessionID }) else { return false }
        switch reply.status {
        case .missing:
            guard handoff == nil, case .start = command.action, command.sequence == 1 else { return false }
            handoff = WatchHandoff(host: reply.host, sessionID: reply.sessionID, pending: command)
        case .active(let run):
            guard handoff?.sessionID == reply.sessionID, handoff?.host == reply.host,
                  handoff?.snapshot == run, command.sequence == (run.timeline?.events.count ?? 0) + 1
            else { return false }
            handoff?.pending = command
        case .completed: return false
        }
        return true
    }

    // A check observes the host's state and revokes its prior offer. It can
    // settle a lost reply whether the command was applied or never arrived.
    mutating func reconcile(_ reply: TimerReply) -> Bool {
        guard let link = handoff, link.host == reply.host, link.sessionID == reply.sessionID else { return false }
        switch reply.status {
        case .missing:
            guard link.snapshot == nil else { return false }
            handoff = nil
        case .active(let run):
            guard link.accepts(run), run.hasValidTimeline(finished: false) else { return false }
            handoff?.snapshot = run
            handoff?.pending = nil
        case .completed(let record):
            guard record.id == link.sessionID, let completion = GuestCompletion(record),
                  merge(completion, account: "") != .rejected else { return false }
        }
        return true
    }
}

#if os(iOS)
import SwiftUI
import WatchConnectivity

@MainActor
final class WatchTimerLink: ObservableObject {
    static let shared = WatchTimerLink()
    private let store = JournalStore.guest
    @Published private(set) var reachable = false
    @Published private(set) var message = ""
    @Published private var requestID: UUID?
    var busy: Bool { requestID != nil }

    func refresh(_ session: WCSession) {
        reachable = session.activationState == .activated && session.isReachable
        if reachable { check() } else { cancelRequest() }
    }

    // Leaving the app during preparation must not cause a start on return.
    // Commands already sent remain pending until the Watch confirms its state.
    func cancelRequest() { requestID = nil }

    func disconnect(_ link: WatchHandoff) {
        guard store.journal.handoff == link else { return }
        guard store.disconnect(link) else {
            message = "Couldn’t disconnect the Watch timer. Try again."
            return
        }
        // Ignore any outstanding reply. Never send a command to a replacement Watch.
        cancelRequest()
        message = "Watch timer disconnected on this iPhone."
    }

    func check() {
        guard let link = store.journal.handoff, !busy else { return }
        send(TimerRequest(sessionID: link.sessionID, operation: .check), receive: accept)
    }

    func submit(_ action: TimerCommand.Action, venue: VenuePreset? = nil) {
        let journal = store.journal
        guard !busy, journal.current == nil, journal.handoff?.pending == nil else { return }
        let command: TimerCommand
        if case .start = action {
            guard journal.handoff == nil else { return }
            command = TimerCommand(sequence: 1, issuedAt: Date(), action: action, venue: venue)
        } else if let run = journal.handoff?.snapshot {
            command = run.command(action, at: Date())
        } else {
            return
        }

        let id = journal.handoff?.sessionID ?? UUID()
        send(TimerRequest(sessionID: id, operation: .prepare)) { [self] reply in
            var updated = store.journal
            guard let permit = reply.permit, updated.prepare(command, with: reply) else {
                if updated.handoff != nil { accept(reply) }
                else { message = "Open the session menu on your Watch and try again." }
                return
            }
            guard store.save(updated) else { message = "Couldn’t save this command."; return }
            send(TimerRequest(sessionID: id, operation: .apply(permit: permit, command: command)),
                 receive: accept)
        }
    }

    private func accept(_ reply: TimerReply) {
        var updated = store.journal
        guard let link = updated.handoff else { return } // Background completion arrived first.
        guard updated.reconcile(reply) else {
            message = "Check the original Watch to confirm the timer."
            return
        }
        // A timer reply can beat the Watch's queued completion, including
        // when a guest timer finishes after sign-in. Use the same importer.
        let saved: Bool
        if case .completed(let record) = reply.status, let completion = GuestCompletion(record) {
            saved = JournalStore.receiveWatch(completion)
        } else {
            saved = store.save(updated)
        }
        guard saved else {
            message = "Check the original Watch to confirm the timer."
            return
        }
        switch reply.status {
        case .missing: message = "Start canceled. The Watch did not start a timer."
        case .completed: message = "Watch session saved in Activities."
        case .active(let run):
            if let pending = link.pending, run.timeline?.events.contains(where: { $0.command == pending }) != true {
                message = "Command canceled. Check the latest Watch status before trying again."
            }
        }
    }

    private func send(_ request: TimerRequest, receive: @escaping (TimerReply) -> Void) {
        guard reachable, WCSession.default.activationState == .activated, WCSession.default.isReachable,
              let data = try? JSONEncoder().encode(request) else {
            message = "Open SaunaWise on your Watch to reconnect."
            return
        }
        message = ""
        let token = UUID()
        requestID = token
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        let finish: @MainActor (Data?) -> Void = { [self] data in
            guard requestID == token else { return }
            requestID = nil
            guard .now < deadline, let data, let reply = try? JSONDecoder().decode(TimerReply.self, from: data),
                  reply.sessionID == request.sessionID else {
                message = "The Watch didn’t reply. Check the connection and try again."
                if case .apply = request.operation { check() }
                return
            }
            receive(reply)
        }
        WCSession.default.sendMessageData(data) { data in
            DispatchQueue.main.async { finish(data) }
        } errorHandler: { _ in
            DispatchQueue.main.async { finish(nil) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish(nil) }
    }
}
#endif
