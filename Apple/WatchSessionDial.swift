import SwiftUI

private enum DialInk {
    static let white = Color(red: 0.91, green: 0.96, blue: 1)
    static let ice = Color(red: 0.51, green: 0.78, blue: 1)
    static let blue = Color(red: 0.32, green: 0.66, blue: 1)
}

/// The parent supplies the timeline date and a fresh reading (nil when expired).
struct WatchSessionDial: View {
    let run: Session
    let now: Date
    let bpm: Double?
    let cutoffs: ZoneCutoffs?
    let rounds: Int

    @Environment(\.isLuminanceReduced) private var dimmed

    private var paused: Bool { run.start == nil }
    private var stageNumber: Int { run.splits.count + 1 }
    private var stages: Int { run.stageCount(defaultRounds: rounds) }

    var body: some View {
        GeometryReader { proxy in
            // Size every complication from the same circular scale, including on square pages.
            let d = min(proxy.size.width * 0.88, proxy.size.height * 0.78)
            let total = run.elapsed(now)
            ZStack {
                Color.black
                MinuteScale(diameter: d, seconds: Int(total) % 60)
                    .opacity(dimmed ? 0.36 : 1)
                    .accessibilityHidden(true)
                elapsed(total, diameter: d)
                calendar(d)
                mode(d)
                stage(total - (run.splits.last ?? 0), diameter: d)
                DialPulse(bpm: paused ? nil : bpm, cutoffs: cutoffs, diameter: d)
                    .offset(x: d * 0.267, y: d * 0.378)
                    .privacySensitive()
                Image(systemName: "chevron.down")
                    .font(.system(size: d * 0.077, weight: .bold))
                    .foregroundStyle(DialInk.ice.opacity(0.84))
                    .offset(y: d * 0.568)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(DialInk.white)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .opacity(dimmed ? 0.76 : 1)
            .background(.black)
        }
    }

    private func elapsed(_ time: TimeInterval, diameter d: CGFloat) -> some View {
        ZStack {
            Text(verbatim: clock(time))
                .font(.system(size: d * 0.3, weight: .medium).monospacedDigit())
                .minimumScaleFactor(0.45)
                // Keep the digits tall on watchOS, where SF Compact has a
                // different natural width from the phone and desktop fonts.
                .frame(width: d * 0.69)
                .scaleEffect(x: 0.82, y: 1)
            if paused {
                Label("PAUSED", systemImage: "pause.fill")
                    .font(.system(size: d * 0.076, weight: .bold, design: .rounded))
                    .foregroundStyle(DialInk.ice)
                    .offset(y: -d * 0.194)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(paused ? "Session paused" : "Session elapsed")
        .accessibilityValue(spokenDuration(time))
        .accessibilitySortPriority(4)
    }

    private func spokenDuration(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds.rounded(.down)))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    private func calendar(_ d: CGFloat) -> some View {
        ZStack {
            Text(now, format: .dateTime.weekday(.abbreviated))
                .font(.system(size: d * 0.089, weight: .bold).width(.condensed))
                .frame(width: d * 0.235)
                .offset(y: -d * 0.636)
            HStack(spacing: d * 0.014) {
                Text(now, format: .dateTime.month(.abbreviated))
                    .foregroundStyle(DialInk.ice)
                Text(now, format: .dateTime.day(.twoDigits))
                    .foregroundStyle(.black)
                    .frame(width: d * 0.122, height: d * 0.082)
                    .background(DialInk.ice, in: RoundedRectangle(cornerRadius: d * 0.021))
            }
            .font(.system(size: d * 0.073, weight: .bold, design: .rounded))
            .frame(width: d * 0.33)
            .offset(y: -d * 0.554)
        }
        .textCase(.uppercase)
        .rotationEffect(.degrees(-35))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(now, format: .dateTime.weekday(.wide).month(.wide).day()))
    }

    private func mode(_ d: CGFloat) -> some View {
        ZStack {
            Image(systemName: run.mode.icon)
                .font(.system(size: d * 0.112, weight: .semibold))
                .offset(y: -d * 0.648)
                .accessibilityHidden(true)
            Text(run.mode == .steam ? "STEAM" : run.mode.rawValue.uppercased())
                .font(.system(size: d * 0.079, weight: .bold).width(.condensed))
                .foregroundStyle(DialInk.ice)
                .frame(width: d * 0.36)
                .offset(y: -d * 0.553)
        }
        .rotationEffect(.degrees(35))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(run.mode.rawValue)
        .accessibilitySortPriority(1)
    }

    private func stage(_ time: TimeInterval, diameter d: CGFloat) -> some View {
        let progress = stages > 1 ? "\(stageNumber)/\(stages) · " + clock(time) : "\(Int(max(0, time)))"
        return ZStack {
            Text(verbatim: progress)
                .font(.system(size: d * 0.081, weight: .bold).width(.condensed).monospacedDigit())
                .foregroundStyle(DialInk.ice)
                .frame(width: d * 0.375)
                .offset(y: d * 0.553)
            Text(stages > 1 ? run.stage.rawValue.uppercased() : "SECONDS")
                .font(.system(size: d * 0.086, weight: .bold).width(.condensed))
                .frame(width: d * 0.34)
                .offset(y: d * 0.636)
        }
        .rotationEffect(.degrees(35))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(run.stage.rawValue), stage \(stageNumber) of \(stages)")
        .accessibilityValue(spokenDuration(time))
        .accessibilitySortPriority(3)
    }
}

private struct MinuteScale: View {
    let diameter: CGFloat
    let seconds: Int

    // Reuse the same bearings for the two scales. Draw each ink in a single pass.
    private static let bearings = (0..<120).map { index in
        let angle = CGFloat(index) * .pi / 60
        return CGPoint(x: sin(angle), y: -cos(angle))
    }

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: diameter, y: diameter)
            var minor = Path(), major = Path(), remaining = Path(), elapsed = Path()
            for (index, bearing) in Self.bearings.enumerated() {
                func mark(_ path: inout Path, from: CGFloat, to: CGFloat) {
                    path.move(to: CGPoint(x: bearing.x * from, y: bearing.y * from))
                    path.addLine(to: CGPoint(x: bearing.x * to, y: bearing.y * to))
                }
                if index.isMultiple(of: 5) {
                    mark(&major, from: 0.456, to: 0.498)
                } else {
                    mark(&minor, from: 0.464, to: 0.498)
                }
                if index.isMultiple(of: 2) {
                    let inner: CGFloat = index.isMultiple(of: 10) ? 0.32 : 0.334
                    if index / 2 < seconds {
                        mark(&elapsed, from: inner, to: 0.36)
                    } else {
                        mark(&remaining, from: inner, to: 0.36)
                    }
                }
            }
            func stroke(_ path: Path, width: CGFloat, opacity: Double) {
                context.stroke(path, with: .color(DialInk.ice.opacity(opacity)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            stroke(minor, width: 0.006, opacity: 0.61)
            stroke(major, width: 0.008, opacity: 0.94)
            stroke(remaining, width: 0.011, opacity: 0.27)
            stroke(elapsed, width: 0.012, opacity: 1)
            for radius: CGFloat in [0.444, 0.379] {
                let bounds = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
                stroke(Path(ellipseIn: bounds), width: 0.005, opacity: 0.54)
            }
            var index = Path()
            index.move(to: CGPoint(x: -0.022, y: -0.565))
            index.addLine(to: CGPoint(x: 0.022, y: -0.565))
            index.addLine(to: CGPoint(x: 0, y: -0.526))
            index.closeSubpath()
            context.fill(index, with: .color(DialInk.blue))
        }
    }
}

private struct DialPulse: View {
    let bpm: Double?
    let cutoffs: ZoneCutoffs?
    let diameter: CGFloat

    @Environment(\.redactionReasons) private var redaction

    private var reading: Double? {
        guard !redaction.contains(.privacy), let bpm, bpm.isFinite, bpm > 0 else { return nil }
        return bpm
    }

    var body: some View {
        let d = diameter
        let zone = reading.flatMap { value in cutoffs.flatMap { Zone(value, cutoffs: $0) } }
        let value = reading.map { PulseReading.dialValue($0, cutoffs: cutoffs).formatted() }
        ZStack {
            Circle().fill(.black).frame(width: d * 0.443, height: d * 0.443)
            Circle().trim(from: 0, to: 250.0 / 360)
                .stroke(DialInk.blue.opacity(value == nil ? 0.52 : 1),
                        style: StrokeStyle(lineWidth: d * 0.035, lineCap: .round))
                .frame(width: d * 0.36, height: d * 0.36)
                .rotationEffect(.degrees(145))
            if let fraction = zone?.fraction {
                Circle().fill(DialInk.white)
                    .overlay(Circle().stroke(.black, lineWidth: d * 0.012))
                    .frame(width: d * 0.052, height: d * 0.052)
                    .offset(x: d * 0.18)
                    .rotationEffect(.degrees(145 + 250 * fraction))
            }
            HStack(spacing: d * 0.012) {
                Image(systemName: "heart.fill").accessibilityHidden(true)
                if zone != nil { Text("BPM") }
            }
            .font(.system(size: d * (zone == nil ? 0.083 : 0.067), weight: .bold).width(.condensed))
            .foregroundStyle(DialInk.ice)
            .offset(y: -d * 0.095)
            Text(verbatim: value ?? "—")
                .font(.system(size: d * 0.156, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.45)
                .frame(width: d * 0.28)
                .offset(y: d * 0.015)
            Group {
                if let zone {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: zone.bounds).fixedSize()
                        Text(verbatim: "Z\(zone.number)")
                    }
                } else {
                    Text("BPM")
                }
            }
            .font(.system(size: d * 0.077, weight: .bold).width(.condensed))
            .foregroundStyle(DialInk.ice)
            .frame(width: d * 0.32)
            .offset(y: d * 0.156)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate")
        .accessibilityValue(value.map { "\($0) beats per minute" + (zone?.spoken ?? "") } ?? "Unavailable")
        .accessibilitySortPriority(2)
    }

    // A one-sided zone has no proportional position. Never invent the missing endpoint.
    private struct Zone {
        let number: Int
        let bounds: String
        let fraction: Double?
        let spoken: String

        init?(_ value: Double, cutoffs: ZoneCutoffs) {
            guard let i = cutoffs.zones.zoneIndex(for: value) else { return nil }
            number = i + 1
            spoken = ", zone \(number), \(cutoffs.range(for: i))"
            let fields = cutoffs.fields
            if i == 0 {
                bounds = "<\(fields[0])"
                fraction = nil
            } else if i == fields.count {
                bounds = "≥\(fields[i - 1])"
                fraction = nil
            } else {
                bounds = "\(fields[i - 1])–<\(fields[i])"
                let limits = cutoffs.zones.boundaries
                fraction = (value - limits[i - 1]) / (limits[i] - limits[i - 1])
            }
        }
    }
}
