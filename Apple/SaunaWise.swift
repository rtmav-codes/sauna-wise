import SwiftUI
import WatchConnectivity
#if os(watchOS)
import Combine
#endif
#if os(iOS)
import PhotosUI
import UIKit
#endif

@main struct SaunaWise: App {
    init() { GuestTransfer.shared.start() }

    var body: some Scene {
        WindowGroup { Welcome() }
        #if os(watchOS)
        .backgroundTask(.watchConnectivity) {
            await GuestTransfer.shared.drainBackgroundDelivery()
        }
        #endif
    }
}

extension Mode {
    var color: Color {
        #if os(watchOS)
        .watchIce
        #else
        switch self {
        case .sauna: .orange
        case .steam: .purple
        case .ice: .cyan
        case .contrast: .mint
        }
        #endif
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

// The guest dashboard and background imports share one main-thread journal.
// Signed-in dashboards always have their own store.
@MainActor
final class JournalStore: ObservableObject {
    static let guest = JournalStore(account: "")
    private let account: String
    private let file = GuestJournalFile(directory: .applicationSupportDirectory)
    private var defaultsKey: String { "journal.v1" + account }
    @Published private(set) var journal = Journal()
    @Published private(set) var loadFailed = true

    init(account: String) {
        self.account = account
        retryLoad()
    }

    func retryLoad() {
        guard loadFailed else { return }
        do {
            let data = UserDefaults.standard.data(forKey: defaultsKey)
            if account.isEmpty { journal = try file.read(legacy: data) }
            else if let data { journal = try Journal.restore(data) }
            loadFailed = false
        } catch {
            // Protected storage may be unavailable on a background launch.
            // Never acknowledge a row or replace an unreadable journal.
            loadFailed = true
        }
    }

    func save(_ updated: Journal) -> Bool {
        guard persist(updated) else { return false }
        journal = updated
        return true
    }

    private func persist(_ value: Journal) -> Bool {
        guard !loadFailed else { return false }
        do {
            if account.isEmpty {
                try file.write(value)
            } else {
                UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: defaultsKey)
            }
            return true
        } catch { return false }
    }

    func receive(_ completion: GuestCompletion) -> Bool {
        retryLoad()
        guard !loadFailed, let updated = journal.receiving(completion, account: account, persist: persist) else { return false }
        if updated != journal { journal = updated }
        return true
    }

    func disconnect(_ link: WatchHandoff) -> Bool {
        guard let updated = journal.disconnecting(link, account: account, persist: persist) else { return false }
        journal = updated
        return true
    }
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

    @MainActor func start() {
        JournalStore.guest.retryLoad()
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState == .notActivated {
            #if os(watchOS)
            guard !activating else { return }
            activating = true
            #endif
            session.activate()
        } else if session.activationState == .activated {
            #if os(watchOS)
            flush(session)
            #else
            WatchTimerLink.shared.refresh(session)
            #endif
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                 error: Error?) {
        #if os(watchOS)
        DispatchQueue.main.async {
            self.activating = false
            if state == .activated { self.flush(session) }
        }
        #else
        DispatchQueue.main.async { WatchTimerLink.shared.refresh(session) }
        #endif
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
    @MainActor @Published private var activating = false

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

    @MainActor private func flush(_ session: WCSession) {
        guard session.activationState == .activated, session.isCompanionAppInstalled else { return }
        let outstanding = session.outstandingUserInfoTransfers.map(\.userInfo)
        for completion in outbox.pending(in: JournalStore.guest.journal, outstanding: outstanding) {
            if let message = completion.userInfo { session.transferUserInfo(message) }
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
        DispatchQueue.main.sync {
            if self.outbox.acknowledge(receipt, in: JournalStore.guest.journal) { self.persistOutbox() }
        }
    }
    #else
    func sessionDidBecomeInactive(_ session: WCSession) {
        DispatchQueue.main.async { WatchTimerLink.shared.cancelRequest() }
    }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let completion = GuestCompletion(userInfo: userInfo) else { return }
        // Commit before this callback returns. The serial delegate queue
        // keeps reactivation for a replacement Watch behind this callback.
        let saved = DispatchQueue.main.sync { JournalStore.guest.receive(completion) }
        guard saved, session.activationState == .activated,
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
    #endif

    init(account: String, logout: @escaping () -> Void) {
        self.account = account
        self.logout = logout
        _rounds = AppStorage(wrappedValue: 2, "rounds" + account)
        #if os(iOS)
        _community = State(initialValue: Community.read(account))
        #endif
        _store = StateObject(wrappedValue: account.isEmpty ? JournalStore.guest : JournalStore(account: account))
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
        let command = run?.command(action, at: now) ?? TimerCommand(sequence: 1, issuedAt: now, action: action)
        var updated = journal
        guard updated.apply(command, to: run?.id ?? UUID(), host: GuestTransfer.timerHostID, at: now,
                            defaultRounds: rounds, temperature: temperatureLabel), store.save(updated) else { return }
        setup = false
        if action == .finish, let record = updated.history.first { showRecap(record) }
    }

    private func saveManual() {
        guard manual, journal.handoff == nil, journal.current == nil else { return }
        var record = Session(mode: mode, saved: Double(minutes * 60))
        if mode != .contrast { record.setTemperature(temperature, unit: unit) }
        var updated = journal
        updated.history.insert(record, at: 0)
        if store.save(updated) { showRecap(record) }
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
    @ObservedObject private var watch = WatchTimerLink.shared
    @State private var timerToDisconnect: WatchHandoff?
    enum Tab { case home, feed, start, insights }
    @State private var tab = Tab.home
    @State private var community: Community
    @State private var detail: Session?
    @State private var composePost: Session?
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
            .environmentObject(pulse)
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    store.retryLoad()
                    if pulse.loadFailed { pulse.reload() }
                }
                #if os(iOS)
                if account.isEmpty {
                    // The connection may have stayed reachable while the app
                    // was away. Ask for status without replaying the command.
                    if phase == .active { watch.check() }
                    else { watch.cancelRequest() }
                }
                #endif
            }
            #if os(watchOS)
            .onChange(of: scenePhase == .active && onboarded && !setup && recap == nil && journal.current == nil,
                      initial: true) { _, ready in GuestTransfer.shared.acceptsTimerStart = ready }
            .onChange(of: journal.current?.id) { previous, current in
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
            Button("Try again") { store.retryLoad() }
        } else {
            loadedDashboard
        }
    }

    @ViewBuilder private var loadedDashboard: some View {
        #if os(iOS)
        if needsOnboarding {
            tracker.tint(.orange)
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
            .tint(.watchIce)
        } else {
            // Reset the scroll position after saving preferences so the favorite is visible.
            tracker.id(onboarded).tint(.watchIce)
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
            home.tabItem { Label("Home", systemImage: "house.fill") }.tag(Tab.home)
            feed.tabItem { Label("Feed", systemImage: "person.2.fill") }.tag(Tab.feed)
            tracker.tabItem { Label("Start", systemImage: "play.circle.fill") }.tag(Tab.start)
            insights.tabItem { Label("Insights", systemImage: "chart.bar.fill") }.tag(Tab.insights)
        }
        .tint(.orange)
        .onAppear { if journal.current != nil || journal.handoff != nil { tab = .start } }
        .onChange(of: community) { _, value in value.save(account) }
        .sheet(isPresented: $profileOpen) { profile }
        .sheet(isPresented: $notificationsOpen) { notifications }
        .sheet(item: $detail) { item in
            NavigationStack {
                List {
                    Recap(record: item, history: journal.history) { detail = nil }
                    sharing(item)
                }.navigationTitle("Recap")
            }
        }
    }
    #endif

    var tracker: some View {
        NavigationStack {
            List {
                if let recap {
                    Recap(record: recap, history: journal.history) { self.recap = nil }
                    #if os(iOS)
                    sharing(recap)
                    #endif
                } else if !onboarded && journal.current == nil {
                    Section("Make SaunaWise yours") {
                        Picker("Temperature", selection: $unit) {
                            Text("Choose").tag("")
                            Text("°F").tag("F")
                            Text("°C").tag("C")
                        }
                        Picker("First session on menu", selection: $favorite) {
                            ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                        }
                        #if os(watchOS)
                        watchStepper("Weekly goal (sessions)", value: $goal, in: 1...30)
                        #else
                        Stepper("Weekly goal · \(goal) sessions", value: $goal, in: 1...30)
                        #endif
                        Button("Save preferences") { onboarded = true }.disabled(unit.isEmpty)
                    }
                } else {
                    #if os(iOS)
                    if account.isEmpty && journal.current == nil {
                        if watch.busy { ProgressView("Checking Apple Watch…") }
                        if !watch.message.isEmpty { Text(watch.message).font(.footnote) }
                    }
                    #endif
                    if let run = journal.current {
                        SessionPulseReader(run: run) { reading in
                            controls(run, reading: reading)
                        }
                    } else if account.isEmpty, let handoff = journal.handoff {
                        #if os(iOS)
                        watchControls(handoff)
                        #endif
                    } else if setup {
                        Section {
                            Button { setup = false } label: {
                                Label("All sessions", systemImage: "chevron.left")
                            }
                            if manual {
                                #if os(watchOS)
                                watchStepper("Minutes", value: $minutes, in: 1...240)
                                #else
                                Stepper("\(minutes) min", value: $minutes, in: 1...240)
                                #endif
                                temperatureField(mode)
                                Button("Save session") { saveManual() }
                                Button("Back to timer") { manual = false; temperature = "" }
                            } else {
                                if mode == .contrast {
                                    #if os(watchOS)
                                    watchStepper("Rounds", value: $rounds, in: 1...5)
                                    #else
                                    Stepper("\(rounds) rounds", value: $rounds, in: 1...5)
                                    #endif
                                    Text("Switch from sauna to ice bath with Next stage.").font(.caption)
                                }
                                Button { startOnWatch = false; warning = true } label: {
                                    Label("Start timer", systemImage: "play.fill")
                                        .frame(maxWidth: .infinity)
                                }.buttonStyle(.borderedProminent).tint(mode.color).foregroundStyle(.black)
                                #if os(iOS)
                                if account.isEmpty && watch.reachable {
                                    Button("Start on Apple Watch") { startOnWatch = true; warning = true }
                                }
                                #endif
                                Button("Log manually") { manual = true }
                            }
                        }
                        #if os(iOS)
                        .disabled(account.isEmpty && watch.busy)
                        #endif
                    } else {
                        Section("Choose a session") {
                            ForEach(orderedModes, id: \.self) { option in
                                Button {
                                    mode = option
                                    temperature = ""
                                    manual = false
                                    setup = true
                                } label: {
                                    HStack {
                                        Label(option.rawValue, systemImage: option.icon)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption)
                                    }.foregroundStyle(option.color).padding(.vertical, 8)
                                }
                            }
                        }
                    }
                    if !(setup && manual) {
                        Section { ZoneSettingsLink() }
                    }
                    #if os(watchOS)
                    if !setup && journal.current == nil {
                        Section("This week") {
                            let interval = Calendar.current.dateInterval(of: .weekOfYear, for: Date())
                            let recent = journal.history.filter { interval?.contains($0.date) == true }
                            let seconds = recent.reduce(0) { $0 + $1.saved }
                            VStack(alignment: .leading) {
                                Text("\(Int(seconds / 60)) min").font(.title.bold()).foregroundStyle(Color.watchIce)
                                Text("Weekly goal · \(recent.count) / \(goal) sessions").font(.caption)
                            }
                        }
                        if account.isEmpty && !journal.history.isEmpty {
                            Button("Resend to iPhone") { confirmingResend = true }
                                .alert("Resend history?", isPresented: $confirmingResend) {
                                    Button("Cancel", role: .cancel) {}
                                    Button("Resend") { GuestTransfer.shared.resendHistory() }
                                } message: {
                                    Text("Send all saved sessions and temperatures to the paired iPhone’s guest journal. Existing entries stay unchanged.")
                                }
                        }
                        Section("History") {
                            if journal.history.isEmpty { Text("No saved sessions yet").foregroundStyle(.secondary) }
                            ForEach(journal.history) { item in
                                Button { recap = item } label: {
                                    VStack(alignment: .leading) {
                                        Text(item.mode.rawValue + " · " + clock(item.saved)).foregroundStyle(item.mode.color)
                                        Text(item.date.formatted() + " " + item.temperature).font(.caption)
                                        ForEach(item.splits.indices, id: \.self) { i in
                                            let duration = item.splits[i] - (i == 0 ? 0 : item.splits[i - 1])
                                            Text((i.isMultiple(of: 2) ? "Sauna " : "Ice bath ") + clock(duration)).font(.caption)
                                        }
                                    }
                                }.accessibilityHint("Open session recap")
                            }
                        }
                        HealthPanel(unit: unit).id(unit)
                        Button("Edit preferences") { onboarded = false }
                        Picker("Temperature", selection: $unit) {
                            Text("°F").tag("F")
                            Text("°C").tag("C")
                        }.disabled(!temperature.isEmpty)
                    }
                    #endif
                }
            }
            .navigationTitle(journal.current?.mode.rawValue ?? (setup ? mode.rawValue : "SaunaWise"))
            #if os(iOS)
            .toolbar {
                if !needsOnboarding { dashboardToolbar }
            }
            #endif
            .alert("Leave your phone outside", isPresented: $warning) {
                Button("Cancel", role: .cancel) {}
                Button("I understand, start timer") {
                    // On Watch the dial replaces the presenting view before the alert dismisses.
                    warning = false
                    let action = TimerCommand.Action.start(mode, rounds: mode == .contrast ? rounds : nil)
                    #if os(iOS)
                    if startOnWatch && account.isEmpty { watch.submit(action); return }
                    #endif
                    local(action)
                }
            } message: {
                Text("Only bring a wearable if its manufacturer permits these conditions. " + mode.guidance +
                     (startOnWatch ? " The Watch runs this timer. Leave SaunaWise open on its session menu." :
                                    " This timer runs on this device only."))
            }
        }
    }

    #if os(watchOS)
    // On a 40 mm Watch the space between the stepper buttons fits only the number.
    private func watchStepper(_ title: LocalizedStringKey, value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.caption).accessibilityHidden(true)
            Stepper(value: value, in: range) {
                Text(value.wrappedValue, format: .number)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .accessibilityLabel(Text(title))
        }
    }
    #endif

    #if os(iOS)
    @ViewBuilder private func watchControls(_ link: WatchHandoff) -> some View {
        Section("Timer on Apple Watch") {
            if link.pending != nil {
                Text("Waiting for confirmation. Check status before starting another timer.")
            } else if let run = link.snapshot {
                let stages = run.stageCount(defaultRounds: rounds)
                Label(run.stage.rawValue + (run.start == nil ? " · Paused" : " · Running"),
                      systemImage: run.stage.icon)
                Text("Last confirmed stage \(run.splits.count + 1) of \(stages)")
                Button(run.start == nil ? "Resume" : "Pause") {
                    watch.submit(run.start == nil ? .resume : .pause)
                }
                if run.splits.count + 1 < stages {
                    Button("Next stage") { watch.submit(.nextStage) }.disabled(run.start == nil)
                }
                Button("Finish and save") { watch.submit(.finish) }
            }
            Button("Check Watch status") { watch.check() }
            if !watch.reachable {
                Text("Watch offline. Check or finish on your Watch. Reopen both apps to sync.")
            }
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
        }
    }
    #endif

    private var temperatureInput: (unit: String, text: Binding<String>) {
        #if os(watchOS)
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
        #endif
        return (unit, $temperature)
    }

    @ViewBuilder func temperatureField(_ selected: Mode) -> some View {
        if selected != .contrast {
            let input = temperatureInput
            TextField("Temperature °" + input.unit + " (optional)", text: input.text)
        }
    }

    @ViewBuilder private func sessionAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        #if os(watchOS)
        Button(action: action) {
            Label { Text(title) } icon: {
                Image(systemName: symbol).foregroundStyle(Color.watchIce)
            }
        }
        #else
        Button(title, action: action)
        #endif
    }

    @ViewBuilder func controls(_ run: Session, reading: PulseReading?) -> some View {
        Section(run.stage.rawValue) {
            #if os(iOS)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let total = run.elapsed(context.date)
                VStack {
                    Text(clock(total)).font(.largeTitle.bold().monospacedDigit()).foregroundStyle(run.stage.color)
                    if run.mode == .contrast {
                        Text("Stage " + clock(total - (run.splits.last ?? 0))).font(.caption)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .background {
                    Circle().stroke(run.stage.color.opacity(0.15), lineWidth: 5)
                    Circle().trim(from: 0, to: total.truncatingRemainder(dividingBy: 60) / 60)
                        .stroke(run.stage.color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            #endif
            sessionAction(run.start == nil ? "Resume" : "Pause",
                          symbol: run.start == nil ? "play.fill" : "pause.fill") {
                local(run.start == nil ? .resume : .pause, run: run)
            }
            let stages = run.stageCount(defaultRounds: rounds)
            if run.splits.count + 1 < stages {
                sessionAction("Next stage", symbol: "forward.end.fill") {
                    local(.nextStage, run: run)
                }.disabled(run.start == nil)
            }
            Label("Stage \(run.splits.count + 1) of \(stages)", systemImage: "chart.bar.fill")
            HeartReading(run: run, reading: reading)
            temperatureField(run.mode)
            sessionAction("Finish and save", symbol: "checkmark.circle.fill") { local(.finish, run: run) }
        }
    }
}

#if os(iOS)
struct Community: Codable, Equatable {
    struct Post: Codable, Identifiable, Equatable {
        var id = UUID()
        var author: String?
        var mode: Mode
        var duration: TimeInterval
        var caption: String
        var visibility: String?
        var photo: Data?
        var likes = 0
        var liked = false
        var comments: [String] = []
    }

    var username = "you"
    var bio = ""
    var avatar: Data?
    var following: Set<String> = []
    var posts = [
        Post(author: "maya", mode: .sauna, duration: 900, caption: "A quiet start to Sunday.", likes: 8),
        Post(author: "eli", mode: .ice, duration: 90, caption: "First dip with the swim club.", likes: 5),
        Post(author: "maya", mode: .contrast, duration: 1200, caption: "Two rounds after a long hike.", likes: 12)
    ]

    static func read(_ account: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: "community.v1." + account),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }

    func save(_ account: String) {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "community.v1." + account)
        }
    }

    var picture: some View {
        Group {
            if let avatar, let image = UIImage(data: avatar) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.orange)
            }
        }.frame(width: 64, height: 64).clipShape(Circle())
    }
}

extension Dashboard {
    var home: some View {
        NavigationStack {
            List {
                Section("This week") {
                    let week = Calendar.current.dateInterval(of: .weekOfYear, for: .now)
                    let recent = journal.history.filter { week?.contains($0.date) == true }
                    Text("\(Int(recent.reduce(0) { $0 + $1.saved } / 60)) min")
                        .font(.largeTitle.bold()).foregroundStyle(.orange)
                    ProgressView(value: Double(min(goal, recent.count)), total: Double(goal)) {
                        Text("\(recent.count) of \(goal) sessions")
                    }
                    Button { tab = .start } label: {
                        Label(startLabel, systemImage: "play.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                }
                Section("Recent sessions") { historyRows(Array(journal.history.prefix(3))) }
                Button("See all history") { tab = .insights }
            }.navigationTitle("SaunaWise")
            .toolbar { dashboardToolbar }
        }
    }

    var startLabel: String {
        if let run = journal.current { return "Return to " + run.mode.rawValue }
        if journal.handoff != nil { return "Check Watch timer" }
        if recap != nil { return "View recap" }
        return onboarded ? "Start a session" : "Set up your first session"
    }

    @ViewBuilder func historyRows(_ records: [Session]) -> some View {
        if records.isEmpty { Text("No saved sessions yet").foregroundStyle(.secondary) }
        ForEach(records) { item in
            Button { detail = item } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Label(item.mode.rawValue, systemImage: item.mode.icon).foregroundStyle(item.mode.color)
                        Text(item.date.formatted()).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(clock(item.saved)).monospacedDigit().foregroundStyle(.primary)
                }
            }
        }
    }

    var insights: some View {
        NavigationStack {
            List {
                Section("All time · \(journal.history.count) sessions") {
                    ForEach(Mode.allCases, id: \.self) { option in
                        let records = journal.history.filter { $0.mode == option }
                        let seconds = records.reduce(0) { $0 + $1.saved }
                        LabeledContent {
                            Text("\(records.count) · \(Int(seconds / 60)) min")
                        } label: {
                            Label(option.rawValue, systemImage: option.icon).foregroundStyle(option.color)
                        }
                    }
                }
                HealthPanel(unit: unit).id(unit)
                Section { ZoneSettingsLink() }
                Section("History") { historyRows(journal.history) }
            }.navigationTitle("Insights")
            .toolbar { dashboardToolbar }
        }
    }

    func sharing(_ item: Session) -> some View {
        let posted = community.posts.contains { $0.id == item.id }
        let text = "SaunaWise · " + item.mode.rawValue + " · " + clock(item.saved)
        return Section("Share mode and duration") {
            ShareLink(item: text) { Label("Share recap…", systemImage: "square.and.arrow.up") }
            Button(posted ? "View post" : "Share workout") {
                if posted { detail = nil; recap = nil; tab = .feed }
                else { composePost = item }
            }
            .sheet(item: $composePost) { session in
                WorkoutComposer(item: session) { caption, visibility, photo in
                    community.posts.insert(.init(id: session.id, mode: session.mode, duration: session.saved,
                        caption: caption, visibility: visibility, photo: photo), at: 0)
                    composePost = nil
                    detail = nil
                    recap = nil
                    tab = .feed
                }
            }
        }
    }

    var feed: some View {
        NavigationStack {
            List {
                Text("Sample feed · Posts and interactions stay on this device.")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach($community.posts) { $post in
                    Section {
                        HStack {
                            if post.author == nil { community.picture }
                            Text("@" + (post.author ?? community.username)).bold()
                            Spacer()
                            if let author = post.author {
                                let followed = community.following.contains(author)
                                Button(followed ? "Following" : "Follow") {
                                    if followed { community.following.remove(author) }
                                    else { community.following.insert(author) }
                                }.buttonStyle(.bordered)
                            }
                        }
                        Label(post.mode.rawValue + " · " + clock(post.duration), systemImage: post.mode.icon)
                            .font(.title3.bold()).foregroundStyle(post.mode.color)
                        if let photo = post.photo, let image = UIImage(data: photo) {
                            Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        if let visibility = post.visibility {
                            Text(visibility == "public" ? "Public preview" : "Followers preview").font(.caption)
                        }
                        Text(post.caption)
                        PostReplies(post: $post)
                        if post.author == nil {
                            Button("Delete post", role: .destructive) {
                                let id = post.id
                                community.posts.removeAll { $0.id == id }
                            }
                        }
                    }
                }
            }.navigationTitle("Feed")
            .toolbar { dashboardToolbar }
        }
    }

    private var notifications: some View {
        NavigationStack {
            List {
                if let recent = journal.history.first {
                    Label("Saved " + recent.mode.rawValue + " · " + clock(recent.saved), systemImage: "checkmark.circle")
                }
                Text("Posts shared locally · \(community.posts.filter { $0.author == nil }.count)")
                Text("Following · \(community.following.count)")
            }.navigationTitle("Notifications")
                .toolbar { Button("Done") { notificationsOpen = false } }
        }.presentationDetents([.medium, .large])
    }

    var profile: some View {
        NavigationStack {
            List {
                Section(account.isEmpty ? "Guest · Local profile" : "Local profile") {
                    HStack {
                        community.picture
                        VStack(alignment: .leading) {
                            Text("@" + community.username).font(.headline)
                            Text("\(community.following.count) following").foregroundStyle(.secondary)
                        }
                    }
                    if !community.bio.isEmpty { Text(community.bio) }
                    Button("Edit profile") { editing = true }
                        .sheet(isPresented: $editing) {
                            NavigationStack {
                                ProfileEditor(community: $community)
                                    .toolbar { ToolbarItem(placement: .cancellationAction) {
                                        Button("Cancel") { editing = false }
                                    } }
                            }
                        }
                    Button("Settings") { configuring = true }
                    .sheet(isPresented: $configuring) {
                        NavigationStack {
                        Form {
                            Picker("Temperature", selection: $unit) {
                                if unit.isEmpty { Text("Choose").tag("") }
                                Text("°F").tag("F")
                                Text("°C").tag("C")
                            }.disabled(!temperature.isEmpty)
                            Picker("Favorite", selection: $favorite) {
                                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                            }
                            Stepper("Weekly goal · \(goal) sessions", value: $goal, in: 1...30)
                            Stepper("Contrast · \(rounds) rounds", value: $rounds, in: 1...5)
                                .disabled(journal.current != nil)
                        }.navigationTitle("Settings")
                            .toolbar { Button("Done") { configuring = false } }
                        }
                    }
                }
                Button(account.isEmpty ? "Leave guest mode" : "Sign out", role: .destructive, action: logout)
            }.navigationTitle("Profile")
            .toolbar { Button("Done") { profileOpen = false } }
        }
    }
}

struct PostReplies: View {
    @Binding var post: Community.Post
    @State private var draft = ""
    private var comment: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Button { post.liked.toggle() } label: {
            Label("\(post.likes + (post.liked ? 1 : 0)) likes", systemImage: post.liked ? "heart.fill" : "heart")
        }
        ForEach(post.comments.indices, id: \.self) { index in
            Text("You · " + post.comments[index]).font(.subheadline)
        }
        HStack {
            TextField("Add a comment", text: $draft, axis: .vertical)
            Button("Post") {
                post.comments.append(comment)
                draft = ""
            }.buttonStyle(.borderless).disabled(comment.isEmpty)
        }
    }
}

struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var community: Community
    @State private var draft: Community
    @State private var photo: PhotosPickerItem?
    @State private var failed = false
    @State private var loading = false

    init(community: Binding<Community>) {
        _community = community
        _draft = State(initialValue: community.wrappedValue)
    }

    var body: some View {
        Form {
            Section {
                draft.picture
                PhotosPicker("Choose avatar", selection: $photo, matching: .images)
                if loading { ProgressView() }
                if failed { Text("Couldn’t load this photo. Try another image.") }
                if draft.avatar != nil {
                    Button("Remove avatar", role: .destructive) {
                        photo = nil
                        draft.avatar = nil
                        failed = false
                    }.disabled(loading)
                }
            }
            Section("Username") {
                TextField("Username", text: $draft.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("Use 1–24 letters, numbers or underscores.").font(.caption)
            }
            Section("Bio") { TextField("About you", text: $draft.bio, axis: .vertical) }
        }
        .navigationTitle("Edit profile")
        .toolbar {
            Button("Save") {
                community.username = draft.username
                community.bio = draft.bio
                community.avatar = draft.avatar
                dismiss()
            }.disabled(loading || draft.username.range(of: "^[a-zA-Z0-9_]{1,24}$", options: .regularExpression) == nil)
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
                  let jpeg = thumb.jpegData(compressionQuality: 0.8) else {
                failed = true
                return
            }
            draft.avatar = jpeg
        }
    }
}
#endif
