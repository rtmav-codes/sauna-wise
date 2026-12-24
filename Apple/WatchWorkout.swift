#if os(watchOS) && !TIMER_ONLY
import HealthKit
import SwiftUI
import WatchKit

@MainActor
final class WatchWorkoutRecovery: NSObject, WKApplicationDelegate {
    func handleActiveWorkoutRecovery() {
        let journal = JournalStore.guest
        journal.retryLoad()
        if !journal.loadFailed { WatchWorkout.shared.recover() }
    }
}

/// Retained for the lifetime of the app, independent of the selected page,
/// scene phase or wrist position. Only committed timer changes stop collection.
@MainActor
final class WatchWorkout: NSObject, ObservableObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    static let shared = WatchWorkout()

    @Published private(set) var pulse = WatchPulse()
    @Published private(set) var status: String?
    private let store = HKHealthStore()
    private let heartRate = HKQuantityType(.heartRate)
    private let workoutType = HKObjectType.workoutType()
    private var run: Session?
    var isTracking: Bool { run != nil }
    private var firstLoad = true
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var query: HKAnchoredObjectQuery?
    private var anchor: HKQueryAnchor?
    private var monitor = WatchPulseMonitor(start: Date())
    private var clock: Task<Void, Never>?
    private var retryWorkoutAt = Date.distantPast
    private var recoveryDeadline: Date?
    private var interrupted = false
    private var lastBuilderTime: Date?

    func requestAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HKError(.errorHealthDataUnavailable) }
        try await store.requestAuthorization(toShare: [workoutType], read: [heartRate])
        // Completion doesn't reveal read permission. Only samples demonstrate access.
        if let run, run.start != nil { begin(run) }
    }

    func track(_ current: Session?) {
        let restoring = firstLoad
        firstLoad = false
        let newRun = current?.id != run?.id
        let changed = newRun || current?.start != run?.start
        if newRun {
            clock?.cancel()
            clock = nil
            stopQuery()
            endWorkout()
            anchor = nil
            pulse = WatchPulse()
            status = nil
            interrupted = false
            recoveryDeadline = nil
            retryWorkoutAt = .distantPast
        }
        run = current
        guard let current, HKHealthStore.isHealthDataAvailable() else { return }
        if changed {
            monitor = WatchPulseMonitor(start: Date())
            pulse.update(added: [], deleted: [], run: current, now: Date())
            interrupted = false
            retryWorkoutAt = .distantPast
        }
        if restoring { recover() }
        guard current.start != nil else {
            clock?.cancel()
            clock = nil
            stopQuery()
            if session?.state == .running { session?.pause() }
            return
        }
        guard store.authorizationStatus(for: workoutType) != .notDetermined else { return }
        begin(current)
    }

    // Both launch paths can race. Rejoin at most one active session, and
    // never let an old completion take over a newer timer.
    func recover() {
        guard session == nil, recoveryDeadline == nil,
              store.authorizationStatus(for: workoutType) == .sharingAuthorized else { return }
        let id = run?.id
        recoveryDeadline = Date().addingTimeInterval(5)
        store.recoverActiveWorkoutSession { [weak self] recovered, _ in
            Task { @MainActor in
                guard let self, self.run?.id == id, self.recoveryDeadline != nil else {
                    recovered?.end()
                    return
                }
                self.recoveryDeadline = nil
                guard let active = self.run else {
                    recovered?.end()
                    return
                }
                if let recovered { self.attach(recovered, start: nil) }
                self.track(active)
            }
        }
    }

    private func begin(_ current: Session) {
        if query == nil { listen(current) }
        checkWorkout(at: Date())
        guard clock == nil else { return }
        clock = Task { [weak self] in
            let timer = ContinuousClock()
            var next = timer.now
            while !Task.isCancelled {
                self?.tick(at: Date())
                next += .seconds(1)
                if next < timer.now { next = timer.now + .seconds(1) }
                do { try await timer.sleep(until: next) }
                catch { return }
            }
        }
    }

    private func tick(at now: Date) {
        guard let run, let start = run.start else { return }
        checkWorkout(at: now)
        if monitor.shouldRestartQuery(at: now) { listen(run) }
        if let builder { readBuilder(builder, now: now) }
        pulse.refresh(run: run, now: now)
        let message: String?
        if interrupted {
            message = "Another workout took over. End it, then pause and resume this timer."
        } else if store.authorizationStatus(for: workoutType) != .sharingAuthorized {
            message = "Allow Workouts for SaunaWise in Health for wrist-down readings."
        } else if session == nil && recoveryDeadline == nil {
            message = "Retrying the workout. Check Workouts access in Health."
        } else if now.timeIntervalSince(start) >= WatchPulseMonitor.stall && pulse.bpm(since: start, now: now) == nil {
            message = "Waiting for a reading. Check Watch fit and Heart Rate access in Health."
        } else {
            message = nil
        }
        if status != message { status = message }
    }

    private func stopQuery() {
        if let query { store.stop(query) }
        query = nil
    }

    private func listen(_ current: Session) {
        stopQuery()
        guard let start = current.start else { return }
        let predicate = HKQuery.predicateForSamples(withStart: current.intervals?.first?.start ?? start,
                                                     end: nil, options: .strictStartDate)
        let receive: @Sendable (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = {
            [weak self] query, samples, removed, next, error in
            let added = (samples as? [HKQuantitySample] ?? []).compactMap(PulseReading.init)
            let deleted = removed?.map(\.uuid) ?? []
            Task { @MainActor in
                guard let self, self.query === query, let run = self.run, let start = run.start else { return }
                if error != nil {
                    self.stopQuery()
                    self.anchor = nil
                    return
                }
                self.anchor = next
                let now = Date()
                if let newest = PulseReading.latest(in: added, since: start, now: now) {
                    self.monitor.received(newest.start)
                }
                if !added.isEmpty || !deleted.isEmpty {
                    self.pulse.update(added: added, deleted: deleted, run: run, now: now)
                }
            }
        }
        let live = HKAnchoredObjectQuery(type: heartRate, predicate: predicate, anchor: anchor,
                                         limit: HKObjectQueryNoLimit, resultsHandler: receive)
        live.updateHandler = receive
        query = live
        store.execute(live)
    }

    private func checkWorkout(at now: Date) {
        if let recoveryDeadline, now >= recoveryDeadline { self.recoveryDeadline = nil }
        guard recoveryDeadline == nil, !interrupted, now >= retryWorkoutAt,
              store.authorizationStatus(for: workoutType) == .sharingAuthorized else { return }
        switch session?.state {
        case .running: return
        case .paused:
            session?.resume()
            retryWorkoutAt = now.addingTimeInterval(2)
            return
        default:
            endWorkout()
            let config = HKWorkoutConfiguration()
            config.activityType = .other
            config.locationType = .indoor
            do {
                let active = try HKWorkoutSession(healthStore: store, configuration: config)
                attach(active, start: now)
            } catch {
                failed(error)
            }
        }
    }

    private func attach(_ active: HKWorkoutSession, start: Date?) {
        let live = active.associatedWorkoutBuilder()
        let source = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: active.workoutConfiguration)
        source.enableCollection(for: heartRate, predicate: nil)
        live.dataSource = source
        live.delegate = self
        active.delegate = self
        session = active
        builder = live
        guard let start else { return }
        retryWorkoutAt = start.addingTimeInterval(5) // allow the async transition to running
        active.startActivity(with: start)
        live.beginCollection(withStart: start) { [weak self] success, error in
            guard !success else { return }
            Task { @MainActor in
                guard let self, self.builder === live else { return }
                self.failed(error)
            }
        }
    }

    private func endWorkout() {
        session?.delegate = nil
        builder?.delegate = nil
        session?.end()
        // Workouts enable live sampling only. Never create an exercise entry
        // for passive heat exposure, even on Finish and save.
        builder?.discardWorkout()
        session = nil
        builder = nil
        lastBuilderTime = nil
    }

    private func failed(_ error: Error?) {
        interrupted = (error as? HKError)?.code == .errorAnotherWorkoutSessionStarted
        endWorkout()
        retryWorkoutAt = Date().addingTimeInterval(3)
    }

    private func readBuilder(_ live: HKLiveWorkoutBuilder, now: Date) {
        guard let run, let stats = live.statistics(for: heartRate),
              let interval = stats.mostRecentQuantityDateInterval(), interval.end <= now,
              interval.start != lastBuilderTime, let quantity = stats.mostRecentQuantity() else { return }
        lastBuilderTime = interval.start
        let bpm = quantity.doubleValue(for: .count().unitDivided(by: .minute()))
        pulse.collectWorkout(bpm, interval: interval, run: run, now: now)
    }

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        guard types.contains(HKQuantityType(.heartRate)) else { return }
        Task { @MainActor in
            guard workoutBuilder === self.builder else { return }
            self.readBuilder(workoutBuilder, now: Date())
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            if toState == .running, self.run?.start == nil { workoutSession.pause() }
            if toState == .ended || toState == .stopped { self.failed(nil) }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            self.failed(error)
        }
    }
}
#endif
