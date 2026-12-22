import SwiftUI

struct DialInk {
    let white, glow, scale, stroke: Color

    static let warm = DialInk(
        white: Color(red: 1, green: 0.97, blue: 0.94),
        glow: Color(red: 1, green: 136 / 255, blue: 78 / 255),
        scale: Color(red: 1, green: 121 / 255, blue: 67 / 255),
        stroke: Color(red: 1, green: 114 / 255, blue: 61 / 255)
    )

    private static let iceStroke = Color(red: 126 / 255, green: 200 / 255, blue: 240 / 255)
    static let ice = DialInk(
        white: Color(red: 0.94, green: 0.98, blue: 1),
        glow: Color(red: 159 / 255, green: 220 / 255, blue: 1),
        scale: iceStroke,
        stroke: iceStroke
    )
}

extension Session {
    var dialInk: DialInk { stage == .ice ? .ice : .warm }
}

/// The parent supplies the timeline date and a fresh reading (nil when expired).
struct WatchSessionDial: View {
    let run: Session
    let now: Date
    let bpm: Double?
    let cutoffs: ZoneCutoffs?
    let rounds: Int
    let animate: Bool

    @Environment(\.isLuminanceReduced) private var dimmed

    private var ink: DialInk { run.dialInk }
    private var paused: Bool { run.start == nil }
    private var stageNumber: Int { run.splits.count + 1 }
    private var stages: Int { run.stageCount(defaultRounds: rounds) }

    var body: some View {
        GeometryReader { proxy in
            // Size every complication from the same circular scale, including on square pages.
            let d = min(proxy.size.width * 0.88, proxy.size.height * 0.78)
            let total = run.elapsed(now)
            let moving = animate && !dimmed && !paused
            ZStack {
                Color.black
                MinuteScale(diameter: d, seconds: Int(total) % 60, ink: ink)
                    .opacity(dimmed ? 0.36 : 1)
                    .accessibilityHidden(true)
                elapsed(total, diameter: d)
                DialLogo(size: d * 0.155, animate: moving, ink: ink)
                    .offset(y: d * 0.207)
                    .accessibilityHidden(true)
                calendar(d)
                mode(d)
                stage(total - (run.splits.last ?? 0), diameter: d)
                DialPulse(bpm: paused ? nil : bpm, cutoffs: cutoffs, diameter: d, animate: moving, ink: ink)
                    .offset(x: d * 0.267, y: d * 0.378)
                    .privacySensitive()
                Image(systemName: "chevron.down")
                    .font(.system(size: d * 0.077, weight: .bold))
                    .foregroundStyle(ink.glow.opacity(0.84))
                    .offset(y: d * 0.568)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .bottomTrailing) {
                DialTemperature(temperature: run.recordedTemperature, diameter: d)
                    .foregroundStyle(ink.glow)
                    .padding(.trailing, d * 0.15)
                    .offset(y: d * 0.01)
                    .privacySensitive()
            }
            .foregroundStyle(ink.white)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .opacity(dimmed ? 0.76 : 1)
            .background(.black)
        }
    }

    private func elapsed(_ time: TimeInterval, diameter d: CGFloat) -> some View {
        ZStack {
            SevenSegmentTime(text: clock(time))
                .frame(width: d * 0.55, height: d * 0.19)
            if paused {
                Label("PAUSED", systemImage: "pause.fill")
                    .font(.system(size: d * 0.076, weight: .bold, design: .rounded))
                    .foregroundStyle(ink.glow)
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
                    .foregroundStyle(ink.glow)
                Text(now, format: .dateTime.day(.twoDigits))
                    .foregroundStyle(.black)
                    .frame(width: d * 0.122, height: d * 0.082)
                    .background(ink.glow, in: RoundedRectangle(cornerRadius: d * 0.021))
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
                .foregroundStyle(ink.glow)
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
                .foregroundStyle(ink.glow)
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

private struct SevenSegmentTime: Shape {
    let text: String

    // Each 36 × 64 digit uses the same beveled bar, rotated for the sides.
    private static let glyphs: [Character: Path] = {
        var bar = Path()
        bar.addLines([
            CGPoint(x: -13, y: 0), CGPoint(x: -9, y: -4), CGPoint(x: 9, y: -4),
            CGPoint(x: 13, y: 0), CGPoint(x: 9, y: 4), CGPoint(x: -9, y: 4)
        ])
        bar.closeSubpath()
        let side = bar.applying(CGAffineTransform(rotationAngle: .pi / 2))
        let top = bar.offsetBy(dx: 18, dy: 4)
        let middle = bar.offsetBy(dx: 18, dy: 32)
        let bottom = bar.offsetBy(dx: 18, dy: 60)
        let upperLeft = side.offsetBy(dx: 4, dy: 18)
        let upperRight = side.offsetBy(dx: 32, dy: 18)
        let lowerLeft = side.offsetBy(dx: 4, dy: 46)
        let lowerRight = side.offsetBy(dx: 32, dy: 46)

        // Extend exposed ends to the same height as digits with top and bottom bars.
        let tall = side.applying(CGAffineTransform(scaleX: 1, y: 15.0 / 13))
        let foot = tall.offsetBy(dx: 32, dy: 48)
        let dot = Path(roundedRect: CGRect(x: 0, y: 14, width: 9, height: 9), cornerRadius: 2)
        return [
            "0": [top, upperLeft, upperRight, lowerLeft, lowerRight, bottom],
            "1": [tall.offsetBy(dx: 18, dy: 16), tall.offsetBy(dx: 18, dy: 48)],
            "2": [top, upperRight, middle, lowerLeft, bottom],
            "3": [top, upperRight, middle, lowerRight, bottom],
            "4": [tall.offsetBy(dx: 4, dy: 16), tall.offsetBy(dx: 32, dy: 16), middle, foot],
            "5": [top, upperLeft, middle, lowerRight, bottom],
            "6": [top, upperLeft, middle, lowerLeft, lowerRight, bottom],
            "7": [top, upperRight, foot],
            "8": [top, upperLeft, upperRight, middle, lowerLeft, lowerRight, bottom],
            "9": [top, upperLeft, upperRight, middle, lowerRight, bottom],
            ":": [dot, dot.offsetBy(dx: 0, dy: 27)]
        ].mapValues { segments in
            Path { path in
                for segment in segments { path.addPath(segment) }
            }
        }
    }()

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let spacing: CGFloat = 7
        var x: CGFloat = 0
        for character in text {
            guard let glyph = Self.glyphs[character] else { continue }
            path.addPath(glyph, transform: CGAffineTransform(translationX: x, y: 0))
            x += (character == ":" ? 9 : 36) + spacing
        }
        // Keep the colon fixed as seconds tick and fit extra minutes past 99:59.
        let width = x - spacing
        let scale = min(rect.width / width, rect.height / 64)
        let origin = CGAffineTransform(translationX: rect.midX - width * scale / 2, y: rect.midY - 32 * scale)
        return path.applying(origin.scaledBy(x: scale, y: scale))
    }
}

private struct DialLogo: View {
    let size: CGFloat
    let animate: Bool
    let ink: DialInk

    // The three steam strokes from the SaunaWise splash mark, in its 100×100 view box.
    private static let steam = Path { path in
        path.move(to: CGPoint(x: 28, y: 72))
        path.addCurve(to: CGPoint(x: 29, y: 29), control1: CGPoint(x: 45, y: 50), control2: CGPoint(x: 14, y: 52))
        path.move(to: CGPoint(x: 50, y: 82))
        path.addCurve(to: CGPoint(x: 51, y: 18), control1: CGPoint(x: 74, y: 49), control2: CGPoint(x: 27, y: 51))
        path.move(to: CGPoint(x: 72, y: 72))
        path.addCurve(to: CGPoint(x: 73, y: 29), control1: CGPoint(x: 89, y: 50), control2: CGPoint(x: 58, y: 52))
    }

    var body: some View {
        Self.steam.applying(CGAffineTransform(scaleX: size / 100, y: size / 100))
            .stroke(LinearGradient(colors: [ink.glow, ink.stroke], startPoint: .top, endPoint: .bottom),
                    style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
            .frame(width: size, height: size)
            .background {
                if animate {
                    TimelineView(.animation(minimumInterval: 1 / 24)) { context in
                        let cycle = context.date.timeIntervalSinceReferenceDate / 1.6
                        ZStack {
                            ForEach(0..<2) { index in
                                let phase = (cycle + Double(index) / 2).truncatingRemainder(dividingBy: 1)
                                Circle()
                                    .stroke(ink.glow, lineWidth: size * 0.035)
                                    .scaleEffect(0.78 + 0.6 * phase)
                                    .opacity(0.75 * min(1, phase * 8) * (1 - phase))
                            }
                        }
                    }
                }
            }
    }
}

private struct DialTemperature: View {
    let temperature: String?
    let diameter: CGFloat

    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        let value = redaction.contains(.privacy) ? nil : temperature
        Text(verbatim: value ?? "—°")
            .font(.system(size: max(9, diameter * 0.065), weight: .semibold).monospacedDigit())
            .frame(width: diameter * 0.26, alignment: .trailing)
            .accessibilityLabel("Session temperature")
            .accessibilityValue(value ?? "Unavailable")
    }
}

private struct MinuteScale: View {
    let diameter: CGFloat
    let seconds: Int
    let ink: DialInk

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
                context.stroke(path, with: .color(ink.scale.opacity(opacity)),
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
            context.fill(index, with: .color(ink.stroke))
        }
    }
}

private struct DialPulse: View {
    let bpm: Double?
    let cutoffs: ZoneCutoffs?
    let diameter: CGFloat
    let animate: Bool
    let ink: DialInk

    @Environment(\.redactionReasons) private var redaction

    private var reading: Double? {
        guard !redaction.contains(.privacy), let bpm, bpm.isFinite, bpm > 0 else { return nil }
        return bpm
    }

    var body: some View {
        let d = diameter
        let zone = reading.flatMap { value in cutoffs.flatMap { Zone(value, cutoffs: $0) } }
        let value = reading.map { PulseReading.dialLabel($0, cutoffs: cutoffs) }
        ZStack {
            Circle().fill(.black).frame(width: d * 0.443, height: d * 0.443)
            Circle().trim(from: 0, to: 250.0 / 360)
                .stroke(ink.stroke.opacity(value == nil ? 0.52 : 1),
                        style: StrokeStyle(lineWidth: d * 0.035, lineCap: .round))
                .frame(width: d * 0.36, height: d * 0.36)
                .rotationEffect(.degrees(145))
            if let fraction = zone?.fraction {
                Circle().fill(ink.white)
                    .overlay(Circle().stroke(.black, lineWidth: d * 0.012))
                    .frame(width: d * 0.052, height: d * 0.052)
                    .offset(x: d * 0.18)
                    .rotationEffect(.degrees(145 + 250 * fraction))
            }
            HStack(spacing: d * 0.012) {
                let heart = Image(systemName: "heart.fill")
                    .foregroundStyle(DialInk.warm.glow)
                    .accessibilityHidden(true)
                if animate {
                    heart.keyframeAnimator(initialValue: 1.0) { icon, scale in
                        icon.scaleEffect(scale)
                    } keyframes: { _ in
                        CubicKeyframe(1.17, duration: 0.12)
                        CubicKeyframe(1.0, duration: 0.13)
                        CubicKeyframe(1.09, duration: 0.10)
                        CubicKeyframe(1.0, duration: 0.16)
                        LinearKeyframe(1.0, duration: 0.55)
                    }
                } else {
                    heart
                }
                if zone != nil { Text("BPM") }
            }
            // Leave room inside the arc for the larger beat when the heart shares the row.
            .font(.system(size: d * (zone == nil ? 0.083 : 0.06), weight: .bold).width(.condensed))
            .foregroundStyle(ink.glow)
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
            .foregroundStyle(ink.glow)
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
