import SwiftUI

@main struct SaunaWise: App {
    var body: some Scene {
        WindowGroup { Welcome() }
    }
}

enum Mode: String, Codable, CaseIterable {
    case sauna = "Sauna", steam = "Steam room", ice = "Ice bath", contrast = "Contrast"
    var color: Color {
        switch self {
        case .sauna: .orange
        case .steam: .purple
        case .ice: .cyan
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

struct Session: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var mode: Mode
    var start: Date?
    var saved: TimeInterval = 0
    var splits: [TimeInterval] = []
    var intervals: [DateInterval]?
    mutating func pause(at now: Date) {
        guard let start else { return }
        saved = elapsed(now)
        if now > start { intervals = (intervals ?? []) + [DateInterval(start: start, end: now)] }
        self.start = nil
    }
    var temperature = ""
    var stage: Mode { mode == .contrast ? (splits.count.isMultiple(of: 2) ? .sauna : .ice) : mode }
    func elapsed(_ now: Date) -> TimeInterval {
        saved + (start.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }
}

struct Journal: Codable {
    var current: Session?
    var history: [Session] = []
    static let key = "journal.v1"
    static func read(_ account: String) -> Journal {
        guard let data = UserDefaults.standard.data(forKey: key + account),
              let journal = try? JSONDecoder().decode(Journal.self, from: data) else { return Journal() }
        return journal
    }
}

struct Dashboard: View {
    let account: String
    let logout: () -> Void
    @AppStorage private var unit: String
    @AppStorage private var favorite: String
    @AppStorage private var goal: Int
    @AppStorage private var onboarded: Bool
    @State private var journal: Journal
    @State private var recap: Session?

    init(account: String, logout: @escaping () -> Void) {
        self.account = account
        self.logout = logout
        _journal = State(initialValue: Journal.read(account))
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
    @State private var manual = false
    @State private var minutes = 10
    @State private var temperature = ""
    @AppStorage("rounds") private var rounds = 2

    func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(journal), forKey: Journal.key + account)
    }

    func finish(_ session: Session) {
        var record = session
        record.pause(at: Date())
        if record.mode == .contrast && !manual { record.splits.append(record.saved) }
        if !temperature.isEmpty && record.mode != .contrast { record.temperature = temperature + "°" + unit }
        journal.history.insert(record, at: 0)
        journal.current = nil
        recap = record
        temperature = ""
        manual = false
        setup = false
        persist()
    }

    var body: some View {
        NavigationStack {
            List {
                if let recap {
                    Recap(record: recap, history: journal.history) { self.recap = nil }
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
                        Stepper("Weekly goal · \(goal) sessions", value: $goal, in: 1...30)
                        Button("Save preferences") { onboarded = true }.disabled(unit.isEmpty)
                    }
                } else {
                    if let run = journal.current {
                        controls(run)
                    } else if setup {
                        Section {
                            Button { setup = false } label: {
                                Label("All sessions", systemImage: "chevron.left")
                            }
                            if manual {
                                Stepper("\(minutes) min", value: $minutes, in: 1...240)
                                temperatureField(mode)
                                Button("Save session") { finish(Session(mode: mode, saved: Double(minutes * 60))) }
                                Button("Back to timer") { manual = false; temperature = "" }
                            } else {
                                if mode == .contrast {
                                    Stepper("\(rounds) rounds", value: $rounds, in: 1...5)
                                    Text("Switch from sauna to ice bath with Next stage.").font(.caption)
                                }
                                Button { warning = true } label: {
                                    Label("Start timer", systemImage: "play.fill")
                                        .frame(maxWidth: .infinity)
                                }.buttonStyle(.borderedProminent).tint(mode.color).foregroundStyle(.black)
                                Button("Log manually") { manual = true }
                            }
                        }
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
                    if !setup && journal.current == nil {
                        Section("This week") {
                            let interval = Calendar.current.dateInterval(of: .weekOfYear, for: Date())
                            let recent = journal.history.filter { interval?.contains($0.date) == true }
                            let seconds = recent.reduce(0) { $0 + $1.saved }
                            VStack(alignment: .leading) {
                                Text("\(Int(seconds / 60)) min").font(.title.bold()).foregroundStyle(.orange)
                                Text("Weekly goal · \(recent.count) / \(goal) sessions").font(.caption)
                            }
                        }
                        Section("History") {
                            if journal.history.isEmpty { Text("No saved sessions yet").foregroundStyle(.secondary) }
                            ForEach(journal.history) { item in
                                VStack(alignment: .leading) {
                                    Text(item.mode.rawValue + " · " + clock(item.saved)).foregroundStyle(item.mode.color)
                                    Text(item.date.formatted() + " " + item.temperature).font(.caption)
                                    ForEach(item.splits.indices, id: \.self) { i in
                                        let duration = item.splits[i] - (i == 0 ? 0 : item.splits[i - 1])
                                        Text((i.isMultiple(of: 2) ? "Sauna " : "Ice bath ") + clock(duration)).font(.caption)
                                    }
                                }
                            }
                        }
                        HealthPanel(unit: unit).id(unit)
                        Button("Edit preferences") { onboarded = false }
                        #if os(iOS)
                        Button("Sign out", action: logout)
                        #endif
                        Picker("Temperature", selection: $unit) {
                            Text("°F").tag("F")
                            Text("°C").tag("C")
                        }.disabled(!temperature.isEmpty)
                    }
                }
            }
            .navigationTitle(journal.current?.mode.rawValue ?? (setup ? mode.rawValue : "SaunaWise"))
            .alert("Leave your phone outside", isPresented: $warning) {
                Button("Cancel", role: .cancel) {}
                Button("I understand, start timer") {
                    journal.current = Session(mode: mode, start: Date())
                    setup = false
                    persist()
                }
            } message: {
                Text("Only bring a wearable if its manufacturer permits these conditions. " + mode.guidance + " This timer runs on this device only.")
            }
        }
    }

    @ViewBuilder func temperatureField(_ selected: Mode) -> some View {
        if selected != .contrast {
            TextField("Temperature °" + unit + " (optional)", text: $temperature)
        }
    }

    @ViewBuilder func controls(_ run: Session) -> some View {
        Section(run.stage.rawValue) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let total = run.elapsed(context.date)
                VStack {
                    Text(clock(total)).font(.largeTitle.bold().monospacedDigit()).foregroundStyle(run.stage.color)
                    if run.mode == .contrast {
                        Text("Stage " + clock(total - (run.splits.last ?? 0))).font(.caption)
                    }
                }
                .frame(maxWidth: .infinity)
                #if os(iOS)
                .frame(height: 210)
                #else
                .frame(height: 134)
                #endif
                .background {
                    Circle().stroke(run.stage.color.opacity(0.15), lineWidth: 5)
                    Circle().trim(from: 0, to: total.truncatingRemainder(dividingBy: 60) / 60)
                        .stroke(run.stage.color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            Button(run.start == nil ? "Resume" : "Pause") {
                if run.start == nil { journal.current?.start = Date() }
                else { journal.current?.pause(at: Date()) }
                persist()
            }
            if run.mode == .contrast && run.splits.count + 1 < rounds * 2 {
                Button("Next stage") {
                    journal.current?.splits.append(run.elapsed(Date()))
                    persist()
                }
            }
            Label("Stage \(run.splits.count + 1) of \(run.mode == .contrast ? rounds * 2 : 1)", systemImage: "chart.bar.fill")
            HeartReading(run: run)
            temperatureField(run.mode)
            Button("Finish and save") { finish(run) }
        }
    }
}
