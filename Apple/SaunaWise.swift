import SwiftUI

@main struct SaunaWise: App {
    var body: some Scene {
        WindowGroup { Dashboard().preferredColorScheme(.dark) }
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
    static func read() -> Journal {
        guard let data = UserDefaults.standard.data(forKey: key),
              let journal = try? JSONDecoder().decode(Journal.self, from: data) else { return Journal() }
        return journal
    }
}

struct Dashboard: View {
    @AppStorage("unit") private var unit = ""
    @State private var journal = Journal.read()
    @State private var mode = Mode.sauna
    @State private var manual = false
    @State private var minutes = 10
    @State private var temperature = ""
    @AppStorage("rounds") private var rounds = 2

    func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(journal), forKey: Journal.key)
    }

    func finish(_ session: Session) {
        var record = session
        record.saved = record.elapsed(Date())
        record.start = nil
        if record.mode == .contrast && !manual { record.splits.append(record.saved) }
        if !temperature.isEmpty && record.mode != .contrast { record.temperature = temperature + "°" + unit }
        journal.history.insert(record, at: 0)
        journal.current = nil
        temperature = ""
        manual = false
        persist()
    }

    var body: some View {
        NavigationStack {
            List {
                if unit.isEmpty {
                    Section("Choose temperature units") {
                        Button("Fahrenheit °F") { unit = "F" }
                        Button("Celsius °C") { unit = "C" }
                    }
                } else {
                    if let run = journal.current {
                        controls(run)
                    } else {
                        Section("Start a session") {
                            ForEach(Mode.allCases, id: \.self) { option in
                                Button {
                                    mode = option
                                    temperature = ""
                                } label: {
                                    HStack {
                                        Label(option.rawValue, systemImage: option.icon)
                                        Spacer()
                                        if option == mode { Image(systemName: "checkmark.circle.fill") }
                                    }.foregroundStyle(option.color)
                                }
                            }
                        }
                        Section {
                            Text("Leave devices outside steam rooms and high heat. Never wear SE in a sauna. Ultra sauna limit is 55°C (130°F).")
                                .font(.caption).foregroundStyle(.secondary)
                            Toggle("Log manually", isOn: $manual)
                            if manual {
                                Stepper("\(minutes) min", value: $minutes, in: 1...240)
                                temperatureField(mode)
                                Button("Save session") { finish(Session(mode: mode, saved: Double(minutes * 60))) }
                            } else {
                                if mode == .contrast { Stepper("\(rounds) rounds", value: $rounds, in: 1...5) }
                                Button("Start " + mode.rawValue) {
                                    journal.current = Session(mode: mode, start: Date())
                                    persist()
                                }.tint(mode.color)
                            }
                        }
                    }
                    Section("This week") {
                        let interval = Calendar.current.dateInterval(of: .weekOfYear, for: Date())
                        let recent = journal.history.filter { interval?.contains($0.date) == true }
                        let seconds = recent.reduce(0) { $0 + $1.saved }
                        VStack(alignment: .leading) {
                            Text("\(Int(seconds / 60)) min").font(.title.bold()).foregroundStyle(.orange)
                            Text("Sessions · \(recent.count)").font(.caption)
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
                    HealthPanel().id(unit)
                    Picker("Temperature", selection: $unit) {
                        Text("°F").tag("F")
                        Text("°C").tag("C")
                    }.disabled(!temperature.isEmpty)
                }
            }.navigationTitle("SaunaWise")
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
                journal.current?.saved = run.elapsed(Date())
                journal.current?.start = run.start == nil ? Date() : nil
                persist()
            }
            if run.mode == .contrast && run.splits.count + 1 < rounds * 2 {
                Button("Next stage") {
                    journal.current?.splits.append(run.elapsed(Date()))
                    persist()
                }
            }
            temperatureField(run.mode)
            Button("Finish and save") { finish(run) }
        }
    }
}
