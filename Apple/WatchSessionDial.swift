import SwiftUI

struct DialInk {
    let white, glow, scale, stroke: Color

    #if os(watchOS)
    private static let orange = Color(red: 1, green: 91 / 255, blue: 48 / 255)
    private static let iceBlue = Color(red: 159 / 255, green: 220 / 255, blue: 1)
    static let warm = DialInk(white: .white, glow: Color(red: 1, green: 121 / 255, blue: 71 / 255),
                              scale: orange, stroke: orange)
    static let ice = DialInk(white: .white, glow: iceBlue, scale: iceBlue, stroke: iceBlue)
    #else
    // The iPhone also uses these inks for its mode colors.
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
    #endif
}

#if os(watchOS)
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
            // Keep the dial clear of the system clock and the vertical page indicators.
            let side = min(proxy.size.width, proxy.size.height)
            let total = run.elapsed(now)
            let moving = animate && !dimmed && !paused
            VStack(spacing: 0) {
                ZStack {
                    MinuteScale(seconds: Int(max(0, total)) % 60, ink: ink)
                        .opacity(dimmed ? 0.36 : 1)
                        .accessibilityHidden(true)
                    mode(side)
                        .offset(y: -side * 0.16)
                    SevenSegmentTime(text: clock(total))
                        .frame(width: side * 0.50, height: side * 0.18)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(paused ? "Session paused" : "Session elapsed")
                        .accessibilityValue(spokenDuration(total))
                        .accessibilitySortPriority(4)
                    DialLogo(size: side * 0.093, animate: moving, ink: ink)
                        .offset(y: side * 0.176)
                        .accessibilityHidden(true)
                }
                .frame(width: side * 0.67, height: side * 0.67)

                Spacer(minLength: 0)

                HStack(spacing: 0) {
                    stage(total - (run.splits.last ?? 0), side: side)
                        .frame(maxWidth: .infinity)
                    Rectangle().fill(Color.watchLine).frame(width: 0.5, height: side * 0.14)
                    DialPulse(bpm: paused ? nil : bpm, cutoffs: cutoffs, side: side, animate: moving, ink: ink)
                        .frame(maxWidth: .infinity)
                        .privacySensitive()
                }
                .font(.system(size: side * 0.113, weight: .bold).monospacedDigit())
                .frame(height: side * 0.225)
                .watchCard(padding: 0)
                .frame(width: side * 0.86)

                footer(side)
                    .frame(width: side * 0.76, height: side * 0.083)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(ink.white)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .opacity(dimmed ? 0.76 : 1)
            .background(.black)
        }
    }

    private func spokenDuration(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds.rounded(.down)))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    private func mode(_ side: CGFloat) -> some View {
        HStack(spacing: side * 0.02) {
            Image(systemName: paused ? "pause.fill" : run.mode.icon)
            Text(run.transitionStartedAt != nil ? "BREAK" : paused ? "PAUSED" : run.mode == .steam ? "STEAM" : run.mode.rawValue.uppercased())
        }
        .font(.system(size: side * 0.074, weight: .heavy).width(.condensed))
        .foregroundStyle(ink.glow)
        .frame(width: side * 0.38)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(run.mode.rawValue)
        .accessibilitySortPriority(1)
    }

    private func stage(_ time: TimeInterval, side: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: stages > 1 ? clock(time) : "\(Int(max(0, time)))")
                .frame(height: side * 0.12)
            Text(stages > 1 ? "\(stageNumber)/\(stages) \(run.stage.rawValue.uppercased())" : "SECONDS")
                .font(.system(size: side * 0.064, weight: .bold).width(.condensed).monospacedDigit())
                .foregroundStyle(ink.glow)
                .frame(height: side * 0.072)
        }
        .padding(.horizontal, side * 0.024)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(run.stage.rawValue), stage \(stageNumber) of \(stages)")
        .accessibilityValue(spokenDuration(time))
        .accessibilitySortPriority(3)
    }

    private func footer(_ side: CGFloat) -> some View {
        HStack(spacing: 0) {
            if run.coldEntry(at: now) {
                Label("Breathe", systemImage: "wind")
                    .font(.system(size: side * 0.061, weight: .bold).width(.condensed))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Breathe steadily. Avoid holding your breath.")
            } else if let transition = run.transitionStartedAt {
                Text("Walk " + clock(now.timeIntervalSince(transition)))
                    .font(.system(size: side * 0.059, weight: .bold).monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(now, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.system(size: side * 0.059, weight: .semibold).width(.condensed).monospacedDigit())
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.74))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(Text(now, format: .dateTime.weekday(.wide).month(.wide).day()))
            }
            Image(systemName: "chevron.down")
                .font(.system(size: side * 0.061, weight: .bold))
                .frame(width: side * 0.105)
                .accessibilityHidden(true)
            DialTemperature(temperature: run.recordedTemperature, side: side)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .privacySensitive()
        }
        .foregroundStyle(ink.glow)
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

    var body: some View {
        SteamMark()
            .fill(LinearGradient(colors: [ink.glow, ink.stroke], startPoint: .top, endPoint: .bottom))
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
                                    .scaleEffect(1.05 + 0.62 * phase)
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
    let side: CGFloat

    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        let value = redaction.contains(.privacy) ? nil : temperature
        Text(verbatim: value ?? "—°")
            .font(.system(size: max(9, side * 0.05), weight: .semibold).monospacedDigit())
            .accessibilityLabel("Session temperature")
            .accessibilityValue(value ?? "Unavailable")
    }
}

private struct MinuteScale: View {
    let seconds: Int
    let ink: DialInk

    // One mark per second. Cache the bearings so only the active paths change on a tick.
    private static let bearings = (0..<60).map { index in
        let angle = CGFloat(index) * .pi / 30
        return CGPoint(x: sin(angle), y: -cos(angle))
    }

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            // Include the white marker's overhang in the drawing bounds.
            let diameter = min(size.width, size.height) / 1.02
            context.scaleBy(x: diameter, y: diameter)
            var major = Path(), minor = Path(), elapsed = Path()
            for (index, bearing) in Self.bearings.enumerated() {
                func mark(_ path: inout Path) {
                    let inner: CGFloat = index.isMultiple(of: 5) ? 0.425 : 0.443
                    path.move(to: CGPoint(x: bearing.x * inner, y: bearing.y * inner))
                    path.addLine(to: CGPoint(x: bearing.x * 0.465, y: bearing.y * 0.465))
                }
                if index < seconds { mark(&elapsed) }
                else if index.isMultiple(of: 5) { mark(&major) }
                else { mark(&minor) }
            }
            func stroke(_ path: Path, width: CGFloat, opacity: Double) {
                context.stroke(path, with: .color(ink.scale.opacity(opacity)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            stroke(minor, width: 0.008, opacity: 0.36)
            stroke(major, width: 0.012, opacity: 0.78)
            stroke(elapsed, width: 0.013, opacity: 1)

            let radius: CGFloat = 0.488
            let ring = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
            stroke(ring, width: 0.008, opacity: 0.35)
            var progress = Path()
            progress.addArc(center: .zero, radius: radius, startAngle: .degrees(-90),
                            endAngle: .degrees(Double(seconds) * 6 - 90), clockwise: false)
            stroke(progress, width: 0.019, opacity: 1)
            let head = Self.bearings[seconds]
            let point = CGRect(x: head.x * radius, y: head.y * radius, width: 0, height: 0)
            context.fill(Path(ellipseIn: point.insetBy(dx: -0.022, dy: -0.022)), with: .color(ink.white))
        }
    }
}

private struct DialPulse: View {
    let bpm: Double?
    let cutoffs: ZoneCutoffs?
    let side: CGFloat
    let animate: Bool
    let ink: DialInk

    @Environment(\.redactionReasons) private var redaction

    private var reading: Double? {
        guard !redaction.contains(.privacy), let bpm, bpm.isFinite, bpm > 0 else { return nil }
        return bpm
    }

    var body: some View {
        let zone = reading.flatMap { value in cutoffs.flatMap { Zone(value, cutoffs: $0) } }
        let value = reading.map { PulseReading.dialLabel($0, cutoffs: cutoffs) }
        VStack(spacing: 0) {
            HStack(spacing: side * 0.025) {
                heart
                    .font(.system(size: side * 0.075, weight: .bold))
                    .foregroundStyle(DialInk.warm.glow)
                    .accessibilityHidden(true)
                Text(verbatim: value ?? "—")
                    .minimumScaleFactor(0.45)
            }
            .frame(height: side * 0.12)
            Group {
                if let zone {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: "BPM \(zone.bounds)").fixedSize()
                        Text(verbatim: "BPM · Z\(zone.number)")
                    }
                } else {
                    Text("BPM")
                }
            }
            .font(.system(size: side * 0.064, weight: .bold).width(.condensed).monospacedDigit())
            .foregroundStyle(ink.glow)
            .frame(height: side * 0.072)
        }
        .padding(.horizontal, side * 0.024)
        .overlay(alignment: .bottom) {
            if let fraction = zone?.fraction {
                Capsule()
                    .fill(Color.watchLine)
                    .overlay(alignment: .leading) {
                        Capsule().fill(ink.glow).frame(width: side * 0.25 * fraction)
                    }
                    .frame(width: side * 0.25, height: 1)
                    .offset(y: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate")
        .accessibilityValue(value.map { "\($0) beats per minute" + (zone?.spoken ?? "") } ?? "Unavailable")
        .accessibilitySortPriority(2)
    }

    @ViewBuilder private var heart: some View {
        let icon = Image(systemName: "heart.fill")
        if animate {
            icon.keyframeAnimator(initialValue: 1.0) { icon, scale in
                icon.scaleEffect(scale)
            } keyframes: { _ in
                CubicKeyframe(1.17, duration: 0.12)
                CubicKeyframe(1.0, duration: 0.13)
                CubicKeyframe(1.09, duration: 0.10)
                CubicKeyframe(1.0, duration: 0.16)
                LinearKeyframe(1.0, duration: 0.55)
            }
        } else {
            icon
        }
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
#endif
