import SwiftUI
import WatchConnectivity
#if os(watchOS)
import Combine
import WatchKit
#endif
#if os(iOS)
import Charts
import PhotosUI
import UIKit
import UserNotifications

// MARK: - iPhone styling

extension Color {
    static let swHeat = DialInk.warm.stroke
    static let swSurface = Color(white: 20 / 255)
    static let swRaised = Color(white: 26 / 255)
}

extension View {
    func swCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.swSurface, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.09), lineWidth: 0.75).allowsHitTesting(false) }
    }

    func swCardRow() -> some View {
        listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }

    func swList() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden)
            .background(Color.black)
    }

    func swEyebrow() -> some View {
        font(.caption.bold()).tracking(0.85).textCase(.uppercase).foregroundStyle(Color(white: 0.68))
    }
}

struct SWPrimaryButtonStyle: ButtonStyle {
    var tint: Color = .swHeat
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        configuration.label
            .font(.headline).multilineTextAlignment(.center)
            .foregroundStyle(.black)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(tint, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

struct SWModeBadge: View {
    let mode: Mode

    var body: some View {
        Image(systemName: mode.icon)
            .font(.headline)
            .foregroundStyle(mode.color)
            .frame(width: 42, height: 42)
            .background(mode.color.opacity(0.13), in: Circle())
            .accessibilityHidden(true)
    }
}

struct SWStat: View {
    let name: String
    let value: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value, format: .number).font(.title2.bold().monospacedDigit())
            Text(name).swEyebrow()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
#endif

@main struct SaunaWise: App {
    #if os(iOS)
    @State private var callback = SignInCallback()
    #elseif !TIMER_ONLY
    @WKApplicationDelegateAdaptor(WatchWorkoutRecovery.self) private var recovery
    #endif

    init() {
        #if os(watchOS) && !TIMER_ONLY
        JournalStore.trackWorkout = { WatchWorkout.shared.track($0) }
        #endif
        #if os(iOS)
        UNUserNotificationCenter.current().delegate = ExposureCue.shared
        #endif
        // WatchConnectivity can wake either app before a dashboard exists.
        GuestTransfer.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            #if os(iOS)
            Welcome(callback: callback)
                .onOpenURL { callback.open($0) }
            #else
            Welcome()
            #endif
        }
        #if os(watchOS)
        .backgroundTask(.watchConnectivity) {
            await GuestTransfer.shared.drainBackgroundDelivery()
        }
        #endif
    }
}

extension Mode {
    var color: Color {
        switch self {
        case .sauna, .steam: DialInk.warm.stroke
        case .ice: DialInk.ice.stroke
        case .contrast: .mint
        }
    }
    var guidance: String {
        let saunaRule = "Leave SE and standard Apple Watches outside. Keep Ultra outside above 55°C (130°F) or if the temperature is unknown."
        let iceRule = "Check your model’s water temperature and immersion limits before an ice bath."
        switch self {
        case .sauna: return saunaRule
        case .steam: return "Leave every Apple Watch outside the steam room, including Ultra."
        case .ice: return iceRule
        case .contrast: return saunaRule + " " + iceRule
        }
    }
    var icon: String {
        switch self {
        case .sauna: "flame.fill"
        case .steam: "cloud.fog.fill"
        case .ice: "snowflake"
        case .contrast: "arrow.triangle.2.circlepath"
        }
    }
}

func clock(_ seconds: TimeInterval) -> String {
    let n = Int(max(0, seconds))
    return String(format: "%02d:%02d", n / 60, n % 60)
}

final class GuestTransfer: NSObject, WCSessionDelegate {
    static let shared = GuestTransfer()

    @MainActor static let timerHostID: UUID = {
        let key = "timer.host.v1"
        if let stored = UserDefaults.standard.string(forKey: key), let id = UUID(uuidString: stored) {
            return id
        }
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: key)
        return id
    }()

    @MainActor @Published private var activating = false

    @MainActor func start() {
        let session = WCSession.isSupported() ? WCSession.default : nil
        session?.delegate = self
        if let session, session.activationState == .notActivated, !activating {
            activating = true
            session.activate()
        }
        #if os(watchOS)
        JournalStore.guest.retryLoad()
        #else
        JournalStore.retryImports()
        #endif
        guard let session, session.activationState == .activated else { return }
        #if os(watchOS)
        flush(session)
        #else
        // A previous delivery may have arrived before the first device unlock.
        accept(session.receivedApplicationContext, from: session)
        WatchTimerLink.shared.refresh(session)
        #endif
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                 error: Error?) {
        DispatchQueue.main.async {
            self.activating = false
            #if os(watchOS)
            if state == .activated { self.flush(session) }
            #else
            if state == .activated { self.accept(session.receivedApplicationContext, from: session) }
            WatchTimerLink.shared.refresh(session)
            #endif
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            #if os(watchOS)
            self.timerHost.disconnect()
            if session.isReachable { self.flush(session) }
            #else
            WatchTimerLink.shared.refresh(session)
            #endif
        }
    }

    #if os(watchOS)
    // SwiftUI ends the background task when this returns. Let the delegate
    // consume queued receipts first, even on a cold Watch launch.
    @MainActor func drainBackgroundDelivery() async {
        guard WCSession.isSupported() else { return }
        start()
        let session = WCSession.default
        let drained = $activating.combineLatest(session.publisher(for: \.hasContentPending))
            .first { connecting, pending in
                !connecting && (!pending || session.activationState != .activated)
            }
        for await _ in drained.values { return }
    }

    @MainActor private var timerHost = WatchTimerHost(id: GuestTransfer.timerHostID)
    @MainActor var acceptsTimerStart = false {
        didSet {
            // A start offer cannot outlive the Watch's availability.
            if !acceptsTimerStart { timerHost.disconnect() }
        }
    }

    func session(_ session: WCSession, didReceiveMessageData data: Data,
                 replyHandler: @escaping (Data) -> Void) {
        DispatchQueue.main.async {
            guard session.activationState == .activated, session.isReachable,
                  let request = try? JSONDecoder().decode(TimerRequest.self, from: data)
            else { replyHandler(Data()); return }
            let store = JournalStore.guest
            var updated = store.journal
            let reply = self.timerHost.respond(to: request, journal: &updated,
                                               canStart: self.acceptsTimerStart, at: Date())
            guard updated == store.journal || store.save(updated) else { replyHandler(Data()); return }
            replyHandler((try? JSONEncoder().encode(reply)) ?? Data())
            if case .completed = reply.status { self.flush(session) }
        }
    }

    private static let outboxKey = "guest.outbox.v2"
    @MainActor private var outbox: GuestOutbox = {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: GuestTransfer.outboxKey),
           let restored = try? JSONDecoder().decode(GuestOutbox.self, from: data) { return restored }
        return GuestOutbox(delivered: defaults.stringArray(forKey: "guest.delivered.v1") ?? [])
    }()

    @MainActor private func persistOutbox() {
        if let data = try? JSONEncoder().encode(outbox) {
            UserDefaults.standard.set(data, forKey: Self.outboxKey)
        }
    }

    // A change of pairing alone must not replay acknowledged history.
    @MainActor func resendHistory() {
        outbox = GuestOutbox(delivered: [], replay: UUID())
        persistOutbox()
        start()
    }

    @MainActor private var sending = Set<GuestReceipt>()

    @MainActor private func flush(_ session: WCSession) {
        guard session.activationState == .activated, session.isCompanionAppInstalled else { return }
        let pending = outbox.unacknowledged(in: JournalStore.guest.journal)
        let outstanding = session.outstandingUserInfoTransfers.map(\.userInfo)
        for completion in outbox.pending(pending, outstanding: outstanding) {
            if let message = completion.userInfo { session.transferUserInfo(message) }
        }

        // Only the newest pending row belongs in replaceable context. Each
        // row also has its own durable background transfer above.
        if let newest = pending.first,
           GuestCompletion(userInfo: session.applicationContext)?.receipt != newest.receipt,
           let message = newest.userInfo {
            try? session.updateApplicationContext(message)
        }
        guard session.isReachable else { return }
        for completion in pending {
            let receipt = completion.receipt
            guard let message = completion.userInfo, sending.insert(receipt).inserted else { continue }
            session.sendMessage(message) { reply in
                DispatchQueue.main.async {
                    self.sending.remove(receipt)
                    if GuestReceipt(userInfo: reply) == receipt { self.acknowledge(receipt, on: session) }
                }
            } errorHandler: { _ in
                // The queued copy and its scheduled retries remain active.
                DispatchQueue.main.async { self.sending.remove(receipt) }
            }
        }
    }

    @MainActor private func acknowledge(_ receipt: GuestReceipt, on session: WCSession) {
        guard outbox.acknowledge(receipt, in: JournalStore.guest.journal) else { return }
        persistOutbox()
        if session.activationState == .activated,
           GuestCompletion(userInfo: session.applicationContext)?.receipt == receipt {
            try? session.updateApplicationContext([:])
        }
    }

    func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.flush(session) }
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer,
                 error: Error?) {
        guard let receipt = GuestCompletion(userInfo: userInfoTransfer.userInfo)?.receipt else { return }
        DispatchQueue.main.async {
            guard let delay = self.outbox.scheduleRetry(for: receipt, failed: error != nil) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if self.outbox.retryDue(for: receipt) { self.flush(session) }
            }
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let receipt = GuestReceipt(userInfo: userInfo) else { return }
        // WCSession calls its delegate on a serial, non-main queue. Complete
        // this update before watchOS marks the delivery as drained.
        DispatchQueue.main.sync { self.acknowledge(receipt, on: session) }
    }
    #else
    func sessionDidBecomeInactive(_ session: WCSession) {
        DispatchQueue.main.async { WatchTimerLink.shared.cancelRequest() }
    }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        receive(userInfo, from: session)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receive(applicationContext, from: session)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message, from: session)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        receive(message, from: session, reply: replyHandler)
    }

    private func receive(_ packet: [String: Any], from session: WCSession,
                         reply: (([String: Any]) -> Void)? = nil) {
        // Commit before this callback returns. The serial delegate queue
        // keeps reactivation for a replacement Watch behind this callback.
        DispatchQueue.main.sync { self.accept(packet, from: session, reply: reply) }
    }

    @MainActor private func accept(_ packet: [String: Any], from session: WCSession,
                                   reply: (([String: Any]) -> Void)? = nil) {
        guard let completion = GuestCompletion(userInfo: packet), JournalStore.receiveWatch(completion)
        else { reply?([:]); return }
        if let reply { reply(completion.receipt.userInfo); return }
        guard session.activationState == .activated,
              !session.outstandingUserInfoTransfers.contains(where: {
                  GuestReceipt(userInfo: $0.userInfo) == completion.receipt
              }) else { return }
        session.transferUserInfo(completion.receipt.userInfo)
    }
    #endif
}

struct Dashboard: View {
    let account: String
    let logout: () -> Void
    @AppStorage private var unit: String
    @AppStorage private var favorite: String
    @AppStorage private var goal: Int
    @AppStorage private var onboarded: Bool
    @StateObject private var store: JournalStore
    @StateObject private var pulse: PulseSettings
    @Environment(\.scenePhase) private var scenePhase
    private var journal: Journal { store.journal }
    @State private var recap: Session?
    #if os(watchOS)
    @State private var confirmingResend = false
    @State private var confirmingDiscard = false
    @State private var discardFailed = false
    @AppStorage("watch.localTimerID") private var localTimerID: String?
    #endif

    init(account: String, logout: @escaping () -> Void) {
        self.account = account
        self.logout = logout
        _rounds = AppStorage(wrappedValue: 2, "rounds" + account)
        #if os(iOS)
        _outside = AppStorage(wrappedValue: false, "outside." + account)
        _soundCue = AppStorage(wrappedValue: false, "soundCue." + account)
        #endif
        _store = StateObject(wrappedValue: JournalStore.store(for: account))
        _pulse = StateObject(wrappedValue: PulseSettings(account: account))
        _unit = AppStorage(wrappedValue: "", "unit" + account)
        _goal = AppStorage(wrappedValue: 3, "goal" + account)
        _favorite = AppStorage(wrappedValue: Mode.sauna.rawValue, "favorite" + account)
        _onboarded = AppStorage(wrappedValue: false, "onboarded" + account)
    }

    var orderedModes: [Mode] {
        Mode.allCases.filter { $0.rawValue == favorite } + Mode.allCases.filter { $0.rawValue != favorite }
    }
    @State private var mode = Mode.sauna
    @State private var setup = false
    @State private var warning = false
    @State private var startOnWatch = false
    @State private var manual = false
    @State private var minutes = 10
    @State private var temperature = ""
    @AppStorage private var rounds: Int

    private var temperatureLabel: String {
        temperature.isEmpty ? "" : temperature + "°" + unit
    }

    private func local(_ action: TimerCommand.Action, run: Session? = nil) {
        let now = Date()
        let command = run?.command(action, at: now)
            ?? TimerCommand(sequence: 1, issuedAt: now, action: action, venue: startVenue)
        var updated = journal
        guard updated.apply(command, to: run?.id ?? UUID(), host: GuestTransfer.timerHostID, at: now,
                            defaultRounds: rounds) else { return }
        #if os(iOS)
        if case .start = action, timeCap > 0 { updated.current?.timeCapMinutes = timeCap }
        #endif
        guard store.save(updated) else {
            #if os(iOS)
            saveFailed = true
            #endif
            return
        }
        #if os(watchOS)
        if case .start = action { localTimerID = updated.current?.id.uuidString }
        #endif
        setup = false
        if action.finishesSession, let record = updated.history.first { showRecap(record) }
    }

    private var startVenue: VenuePreset? {
        #if os(iOS)
        venue.preset(mode: mode, temperature: temperatureLabel)
        #else
        nil
        #endif
    }

    private func saveManual() {
        guard manual, journal.handoff == nil, journal.current == nil else { return }
        var record = Session(mode: mode, saved: Double(minutes * 60))
        if mode != .contrast { record.setTemperature(temperature, unit: unit) }
        #if os(iOS)
        guard validManualHR else { return }
        record.manualAverageBPM = Int(manualHR)
        record.venueName = venue.name
        record.humidityPct = venue.humidity
        if mode == .contrast {
            record.setTemperature(temperature, unit: unit)
            guard contrastDraft.apply(to: &record) else { saveFailed = true; return }
        }
        // A manual entry is anchored to the end time shown in the form.
        record.date = manualEnd.addingTimeInterval(-record.saved - Double(record.totalTransitionSeconds))
        record.intervals = record.manualIntervals
        #endif
        var updated = journal
        updated.history.append(record)
        updated.history.sort { $0.date > $1.date }
        if store.save(updated) { showRecap(record); return }
        #if os(iOS)
        saveFailed = true
        #endif
    }

    private func showRecap(_ record: Session) {
        recap = record
        temperature = ""
        manual = false
        setup = false
        #if os(watchOS)
        if account.isEmpty { GuestTransfer.shared.start() }
        #endif
    }

    #if os(iOS)
    @State private var venue = VenueSelection()
    @State private var manualEnd = Date()
    @State private var manualHR = ""
    @State private var contrastDraft = ContrastDraft()
    @State private var saveFailed = false
    @AppStorage private var outside: Bool
    @AppStorage private var soundCue: Bool
    @State private var timeCap = 0
    @State private var cueFailed = false
    private var validManualHR: Bool { manualHR.isEmpty || (30...240).contains(Int(manualHR) ?? 0) }
    @ObservedObject private var watch = WatchTimerLink.shared
    @State private var timerToDisconnect: WatchHandoff?
    @State private var tab = DashboardTab.home
    @State private var activityFilter = ActivityFilter.all
    @State private var detail: Session?
    @State private var composePost: Session?
    @State private var deletingSession: Session?
    private var needsOnboarding: Bool {
        !onboarded && journal.current == nil && recap == nil
    }

    @State private var profileOpen = false
    @State private var notificationsOpen = false
    @State private var editing = false
    @State private var configuring = false
    #endif

    var body: some View {
        dashboard
            #if os(iOS)
            .environmentObject(store)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let message = store.syncMessage {
                    HStack {
                        Text(message).font(.footnote)
                        Spacer()
                        Button("Retry") { store.requestRefresh() }.disabled(store.syncing)
                    }
                    .padding(10)
                    .background(Color.swSurface)
                }
            }
            .task(id: journal.current?.start) {
                let scheduled = await ExposureCue.shared.schedule(for: journal.current,
                                                                  enabled: outside && soundCue, account: account)
                if !Task.isCancelled { cueFailed = !scheduled }
            }
            .alert("Couldn’t save changes. Try again.", isPresented: $saveFailed) { Button("OK") {} }
            .modifier(RecapPreloader(store: store, account: account,
                                     visible: detail ?? (tab == .start ? recap : nil),
                                     enabled: onboarded || recap != nil || detail != nil))
            #endif
            .environmentObject(pulse)
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    store.retryLoad()
                    pulse.reload()
                }
                #if os(iOS)
                if phase == .active {
                    JournalStore.retryImports()
                    store.requestRefresh()
                }
                if account.isEmpty {
                    // The connection may have stayed reachable while the app
                    // was away. Ask for status without replaying the command.
                    if phase == .active { watch.check() }
                    else { watch.cancelRequest() }
                }
                #endif
            }
            #if os(watchOS)
            .onChange(of: scenePhase == .active && onboarded && !setup && !warning && recap == nil && journal.current == nil,
                      initial: true) { _, ready in GuestTransfer.shared.acceptsTimerStart = ready }
            .onChange(of: journal.current?.id) { previous, current in
                if current == nil { localTimerID = nil }
                // The phone can finish the Watch timer while this view is open.
                if current == nil, let previous, let record = journal.history.first, record.id == previous {
                    temperature = ""
                    recap = record
                }
            }
            #else
            .onDisappear { if account.isEmpty { watch.cancelRequest() } }
            .onChange(of: journal.handoff) { _, link in
                timerToDisconnect = nil
                if link != nil { setup = false }
            }
            #endif
    }

    @ViewBuilder private var dashboard: some View {
        if store.loadFailed {
            Text("Couldn’t open your journal. Unlock this device and try again.")
            Button("Try again") {
                store.retryLoad()
                #if os(iOS)
                JournalStore.retryImports()
                store.requestRefresh()
                #endif
            }
        } else {
            loadedDashboard
        }
    }

    @ViewBuilder private var loadedDashboard: some View {
        #if os(iOS)
        if needsOnboarding {
            NavigationStack {
                AgeWeightForm(account: account, onboarding: true)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Sign out", role: .destructive, action: logout)
                        }
                    }
            }
            .tint(.swHeat)
        } else {
            mainTabs
        }
        #else
        if let run = journal.current {
            NavigationStack {
                WatchPulseReader(run: run) { pulse in
                    WatchTracking(run: run, rounds: rounds, pulse: pulse) {
                        controls(run, reading: pulse.latest)
                        Section { ZoneSettingsLink() }
                    }
                }
            }
            .id(run.id)
            .tint(run.stage.watchAccent)
        } else {
            // Reset the scroll position after saving preferences so the favorite is visible.
            tracker.id(onboarded).tint(setup ? mode.watchAccent : .watchHeat)
        }
        #endif
    }

    #if os(iOS)
    private var dashboardToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Notifications", systemImage: "bell") { notificationsOpen = true }
            Button("Profile", systemImage: "person.crop.circle") { profileOpen = true }
        }
    }

    var mainTabs: some View {
        TabView(selection: $tab) {
            ForEach(DashboardTab.allCases, id: \.self) { item in
                Group {
                    switch item {
                    case .home: home
                    case .feed: feed
                    case .start: tracker
                    case .activities: activities
                    case .insights: insights
                    }
                }
                .tabItem { Label(item.rawValue, systemImage: item.symbol) }
                .tag(item)
            }
        }
        .tint(.swHeat)
        .toolbarColorScheme(.dark, for: .tabBar)
        .onAppear { if journal.current != nil || journal.handoff != nil { tab = .start } }
        .onChange(of: tab) { _, tab in
            if tab == .feed || tab == .activities { store.requestRefresh() }
        }
        .onChange(of: journal.history.map(\.id)) { _, ids in
            if let detail, !ids.contains(detail.id) { self.detail = nil }
            if let recap, !ids.contains(recap.id) { self.recap = nil }
            if let composePost, !ids.contains(composePost.id) { self.composePost = nil }
        }
        .alert("Delete session?", isPresented: Binding(get: { deletingSession != nil },
                                                      set: { if !$0 { deletingSession = nil } }),
               presenting: deletingSession) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete session", role: .destructive) {
                var updated = journal
                updated.history.removeAll { $0.id == item.id }
                if !store.save(updated) { saveFailed = true }
            }
        } message: { _ in
            Text("This removes the session from your journal on all devices. Its Feed post can be deleted separately.")
        }
        .sheet(isPresented: $profileOpen) { profile }
        .sheet(isPresented: $notificationsOpen) { notifications }
        .sheet(item: $detail) { item in
            NavigationStack {
                List {
                    Recap(record: journal.history.first { $0.id == item.id } ?? item, history: journal.history) { detail = nil }
                    sharing(item)
                }
                .swList()
                .navigationTitle("Recap")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { detail = nil } }
            }
        }
    }
    #endif

    var tracker: some View {
        NavigationStack {
            List {
                if let recap {
                    Recap(record: journal.history.first { $0.id == recap.id } ?? recap, history: journal.history) { self.recap = nil }
                    #if os(iOS)
                    sharing(recap)
                    #endif
                } else if !onboarded && journal.current == nil {
                    #if os(watchOS)
                    Section("Make SaunaWise yours") {
                        Picker("Temperature", selection: $unit) {
                            Text("Choose").tag("")
                            Text("°F").tag("F")
                            Text("°C").tag("C")
                        }
                        Picker("First session on menu", selection: $favorite) {
                            ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                        }
                    }
                    .listRowBackground(RoundedRectangle(cornerRadius: 16).fill(Color.watchSurface))
                    watchStepper("Weekly goal (sessions)", value: $goal, in: 1...30)
                    Button("Save preferences") { onboarded = true }
                        .buttonStyle(WatchPillStyle(fill: .watchHeat))
                        .watchRow()
                        .disabled(unit.isEmpty)
                    #endif
                } else {
                    #if os(iOS)
                    if account.isEmpty && journal.current == nil {
                        if watch.busy { ProgressView("Checking Apple Watch…").listRowBackground(Color.swSurface) }
                        if !watch.message.isEmpty {
                            Text(watch.message).font(.footnote).foregroundStyle(.secondary)
                                .listRowBackground(Color.swSurface)
                        }
                    }
                    #endif
                    if let run = journal.current {
                        #if os(iOS)
                        if outside {
                            controls(run, reading: nil)
                        } else {
                            SessionPulseReader(run: run) { reading in controls(run, reading: reading) }
                        }
                        #endif
                    } else if account.isEmpty, let handoff = journal.handoff {
                        #if os(iOS)
                        watchControls(handoff)
                        #endif
                    } else if setup {
                        #if os(iOS)
                        phoneSetup.disabled(account.isEmpty && watch.busy)
                        #else
                        watchSetup
                        #endif
                    } else {
                        #if os(iOS)
                        Section("Choose a session") {
                            ForEach(orderedModes, id: \.self) { option in
                                Button {
                                    mode = option
                                    venue = VenueSelection()
                                    timeCap = 0
                                    contrastDraft = ContrastDraft()
                                    manualHR = ""
                                    temperature = ""
                                    manual = false
                                    setup = true
                                } label: {
                                    HStack(spacing: 14) {
                                        SWModeBadge(mode: option)
                                        Text(option.rawValue).font(.headline)
                                        if option.rawValue == favorite {
                                            Image(systemName: "star.fill").font(.caption).foregroundStyle(Color.swHeat)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(option.rawValue)
                                .listRowBackground(Color.swSurface)
                            }
                        }
                        #else
                        watchPicker
                        #endif
                    }
                    if !(setup && manual) {
                        Section { ZoneSettingsLink() }
                        #if os(iOS)
                        .listRowBackground(Color.swSurface)
                        #endif
                    }
                    #if os(watchOS)
                    if !setup && journal.current == nil {
                        if account.isEmpty && !journal.history.isEmpty {
                            Button("Resend to iPhone") { confirmingResend = true }
                                .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: .white))
                                .watchRow()
                                .alert("Resend history?", isPresented: $confirmingResend) {
                                    Button("Cancel", role: .cancel) {}
                                    Button("Resend") { GuestTransfer.shared.resendHistory() }
                                } message: {
                                    Text("Send saved sessions and temperatures to the account signed in on the paired iPhone, or the next account to sign in. Existing entries stay unchanged.")
                                }
                        }
                        Section("History") {
                            if journal.history.isEmpty {
                                Text("No saved sessions yet").font(.footnote).foregroundStyle(.secondary)
                                    .watchCard().watchRow()
                            }
                            ForEach(journal.history) { item in
                                Button { recap = item } label: {
                                    WatchSessionSummary(record: item)
                                }
                                .buttonStyle(.plain)
                                .watchRow()
                                .accessibilityHint("Open session recap")
                            }
                        }
                        HealthPanel(unit: unit).id(unit)
                        Button("Edit preferences") { onboarded = false }
                            .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: .white))
                            .watchRow()
                        Picker("Temperature", selection: $unit) {
                            Text("°F").tag("F")
                            Text("°C").tag("C")
                        }
                        .listRowBackground(Color.watchSurface)
                        .disabled(!temperature.isEmpty)
                    }
                    #endif
                }
            }
            #if os(iOS)
            .swList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(trackerTitle)
            .toolbar { dashboardToolbar }
            #else
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .id(recap?.id)
            .id(setup)
            .navigationTitle(journal.current?.mode.rawValue ?? (setup ? mode.rawValue : "SaunaWise"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if setup {
                        Button {
                            manual = false
                            temperature = ""
                            setup = false
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.headline.bold())
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(Color.watchRaised, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("All sessions")
                    } else {
                        SteamMark().fill(Color.watchHeat)
                            .frame(width: 19, height: 19)
                            .accessibilityHidden(true)
                    }
                }
            }
            #endif
            .alert("Leave your phone outside", isPresented: $warning) {
                Button("Cancel", role: .cancel) {}
                Button("I understand, start timer") {
                    // On Watch the dial replaces the presenting view before the alert dismisses.
                    warning = false
                    let action = TimerCommand.Action.start(mode, rounds: mode == .contrast ? rounds : nil)
                    #if os(iOS)
                    if startOnWatch && account.isEmpty { watch.submit(action, venue: startVenue); return }
                    #endif
                    local(action)
                }
            } message: {
                Text("Only bring a wearable if its manufacturer permits these conditions. " + mode.guidance +
                     (startOnWatch ? " The Watch runs this timer. Leave SaunaWise open on its session menu." :
                                    " The timer runs here.") +
                     " Set a time cap and respect your heart rate limits. Stop for dizziness, nausea or extreme shivering.")
            }
        }
    }

    #if os(watchOS)
    @ViewBuilder private var watchPicker: some View {
        let options = orderedModes
        if let preferred = options.first {
            watchModeButton(preferred, featured: true)
            watchStart(preferred)
            weeklyGoal
        }
        Section("Choose a session") {
            ForEach(options.dropFirst(), id: \.self) { option in
                watchModeButton(option, featured: false)
            }
        }
    }

    private func watchModeButton(_ option: Mode, featured: Bool) -> some View {
        let roundCount = rounds == 1 ? "1 round" : "\(rounds) rounds"
        return Button {
            mode = option
            temperature = ""
            manual = false
            setup = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: option.icon)
                    .foregroundStyle(LinearGradient(stops: [
                        .init(color: option.watchAccent, location: 0.5),
                        .init(color: option == .contrast ? .watchIce : option.watchAccent, location: 0.5)
                    ], startPoint: .top, endPoint: .bottom))
                    .font(.title3.bold())
                    .frame(width: 30, height: 30)
                    .background(option.watchAccent.opacity(0.13), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.rawValue)
                        .font(featured ? .title3.weight(.heavy) : .headline)
                        .lineLimit(1).minimumScaleFactor(0.65)
                    if option == .contrast {
                        Text(roundCount)
                            .font(.caption2.bold().monospacedDigit()).foregroundStyle(Color.watchIce)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .frame(minHeight: 30)
            .watchCard(padding: 7)
        }
        .buttonStyle(.plain)
        .watchRow()
        .accessibilityLabel(option.rawValue)
        .accessibilityValue(option == .contrast ? roundCount : "")
        .accessibilityHint("Session options")
    }

    private func watchStart(_ option: Mode) -> some View {
        Button {
            mode = option
            temperature = ""
            startOnWatch = false
            warning = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "play.fill").font(.headline)
                Text("Start").font(.title3.weight(.heavy))
            }
        }
        .buttonStyle(WatchPillStyle(fill: option.watchAccent))
        .watchRow()
        .accessibilityLabel("Start timer")
        .accessibilityHint(option.rawValue)
    }

    private var weeklyGoal: some View {
        let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date())
        let recent = journal.history.filter { week?.contains($0.date) == true }
        let minutes = Int(recent.reduce(0) { $0 + $1.saved } / 60)
        let progress = min(1, CGFloat(recent.count) / CGFloat(max(1, goal)))
        return HStack(spacing: 7) {
            ZStack {
                Circle().stroke(Color.watchLine, lineWidth: 3)
                Circle().trim(from: 0, to: progress)
                    .stroke(Color.watchHeat, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: progress == 1 ? "checkmark" : "flag.fill")
                    .font(.caption2.bold()).foregroundStyle(Color.watchHeat)
            }
            .frame(width: 25, height: 25)
            VStack(alignment: .leading, spacing: 1) {
                Text("This week").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text("\(recent.count)/\(goal) · \(minutes) min").font(.footnote.bold().monospacedDigit())
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 5)
        .watchCard(padding: 4)
        .watchRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week")
        .accessibilityValue("Weekly goal · \(recent.count) / \(goal) sessions, \(minutes) min")
    }

    @ViewBuilder private var watchSetup: some View {
        if manual {
            watchStepper("Minutes", value: $minutes, in: 1...240)
            temperatureField(mode)
            Button("Save session") { saveManual() }
                .buttonStyle(WatchPillStyle(fill: mode.watchAccent))
                .watchRow()
            Button("Back to timer") { manual = false; temperature = "" }
                .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: .white))
                .watchRow()
        } else {
            if mode == .contrast {
                watchStepper("Rounds", value: $rounds, in: 1...5)
            }
            watchStart(mode)
            if mode == .contrast {
                Text("Switch immediately with Next stage or time a walk or shower with Start transition.")
                    .font(.caption).foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
            Button("Log manually") { manual = true }
                .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: .white))
                .watchRow()
        }
    }

    // On a 40 mm Watch the space between the stepper buttons fits only the number.
    private func watchStepper(_ title: LocalizedStringKey, value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
            Stepper(value: value, in: range) {
                Text(value.wrappedValue, format: .number)
                    .font(.title3.bold().monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .accessibilityLabel(Text(title))
        }
        .watchCard(padding: 6)
        .watchRow()
    }
    #endif

    #if os(iOS)
    private var trackerTitle: String {
        if recap != nil { return "Recap" }
        return journal.current?.mode.rawValue ?? "Start"
    }

    private var phoneSetup: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button("All sessions", systemImage: "chevron.left") { setup = false }
                .buttonStyle(.borderless)
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    SWModeBadge(mode: mode)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(manual ? "Manual entry" : "Session timer").swEyebrow()
                        Text(mode.rawValue).font(.title2.bold())
                    }
                    Spacer()
                }
                Divider()
                VenuePicker(account: account, mode: mode, temperature: temperatureLabel, selection: $venue) { preset in
                    if mode != preset.mode { timeCap = 0 }
                    mode = preset.mode
                    temperature = venue.select(preset, unit: unit)
                }
                if mode == .contrast {
                    Text("Temperature and humidity apply to the heat stages.").font(.caption).foregroundStyle(.secondary)
                }
                temperatureField(mode)
                Text(store.community.sharingNotice)
                    .font(.footnote).foregroundStyle(.secondary)
                if manual {
                    DatePicker("Ended", selection: $manualEnd, in: ...Date())
                    if mode == .contrast {
                        ContrastEditor(draft: $contrastDraft)
                    } else {
                        Stepper("\(minutes) min", value: $minutes, in: 1...240)
                            .font(.title2.bold().monospacedDigit())
                    }
                    TextField("Average heart rate (optional)", text: $manualHR)
                        .textFieldStyle(.roundedBorder).keyboardType(.numberPad)
                    if !validManualHR { Text("Enter 30–240 bpm.").foregroundStyle(.orange) }
                    Text("Available Apple Health readings for this time take priority over manual heart rate.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Save session", systemImage: "checkmark") { saveManual() }
                        .buttonStyle(SWPrimaryButtonStyle(tint: mode.color))
                        .disabled(!validManualHR || (mode == .contrast && !contrastDraft.valid))
                    Button("Back to timer") { manual = false }
                        .buttonStyle(.borderless).controlSize(.large)
                } else {
                    if mode == .contrast {
                        Stepper("\(rounds) rounds", value: $rounds, in: 1...5)
                            .font(.title3.bold().monospacedDigit())
                        Text("Switch immediately with Next stage or time a walk or shower with Start transition.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Toggle("Phone outside · No Watch", isOn: $outside)
                    if outside {
                        Text("Leave both devices outside. The phone keeps time while locked. You can add heart rate later in Recap.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Stepper(timeCap > 0 ? "iPhone cap · \(timeCap) min" : "iPhone time cap · Off",
                            value: $timeCap, in: 0...180)
                    if outside && timeCap > 0 {
                        Toggle("Sound at time cap", isOn: $soundCue)
                        Text("Uses iPhone notifications. Silent mode or Focus can mute the alert.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Start timer", systemImage: "play.fill") { startOnWatch = false; warning = true }
                        .buttonStyle(SWPrimaryButtonStyle(tint: mode.color))
                    if !outside && account.isEmpty && watch.reachable {
                        Button("Start on Apple Watch", systemImage: "applewatch") { startOnWatch = true; warning = true }
                            .buttonStyle(.bordered)
                    }
                    Button("Log manually", systemImage: "pencil") { manualEnd = Date(); manual = true }
                        .buttonStyle(.borderless).controlSize(.large)
                }
                Text(SummaryPanel.disclosure)
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .swCard()
        }
        .swCardRow()
    }

    private func elapsedDial(_ run: Session) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let total = run.elapsed(context.date)
            let tint = run.stage.color
            VStack(spacing: 6) {
                Text(run.transitionStartedAt != nil ? "Transition" : run.start == nil ? "Paused" : "Running").swEyebrow()
                Text(clock(total))
                    .font(.system(size: 56, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.4)
                if let transition = run.transitionStartedAt {
                    Text("Break " + clock(context.date.timeIntervalSince(transition)))
                        .font(.subheadline.bold().monospacedDigit()).foregroundStyle(tint)
                } else if run.mode == .contrast {
                    Text("Stage " + clock(total - (run.splits.last ?? 0)))
                        .font(.subheadline.bold().monospacedDigit()).foregroundStyle(tint)
                }
            }
            .frame(maxWidth: 190, minHeight: 232)
            .padding(.horizontal, 21)
            .background {
                Circle().fill(tint.opacity(0.05))
                Circle().stroke(tint.opacity(0.16), lineWidth: 7)
                Circle().trim(from: 0, to: total.truncatingRemainder(dividingBy: 60) / 60)
                    .stroke(tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
    }

    private func entryGuidance(_ run: Session, reading: PulseReading? = nil) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            VStack(spacing: 6) {
                if run.coldEntry(at: tick.date) {
                    Label("Breathe steadily. Avoid holding your breath.", systemImage: "wind")
                        .foregroundStyle(Mode.ice.color).fontWeight(.semibold)
                }
                if let timeCap = run.timeCapMinutes {
                    let reached = run.elapsed(tick.date) >= Double(timeCap * 60)
                    Text(reached ? "Time cap reached. End exposure." : "Time cap · \(timeCap) min")
                        .foregroundStyle(reached ? Color.orange : Color.secondary).fontWeight(.bold)
                }
                if let reading, reading.isFresh(since: run.start, now: tick.date),
                   let high = pulse.cutoffs?.zones.boundaries.last, reading.bpm >= high {
                    Label("Highest heart rate zone. Take a break.", systemImage: "heart.fill")
                        .foregroundStyle(Color.orange).fontWeight(.bold)
                }
                Text("Respect your heart rate limits. Stop for dizziness, nausea or extreme shivering.")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote).multilineTextAlignment(.center)
        }
    }

    private func timerActions(_ run: Session, submit: @escaping (TimerCommand.Action) -> Void) -> some View {
        VStack(spacing: 10) {
            let label = run.transitionStartedAt != nil ? "Start " + run.stage.rawValue : run.start == nil ? "Resume" : "Pause"
            Button(label, systemImage: run.start == nil ? "play.fill" : "pause.fill") {
                submit(run.start == nil ? .resume : .pause)
            }
            .buttonStyle(SWPrimaryButtonStyle(tint: run.stage.color))
            if run.splits.count + 1 < run.stageCount(defaultRounds: rounds), run.transitionStartedAt == nil {
                HStack {
                    Button("Start transition") { submit(.beginTransition) }
                    Button("Next stage") { submit(.nextStage) }
                }
                .buttonStyle(.bordered).controlSize(.large)
                .disabled(run.start == nil)
            }
            if run.mode == .contrast {
                Button("Finish with warm rest") { submit(.finishWarmRest) }.buttonStyle(.borderless)
            }
            Button("Finish and save", systemImage: "checkmark.circle.fill") { submit(.finish) }
                .buttonStyle(.borderless)
                .tint(.primary)
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder private func watchControls(_ link: WatchHandoff) -> some View {
        Section("Timer on Apple Watch") {
            VStack(spacing: 16) {
                if link.pending != nil {
                    Text("Waiting for confirmation. Check status before starting another timer.")
                } else if let run = link.snapshot {
                    let stages = run.stageCount(defaultRounds: rounds)
                    Label(run.stage.rawValue + (run.start == nil ? " · Paused" : " · Running"),
                          systemImage: run.stage.icon)
                        .font(.title2.bold()).foregroundStyle(run.stage.color)
                    Text("Last confirmed stage \(run.splits.count + 1) of \(stages)")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    entryGuidance(run)
                    timerActions(run) { watch.submit($0) }
                }
                Button("Check Watch status", systemImage: "arrow.clockwise") { watch.check() }
                    .buttonStyle(.bordered)
                if !watch.reachable {
                    Text("Watch offline. Check or finish on your Watch. Reopen both apps to sync.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .swCard()
            .swCardRow()
        }.disabled(!watch.reachable || watch.busy)
        Section {
            Button("Disconnect Watch timer", role: .destructive) { timerToDisconnect = link }
                .alert("Disconnect Watch timer?", isPresented: Binding(
                    get: { timerToDisconnect != nil },
                    set: { if !$0 { timerToDisconnect = nil } }
                ), presenting: timerToDisconnect) { timer in
                    Button("Cancel", role: .cancel) {}
                    Button("Disconnect", role: .destructive) { watch.disconnect(timer) }
                } message: { _ in
                    Text("You can start a new timer on this iPhone. The Watch timer may keep running. A finished session can still sync later.")
                }
        } footer: {
            Text("Use this if the original Watch is lost or unavailable.")
        }.listRowBackground(Color.swSurface)
    }
    #endif

    private var temperatureInput: (unit: String, text: Binding<String>) {
        // The dial and controls share the active record, including after relaunch.
        if let run = journal.current {
            let inputUnit = run.temperatureEntry.unit ?? unit
            let text = Binding(
                get: { journal.current?.temperatureEntry.value ?? "" },
                set: { entry in
                    guard journal.current?.id == run.id else { return }
                    var updated = journal
                    updated.current?.setTemperature(entry, unit: inputUnit)
                    _ = store.save(updated)
                }
            )
            return (inputUnit, text)
        }
        return (unit, $temperature)
    }

    @ViewBuilder func temperatureField(_ selected: Mode) -> some View {
        #if os(iOS)
        let showTemperature = true
        #else
        let showTemperature = selected != .contrast
        #endif
        if showTemperature {
            let input = temperatureInput
            #if os(iOS)
            TextField("Temperature °" + input.unit + " (optional)", text: input.text)
                .monospacedDigit()
                .keyboardType(.decimalPad)
                .padding(12)
                .background(Color.swRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            #else
            TextField("Temp °" + input.unit + " (optional)", text: input.text)
                .font(.footnote.monospacedDigit())
                .watchRow()
                .accessibilityLabel("Temperature °" + input.unit + " (optional)")
            #endif
        }
    }

    #if os(watchOS)
    private func sessionAction(_ title: String, symbol: String, fill: Color, ink: Color = .black,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title).lineLimit(1)
            }
        }
        .buttonStyle(WatchPillStyle(fill: fill, ink: ink))
        .watchRow()
        .accessibilityLabel(title)
    }

    // Only a local start can be abandoned. A linked iPhone needs a completed
    // session to resolve its pending handoff, even if the Watch is offline.
    private func discard(_ run: Session) {
        var updated = journal
        guard updated.current == run, run.id.uuidString == localTimerID else { return }
        updated.current = nil
        guard store.save(updated) else { discardFailed = true; return }
        temperature = ""
        setup = false
    }
    #endif

    @ViewBuilder func controls(_ run: Session, reading: PulseReading?) -> some View {
        #if os(iOS)
        Section {
            VStack(spacing: 20) {
                if run.mode == .contrast {
                    HStack {
                        Label(run.stage.rawValue, systemImage: run.stage.icon)
                            .font(.headline).foregroundStyle(run.stage.color)
                        Spacer()
                        Text("Stage \(run.splits.count + 1) of \(run.stageCount(defaultRounds: rounds))")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                elapsedDial(run)
                entryGuidance(run, reading: reading)
                timerActions(run) { local($0, run: run) }
            }
            .swCard()
            .swCardRow()
        }
        Section {
            if outside {
                Label("Phone outside · Timer only", systemImage: "iphone")
                if cueFailed { Text("Timer sound unavailable. Check notification permissions.").foregroundStyle(.orange) }
            } else {
                HeartReading(run: run, reading: reading).monospacedDigit()
            }
            if let name = run.venueName, !name.isEmpty { Label(name, systemImage: "mappin.and.ellipse") }
            if run.mode != .ice {
                let humidity = Binding(get: { journal.current?.effectiveHumidityPct ?? run.effectiveHumidityPct },
                                       set: { value in
                    guard journal.current?.id == run.id else { return }
                    var updated = journal
                    updated.current?.humidityPct = value
                    if !store.save(updated) { saveFailed = true }
                })
                Stepper("Humidity · \(humidity.wrappedValue)%", value: humidity, in: 0...100)
            }
            if run.mode == .contrast { Text("Conditions apply to heat stages.").font(.caption) }
            temperatureField(run.mode)
        }
        .listRowBackground(Color.swSurface)
        #else
        let paused = run.start == nil
        let stages = run.stageCount(defaultRounds: rounds)
        let title = run.transitionStartedAt != nil ? "Start " + run.stage.rawValue : paused ? "Resume" : "Pause"
        sessionAction(title, symbol: paused ? "play.fill" : "pause.fill",
                      fill: paused ? .green : run.stage.watchAccent) {
            local(paused ? .resume : .pause, run: run)
        }
        if run.splits.count + 1 < stages, run.transitionStartedAt == nil {
            sessionAction("Next stage", symbol: "forward.end.fill", fill: .watchRaised,
                          ink: run.stage == .ice ? .watchHeat : .watchIce) {
                local(.nextStage, run: run)
            }.disabled(paused)
            sessionAction("Start transition", symbol: "figure.walk", fill: .watchRaised, ink: .white) {
                local(.beginTransition, run: run)
            }.disabled(paused)
        }
        VStack(alignment: .leading, spacing: 6) {
            Label("Stage \(run.splits.count + 1) of \(stages)", systemImage: "chart.bar.fill")
                .font(.footnote.bold().monospacedDigit()).foregroundStyle(run.dialInk.glow)
            #if !TIMER_ONLY
            Divider()
            HeartReading(run: run, reading: reading)
                .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: .white))
            #endif
        }
        .watchCard()
        .watchRow()
        temperatureField(run.mode)
        sessionAction("Finish and save", symbol: "checkmark", fill: .watchRaised, ink: .green) {
            local(.finish, run: run)
        }
        if run.mode == .contrast {
            sessionAction("Finish with warm rest", symbol: "sun.haze", fill: .watchRaised, ink: .watchHeat) {
                local(.finishWarmRest, run: run)
            }
        }
        if run.id.uuidString == localTimerID {
            sessionAction("Discard", symbol: "trash", fill: .watchRaised, ink: .red) { confirmingDiscard = true }
                .alert("Discard session?", isPresented: $confirmingDiscard) {
                    Button("Cancel", role: .cancel) {}
                    Button("Discard", role: .destructive) { discard(run) }
                } message: {
                    Text("This ends your timer without saving the session.")
                }
                .alert("Couldn’t discard session", isPresented: $discardFailed) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Your timer is still available. Try again.")
                }
        }
        #endif
    }
}

#if os(iOS)
// MARK: - First sign-in and profile measurements

private struct SurveyHeading: View {
    let step: Int
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Text("Step \(step) of 2").font(.caption.bold()).tracking(1)
                    .textCase(.uppercase).foregroundStyle(Color.swHeat)
                ProgressView(value: Double(step), total: 2).tint(Color.swHeat)
                    .accessibilityHidden(true)
            }
            .padding(.bottom, 12)
            Text(title).font(.title.weight(.heavy)).tracking(-0.8)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).foregroundStyle(.secondary).lineSpacing(3)
        }
    }
}

private struct AgeWeightForm: View {
    let account: String
    let onboarding: Bool
    @EnvironmentObject private var pulse: PulseSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var age: String
    @State private var weight: String
    @State private var unit: WeightUnit
    @State private var originalKg: Double?
    @State private var attemptedSave = false
    @State private var showRoutine = false
    @State private var routine = RoutineForm.Draft()
    @FocusState private var focus: Field?
    private enum Field { case age, weight }

    init(account: String, onboarding: Bool) {
        self.account = account
        self.onboarding = onboarding
        let saved = AgeWeightZones.load(account: account)
        let displayUnit = AgeWeightZones.displayUnit(account: account)
        _age = State(initialValue: saved.map { String($0.age) } ?? "")
        _unit = State(initialValue: displayUnit)
        _originalKg = State(initialValue: saved?.weightKg)
        _weight = State(initialValue: saved.map { Self.formatted($0.weightKg, in: displayUnit) } ?? "")
    }

    private static func formatted(_ kg: Double, in unit: WeightUnit) -> String {
        unit.displayValue(kg).formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    private var years: Int? { AgeWeightZones.parseAge(age) }
    private var kilograms: Double? {
        originalKg ?? AgeWeightZones.parseWeight(weight, unit: unit, decimalSeparator: locale.decimalSeparator ?? ".")
    }
    private var estimate: AgeWeightZones? {
        guard let years, let kilograms else { return nil }
        return AgeWeightZones(age: years, weightKg: kilograms)
    }

    // Keep the exact kg value until the user edits the rounded display text.
    private func changeUnit(_ newUnit: WeightUnit) {
        if let kg = kilograms {
            originalKg = kg
            weight = Self.formatted(kg, in: newUnit)
        }
        unit = newUnit
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if onboarding {
                    SurveyHeading(step: 1, title: "Make SaunaWise yours",
                                  subtitle: "We use your age and weight to estimate your five heart rate zones.")
                }
                measurements
                zonePreview
                Text(SummaryPanel.disclosure)
                    .font(.footnote).foregroundStyle(.secondary)
                Button(action: submit) {
                    if onboarding {
                        HStack {
                            Text("Continue")
                            Image(systemName: "arrow.right").accessibilityHidden(true)
                        }
                    } else {
                        Text("Save changes")
                    }
                }
                .buttonStyle(SWPrimaryButtonStyle())
                Label("Age and weight stay private.", systemImage: "lock.fill")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(22)
        }
        .background(Color.black)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(onboarding ? "SaunaWise" : "Age & weight")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showRoutine) {
            if let estimate {
                RoutineForm(account: account, estimate: estimate, weightUnit: unit, draft: $routine)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(focus == .age ? "Next" : "Done") { focus = focus == .age ? .weight : nil }
            }
        }
    }

    private var measurements: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Age", systemImage: "calendar").font(.headline)
            HStack {
                TextField("Age", text: $age, prompt: Text("Enter age"))
                    .keyboardType(.numberPad).focused($focus, equals: .age)
                    .font(.title3.bold().monospacedDigit())
                Text("years").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).frame(minHeight: 52)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 12))
            if years == nil && (attemptedSave || !age.isEmpty) {
                Text("Enter a whole number from 13 to 110.").font(.footnote).foregroundStyle(Color.swHeat)
            }
            Divider()
            HStack {
                Label("Weight", systemImage: "scalemass").font(.headline)
                Spacer()
                Picker("Weight unit", selection: Binding(get: { unit }, set: changeUnit)) {
                    ForEach(WeightUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).frame(width: 120)
            }
            HStack {
                TextField("Weight", text: Binding(get: { weight }, set: { weight = $0; originalKg = nil }),
                          prompt: Text("Enter weight"))
                    .keyboardType(.decimalPad).focused($focus, equals: .weight)
                    .font(.title3.bold().monospacedDigit())
                Text(unit.rawValue).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).frame(minHeight: 52)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 12))
            if kilograms == nil && (attemptedSave || !weight.isEmpty) {
                Text(unit == .kg ? "Enter a weight from 30 to 300 kg."
                                 : "Enter the equivalent of 30–300 kg in pounds (about 66.1–661.4 lb).")
                    .font(.footnote).foregroundStyle(Color.swHeat)
            }
        }
        .privacySensitive()
        .swCard()
    }

    private var zonePreview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Heart rate zones")
            } icon: {
                Image(systemName: "heart.fill").foregroundStyle(Color.swHeat)
            }
            .font(.headline)
            HStack(spacing: 5) {
                ForEach(0..<5) { index in
                    VStack(spacing: 6) {
                        Capsule().fill([Color.blue, .mint, .yellow, .swHeat, .red][index]).frame(height: 6)
                        Text("Z\(index + 1)").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityHidden(true)
            if let estimate {
                LabeledContent("Estimated max HR") {
                    Text("\(estimate.maxHR, format: .number.precision(.fractionLength(0...2))) bpm")
                }
                .font(.subheadline.bold().monospacedDigit()).privacySensitive()
            }
            Text(pulse.manualCutoffs == nil
                 ? "You can adjust your zones later in Settings."
                 : "Your manual cutoffs stay in use until you switch to age and weight zones.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .swCard()
    }

    private func submit() {
        attemptedSave = true
        guard let estimate else {
            focus = years == nil ? .age : .weight
            return
        }
        focus = nil
        if onboarding {
            if !routine.initialized { routine = RoutineForm.Draft(account: account) }
            showRoutine = true
        } else {
            estimate.save(account: account, unit: unit)
            pulse.reload()
            dismiss()
        }
    }
}

private struct RoutineForm: View {
    // Keep the second step intact when going back to correct a measurement.
    struct Draft {
        var temperature = ""
        var favorite = Mode.sauna
        var goal = 3
        var initialized = false

        init() {}

        init(account: String, defaults: UserDefaults = .standard) {
            temperature = defaults.string(forKey: "unit" + account) ?? ""
            favorite = defaults.string(forKey: "favorite" + account).flatMap(Mode.init(rawValue:)) ?? .sauna
            let saved = defaults.integer(forKey: "goal" + account)
            goal = (1...30).contains(saved) ? saved : 3
            initialized = true
        }
    }

    let account: String
    let estimate: AgeWeightZones
    let weightUnit: WeightUnit
    @Binding var draft: Draft
    @EnvironmentObject private var pulse: PulseSettings
    @EnvironmentObject private var store: JournalStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SurveyHeading(step: 2, title: "Set your routine",
                              subtitle: "Choose how you track sessions and how often you want to go.")
                VStack(alignment: .leading, spacing: 14) {
                    Text("Temperature").font(.headline)
                    HStack {
                        ForEach(["F", "C"], id: \.self) { value in
                            let selected = draft.temperature == value
                            Button {
                                draft.temperature = value
                            } label: {
                                Text("°" + value).font(.title3.bold())
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .foregroundStyle(selected ? Color.black : .primary)
                                    .background(selected ? Color.swHeat : .black,
                                                in: RoundedRectangle(cornerRadius: 12))
                            }
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .swCard()
                VStack(alignment: .leading, spacing: 12) {
                    Text("First session on menu").font(.headline)
                    ForEach(Mode.allCases, id: \.self) { mode in
                        let selected = mode == draft.favorite
                        Button {
                            draft.favorite = mode
                        } label: {
                            HStack(spacing: 12) {
                                SWModeBadge(mode: mode)
                                Text(mode.rawValue).font(.headline)
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).foregroundStyle(selected ? Color.swHeat : .secondary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .swCard()
                Stepper(value: $draft.goal, in: 1...30) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Weekly goal").font(.headline)
                        Text(draft.goal == 1 ? "1 session" : "\(draft.goal) sessions")
                            .font(.title3.bold().monospacedDigit()).foregroundStyle(Color.swHeat)
                    }
                }
                .swCard()
                Text(store.community.sharingNotice)
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Save preferences") {
                    if estimate.completeOnboarding(account: account, weightUnit: weightUnit, temperature: draft.temperature,
                                                   favorite: draft.favorite, goal: draft.goal) {
                        store.preferencesChanged()
                        pulse.reload()
                    }
                }
                .buttonStyle(SWPrimaryButtonStyle())
                .disabled(draft.temperature.isEmpty)
            }
            .padding(22)
        }
        .background(Color.black)
        .navigationTitle("SaunaWise")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension Community {
    var defaultAudience: String { visibility == "followers" ? "followers" : "public" }

    var sharingNotice: String {
        let audience = defaultAudience == "followers" ? "with your followers" : "publicly"
        return "Saved workouts post \(audience) to Feed, including venue and conditions. Your journal notes and heart rate stay private."
    }

    static func picture(_ avatar: Data?, size: CGFloat) -> some View {
        Group {
            if let avatar, let image = UIImage(data: avatar) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.swHeat)
            }
        }.frame(width: size, height: size).clipShape(Circle())
    }
}

// MARK: - Weekly activity and insights

private struct WeekOverview: View {
    let records: [Session]
    let goal: Int
    let title: String
    let start: () -> Void
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let today = Date.now
        let week = calendar.dateInterval(of: .weekOfYear, for: today)
        let startOfWeek = week?.start ?? today
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: startOfWeek) }
        let recent = records.filter { week?.contains($0.date) == true }
        let minutes = Int(recent.reduce(0) { $0 + $1.saved } / 60)
        let progress = min(Double(recent.count) / Double(max(goal, 1)), 1)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        VStack(spacing: 20) {
            layout {
                VStack(alignment: .leading, spacing: 5) {
                    Text("This week").swEyebrow()
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(minutes, format: .number)
                            .font(.system(.largeTitle, design: .default, weight: .heavy).monospacedDigit())
                        Text("min").font(.title3.bold()).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    Text(goal == 1 ? "\(recent.count) of 1 session" : "\(recent.count) of \(goal) sessions")
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    Circle().stroke(Color.swHeat.opacity(0.17), lineWidth: 8)
                    if progress > 0 {
                        Circle().trim(from: 0, to: progress)
                            .stroke(Color.swHeat, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(Color.swHeat)
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .frame(width: 68)
                }
                .frame(width: 82, height: 82).padding(5)
                .accessibilityLabel("Weekly goal")
                .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
            }
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        let active = recent.contains { calendar.isDate($0.date, inSameDayAs: day) }
                        let current = calendar.isDate(day, inSameDayAs: today)
                        VStack(spacing: 6) {
                            Text(day, format: .dateTime.weekday(.narrow))
                                .font(.caption2.bold()).foregroundStyle(current ? Color.swHeat : .secondary)
                            Text(day, format: .dateTime.day())
                                .font(.footnote.bold().monospacedDigit())
                                .foregroundStyle(active ? Color.black : Color.primary)
                                .frame(width: 32, height: 32)
                                .background(active ? Color.swHeat : .white.opacity(0.055), in: Circle())
                                .overlay {
                                    if current { Circle().strokeBorder(Color.swHeat, lineWidth: 1.5) }
                                }
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month()))
                        .accessibilityValue(active ? "Session saved" : "No sessions")
                    }
                }
            }
            Button(title, systemImage: "play.fill", action: start)
                .buttonStyle(SWPrimaryButtonStyle())
        }
        .swCard()
    }
}

private struct ActivityChart: View {
    let records: [Session]
    @Environment(\.calendar) private var calendar

    var body: some View {
        let today = calendar.startOfDay(for: .now)
        let days = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let since = days.first ?? today
        let recent = records.filter { $0.date >= since && $0.date <= .now }
        let daily = Dictionary(grouping: recent) { calendar.startOfDay(for: $0.date) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Last 7 days").swEyebrow()
            Text("\(Int(recent.reduce(0) { $0 + $1.saved } / 60)) min")
                .font(.largeTitle.bold().monospacedDigit())
            if recent.isEmpty {
                Text("Log a session to see your daily minutes here.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Chart(days, id: \.self) { day in
                    ForEach(Mode.allCases, id: \.self) { mode in
                        let sessions = daily[day, default: []].filter { $0.mode == mode }
                        let minutes = sessions.reduce(0) { $0 + $1.saved } / 60
                        BarMark(x: .value("Day", day, unit: .day),
                                y: .value("Minutes", minutes), width: .ratio(0.55))
                            .foregroundStyle(mode.color)
                            .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))), \(mode.rawValue)")
                            .accessibilityValue("\(minutes.formatted(.number.precision(.fractionLength(0...1)))) min")
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) {
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        AxisValueLabel()
                    }
                }
                .frame(height: 144)
            }
        }
        .swCard()
    }
}

extension Dashboard {
    var home: some View {
        NavigationStack {
            List {
                WeekOverview(records: journal.history, goal: goal, title: startLabel) { tab = .start }
                    .swCardRow()
                Section {
                    historyRows(Array(journal.history.prefix(3)))
                } header: {
                    HStack {
                        Text("Recent sessions").swEyebrow()
                        Spacer()
                        Button("See all history") {
                            activityFilter = .all
                            tab = .activities
                        }
                        .textCase(nil).font(.subheadline.weight(.semibold))
                        .contentShape(Rectangle().inset(by: -10))
                    }
                }
            }
            .swList()
            .refreshable { await store.refresh() }
            .navigationTitle("SaunaWise")
            .toolbar { dashboardToolbar }
        }
    }

    var startLabel: String {
        if let run = journal.current { return "Return to " + run.mode.rawValue }
        if journal.handoff != nil { return "Check Watch timer" }
        if recap != nil { return "View recap" }
        return onboarded ? "Start a session" : "Set up your first session"
    }

    var activities: some View {
        let records = activityFilter.records(in: journal)
        return NavigationStack {
            List {
                if journal.history.isEmpty && store.syncing {
                    ProgressView("Loading activities…").swCardRow()
                } else {
                    Section {
                        historyRows(records, filter: activityFilter)
                    } header: {
                        Text(records.count == 1 ? "1 workout" : "\(records.count) workouts").swEyebrow()
                    }
                }
            }
            .swList()
            .safeAreaInset(edge: .top, spacing: 0) { ActivityFilters(selection: $activityFilter) }
            .refreshable { await store.refresh() }
            .navigationTitle("Activities")
            .toolbar { dashboardToolbar }
        }
    }

    @ViewBuilder func historyRows(_ records: [Session], filter: ActivityFilter? = nil) -> some View {
        if records.isEmpty {
            VStack(spacing: 8) {
                if let mode = filter?.mode, !journal.history.isEmpty {
                    Image(systemName: mode.icon).font(.title2).foregroundStyle(mode.color)
                    Text("No \(mode.rawValue.lowercased()) sessions").font(.headline)
                    Text("Choose All to see your other workouts.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Image(systemName: "stopwatch").font(.title2).foregroundStyle(Color.swHeat)
                    Text("No saved sessions yet").font(.headline)
                    Text("Finish a timer or log a session manually to start your history.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .swCard()
            .swCardRow()
        }
        ForEach(records) { item in
            Button { detail = item } label: {
                ActivityRow(record: item, showDetails: filter != nil)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open session recap")
            .listRowBackground(Color.swSurface)
            .swipeActions(allowsFullSwipe: false) {
                Button("Delete session", systemImage: "trash", role: .destructive) { deletingSession = item }
            }
        }
    }

    var insights: some View {
        NavigationStack {
            List {
                ActivityChart(records: journal.history).swCardRow()
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 12)], spacing: 12) {
                        ForEach(Mode.allCases, id: \.self) { option in
                            let records = journal.history.filter { $0.mode == option }
                            let minutes = Int(records.reduce(0) { $0 + $1.saved } / 60)
                            VStack(alignment: .leading, spacing: 8) {
                                Label(option.rawValue, systemImage: option.icon)
                                    .font(.subheadline.bold()).foregroundStyle(option.color)
                                Text("\(minutes) min").font(.title2.bold().monospacedDigit())
                                Text(records.count == 1 ? "1 session" : "\(records.count) sessions")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .swCard()
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .swCardRow()
                } header: {
                    Text(journal.history.count == 1 ? "All time · 1 session" : "All time · \(journal.history.count) sessions")
                        .swEyebrow()
                }
                if journal.current == nil && journal.handoff == nil {
                    ReadinessCard(account: account)
                    HealthPanel(unit: unit, history: journal.history).id(unit)
                }
                Section { ZoneSettingsLink() }.listRowBackground(Color.swSurface)
            }
            .swList()
            .refreshable { await store.refresh() }
            .navigationTitle("Insights")
            .toolbar { dashboardToolbar }
        }
    }

    func sharing(_ item: Session) -> some View {
        let post = store.post(for: item)
        let text = "SaunaWise · " + item.mode.rawValue + " · " + clock(item.saved)
        return Section("Share mode and duration") {
            ShareLink(item: text) { Label("Share recap…", systemImage: "square.and.arrow.up") }
            if post != nil {
                Button("View post", systemImage: "person.2.fill") {
                    detail = nil
                    recap = nil
                    tab = .feed
                }
            }
            Button(post == nil ? "Share workout" : "Edit post", systemImage: "square.and.pencil") {
                composePost = journal.history.first { $0.id == item.id }
            }
        }
        .sheet(item: $composePost) { session in
            WorkoutComposer(item: session, post: store.post(for: session),
                            defaultAudience: store.community.defaultAudience) { caption, visibility, photo in
                guard let saved = journal.history.first(where: { $0.id == session.id }) else { return }
                store.share(saved, caption: caption, visibility: visibility, photo: photo)
                composePost = nil
                detail = nil
                recap = nil
                tab = .feed
            }
        }
        .listRowBackground(Color.swSurface)
    }

    var feed: some View {
        NavigationStack {
            List {
                ForEach(store.community.posts) { post in
                    Section {
                        VStack(alignment: .leading, spacing: 14) {
                            postHeader(post)
                            LabeledContent {
                                Text(clock(post.duration))
                                    .font(.title2.bold().monospacedDigit())
                                    .foregroundStyle(.primary)
                            } label: {
                                HStack(spacing: 10) {
                                    SWModeBadge(mode: post.mode)
                                    Text(post.mode.rawValue).font(.title3.bold())
                                }
                            }
                            FeedDetails(post: post)
                            if !post.caption.isEmpty { Text(post.caption) }
                            if let photo = post.photo, let image = UIImage(data: photo) {
                                Image(uiImage: image).resizable().scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .frame(maxWidth: .infinity)
                                    .accessibilityLabel("Attached photo")
                            }
                            PostReplies(post: post)
                        }
                        .swCard()
                        .swCardRow()
                    }
                }
            }
            .swList()
            .refreshable { await store.refresh() }
            .overlay {
                if store.community.posts.isEmpty && store.syncing {
                    ProgressView("Loading Feed…")
                } else if store.community.posts.isEmpty {
                    ContentUnavailableView("No workouts in your feed yet", systemImage: "figure.cooldown",
                        description: Text(journal.history.isEmpty
                            ? "Finish a session on iPhone or Apple Watch to post it here."
                            : "Finish a session or share a workout again from Activities."))
                        .allowsHitTesting(false)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Feed")
            .toolbar { dashboardToolbar }
        }
    }

    private func postHeader(_ post: Community.Post) -> some View {
        let mine = store.owns(post)
        let username = mine ? store.community.username : post.author ?? ""
        let name = mine ? store.community.name : post.authorName ?? ""
        let fallback = mine ? "You" : "SaunaWise member"
        let audience = post.visibility ?? store.community.defaultAudience
        return HStack(spacing: 10) {
            Community.picture(mine ? store.community.avatar : post.authorAvatar, size: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(username.isEmpty ? (name.isEmpty ? fallback : name) : "@" + username).font(.headline)
                if let date = post.date {
                    Label(date.formatted(date: .abbreviated, time: .shortened),
                          systemImage: audience == "followers" ? "person.2" : "globe")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityHint(audience == "followers" ? "Followers" : "Public")
                }
            }
            Spacer(minLength: 0)
            Menu {
                if mine {
                    Button("Delete post", systemImage: "trash", role: .destructive) {
                        store.deletePost(post.id)
                    }
                } else if let author = post.userID {
                    MemberActions(userID: author)
                }
            } label: {
                Label("Post options", systemImage: "ellipsis")
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
            }
            .foregroundStyle(.secondary)
        }
    }

    private var notifications: some View {
        NavigationStack {
            List {
                if let recent = journal.history.first {
                    HStack(spacing: 12) {
                        SWModeBadge(mode: recent.mode)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Saved " + recent.mode.rawValue + " · " + clock(recent.saved))
                                .font(.headline.monospacedDigit())
                            Text(recent.date.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swCard()
                    .swCardRow()
                }
                Section {
                    LabeledContent("Your posts", value: store.myPostCount, format: .number)
                }
                .monospacedDigit()
                .listRowBackground(Color.swSurface)
            }
            .swList()
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { notificationsOpen = false } }
        }
        .presentationDetents([.medium, .large])
    }

    var profile: some View {
        NavigationStack {
            List {
                if let message = store.syncMessage {
                    Text(message).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.swSurface)
                }
                Section("Your profile") {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 14) {
                            Community.picture(store.community.avatar, size: 64).accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(store.community.name.isEmpty ? "You" : store.community.name).font(.title2.bold())
                                if !store.community.username.isEmpty { Text("@" + store.community.username) }
                            }
                        }
                        if !store.community.bio.isEmpty { Text(store.community.bio).foregroundStyle(.secondary) }
                        Divider()
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { profileStats }
                            VStack(alignment: .leading, spacing: 12) { profileStats }
                        }
                        Button("Edit profile") { editing = true }
                            .buttonStyle(SWPrimaryButtonStyle())
                        Text(store.community.sharingNotice).font(.footnote).foregroundStyle(.secondary)
                    }
                    .swCard()
                    .swCardRow()
                }
                Section {
                    if !store.community.following.isEmpty || !store.community.blocked.isEmpty {
                        NavigationLink("Following and blocked accounts") { AccountConnections() }
                    }
                    Button("Settings", systemImage: "gearshape") { configuring = true }
                    Button("Sign out", role: .destructive, action: logout)
                }
                .listRowBackground(Color.swSurface)
            }
            .swList()
            .refreshable { await store.refresh() }
            .navigationTitle("Profile")
            .toolbar { Button("Done") { profileOpen = false } }
            .sheet(isPresented: $editing) {
                NavigationStack {
                    ProfileEditor(community: store.community)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { editing = false }
                            }
                        }
                }
            }
            .sheet(isPresented: $configuring) { profileSettings }
        }
    }

    @ViewBuilder private var profileStats: some View {
        SWStat(name: "Sessions", value: journal.history.count)
        SWStat(name: "Posts", value: store.myPostCount)
        SWStat(name: "Following", value: store.community.following.count)
    }

    private func synced<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: {
            binding.wrappedValue = $0
            store.preferencesChanged()
        })
    }

    private var profileSettings: some View {
        NavigationStack {
            Form {
                Section("Heart rate") {
                    NavigationLink {
                        AgeWeightForm(account: account, onboarding: false)
                    } label: {
                        Label("Age & weight", systemImage: "heart.fill")
                    }
                    ZoneSettingsLink()
                }
                .listRowBackground(Color.swSurface)

                Section("Session preferences") {
                    Picker("Temperature", selection: synced($unit)) {
                        if unit.isEmpty { Text("Choose").tag("") }
                        Text("°F").tag("F")
                        Text("°C").tag("C")
                    }.disabled(!temperature.isEmpty)
                    Picker("Favorite", selection: synced($favorite)) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                    }
                }
                .listRowBackground(Color.swSurface)

                Section("Goals and rounds") {
                    Stepper("Weekly goal · \(goal) sessions", value: synced($goal), in: 1...30)
                    Stepper("Contrast · \(rounds) rounds", value: $rounds, in: 1...5)
                        .disabled(journal.current != nil)
                }
                .monospacedDigit()
                .listRowBackground(Color.swSurface)
            }
            .swList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { configuring = false } }
        }
    }
}

private struct MemberActions: View {
    let userID: UUID
    @EnvironmentObject private var store: JournalStore

    var body: some View {
        let follows = store.community.following.contains(userID)
        Button(follows ? "Unfollow" : "Follow", systemImage: follows ? "person.badge.minus" : "person.badge.plus") {
            store.toggleFollow(userID)
        }
        Button("Block", systemImage: "hand.raised", role: .destructive) {
            store.toggleBlock(userID)
        }
    }
}

private struct AccountConnections: View {
    @EnvironmentObject private var store: JournalStore

    var body: some View {
        List {
            connections("Following", ids: store.community.following, blocked: false)
            connections("Blocked", ids: store.community.blocked, blocked: true)
        }
        .swList()
        .navigationTitle("Accounts")
        .refreshable { await store.refresh() }
    }

    @ViewBuilder private func connections(_ title: String, ids: Set<UUID>, blocked: Bool) -> some View {
        if !ids.isEmpty {
            Section(title) {
                ForEach(ids.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                    let post = store.community.posts.first { $0.userID == id }
                    HStack {
                        Text(post?.author.map { "@" + $0 } ?? "Member · " + id.uuidString.prefix(8))
                        Spacer()
                        Button(blocked ? "Unblock" : "Unfollow") {
                            if blocked { store.toggleBlock(id) } else { store.toggleFollow(id) }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .listRowBackground(Color.swSurface)
        }
    }
}

private struct FeedDetails: View {
    let post: Community.Post
    @EnvironmentObject private var recaps: RecapResults
    @EnvironmentObject private var store: JournalStore

    var body: some View {
        let measured = store.owns(post) ? recaps.previews[post.sessionID ?? post.id]?.averageBPM : nil
        let average = measured.map { "Avg \($0) bpm" } ?? post.manualAverageBPM.map { "Manual avg \($0) bpm" }
        let reading = post.temperature.map { post.mode == .contrast ? "Heat \($0)" : $0 }
        let humidity = post.humidityPct.map { "\($0)% humidity" }
        let details = [post.venueName, reading, humidity, average].compactMap { $0 }.joined(separator: " · ")
        if !details.isEmpty {
            Text(details).font(.subheadline).foregroundStyle(.secondary).privacySensitive()
        }
    }
}

struct PostReplies: View {
    let post: Community.Post
    @EnvironmentObject private var store: JournalStore
    @State private var draft = ""
    private var comment: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let replies = post.replies ?? []
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                let likes = post.likes + (post.liked ? 1 : 0)
                Button { store.toggleLike(post.id) } label: {
                    Label(likes == 1 ? "1 like" : "\(likes) likes", systemImage: post.liked ? "heart.fill" : "heart")
                        .foregroundStyle(post.liked ? Color.swHeat : .secondary)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                Spacer()
                Label("\(replies.count)", systemImage: "bubble.right")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(replies.count == 1 ? "1 comment" : "\(replies.count) comments")
            }
            .font(.subheadline.weight(.semibold).monospacedDigit())
            ForEach(replies) { reply in
                let mine = store.isViewer(reply.userID)
                let author = reply.author ?? ""
                HStack(alignment: .firstTextBaseline) {
                    Text((mine ? "You" : author.isEmpty ? "SaunaWise member" : author) + " · " + reply.body)
                        .font(.subheadline)
                    Spacer()
                    Menu {
                        if mine {
                            Button("Delete comment", systemImage: "trash", role: .destructive) {
                                store.removeComment(reply.id, from: post.id)
                            }
                        } else {
                            MemberActions(userID: reply.userID)
                        }
                    } label: {
                        Label("Comment options", systemImage: "ellipsis").labelStyle(.iconOnly)
                            .frame(width: 44, height: 36)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            if comment.unicodeScalars.count > 500 {
                Text("Use up to 500 characters.").font(.footnote).foregroundStyle(.orange)
            }
            HStack {
                TextField("Add a comment", text: $draft, axis: .vertical)
                Button("Post") {
                    store.addComment(comment, to: post.id)
                    draft = ""
                }
                .buttonStyle(.borderless)
                .fontWeight(.bold)
                .disabled(comment.isEmpty || comment.unicodeScalars.count > 500)
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(Color.swRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: JournalStore
    @State private var original: Community
    @State private var draft: Community
    @State private var photo: PhotosPickerItem?
    @State private var failed = false
    @State private var loading = false

    init(community: Community) {
        var profile = community
        profile.posts = []
        _original = State(initialValue: profile)
        _draft = State(initialValue: profile)
    }

    private var validUsername: Bool {
        draft.username.isEmpty || ((3...24).contains(draft.username.count) &&
            draft.username.range(of: "^[A-Za-z0-9_]+([.][A-Za-z0-9_]+)*$", options: .regularExpression) != nil)
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    Community.picture(draft.avatar, size: 80).accessibilityHidden(true)
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("Choose avatar", systemImage: "photo")
                    }
                    .buttonStyle(.bordered)
                    if loading { ProgressView() }
                    if failed {
                        Text("Couldn’t load this photo. Try another image.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                if draft.avatar != nil {
                    Button("Remove avatar", role: .destructive) {
                        photo = nil
                        draft.avatar = nil
                        failed = false
                    }.disabled(loading)
                }
            }
            .listRowBackground(Color.swSurface)
            Section {
                TextField("Name", text: $draft.name)
                if draft.name.unicodeScalars.count > 30 {
                    Text("Use up to 30 characters.").foregroundStyle(.orange)
                }
                TextField("Username", text: $draft.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Name and username").swEyebrow()
            } footer: {
                Text("Usernames are optional. Use 3–24 letters, numbers or underscores, with single periods between words.")
            }
            .listRowBackground(Color.swSurface)
            Section("Bio") {
                TextField("About you", text: $draft.bio, axis: .vertical)
                    .lineLimit(3...8)
                if draft.bio.unicodeScalars.count > 160 {
                    Text("Use up to 160 characters.").foregroundStyle(.orange)
                }
            }
            .listRowBackground(Color.swSurface)
            Section {
                Picker("Profile visibility", selection: $draft.visibility) {
                    Text("Private").tag("private")
                    Text("Followers").tag("followers")
                    Text("Public").tag("public")
                }
            } footer: {
                Text("Profile visibility includes venue presets. " + draft.sharingNotice)
            }
            .listRowBackground(Color.swSurface)
        }
        .swList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Edit profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Save") {
                store.saveProfile(draft, original: original)
                dismiss()
            }.disabled(loading || !validUsername || draft.name.unicodeScalars.count > 30 ||
                       draft.bio.unicodeScalars.count > 160)
        }
        .task(id: photo) {
            guard let photo else { return }
            loading = true
            failed = false
            let data = try? await photo.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            loading = false
            guard let data, let image = UIImage(data: data),
                  let thumb = image.preparingThumbnail(of: CGSize(width: 320, height: 320)),
                  let jpeg = thumb.jpegData(compressionQuality: 0.8), jpeg.count <= 393_198 else {
                failed = true
                return
            }
            draft.avatar = jpeg
        }
    }
}
#endif
