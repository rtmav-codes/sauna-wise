#if os(watchOS)
import SwiftUI

struct WatchHeartRateChart: View {
    let run: Session
    let now: Date
    let pulse: WatchPulse
    let cutoffs: ZoneCutoffs?
    let showControls: () -> Void

    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let hidden = redaction.contains(.privacy)
            let bpm = hidden ? nil : pulse.bpm(since: run.start, now: now)
            VStack(spacing: width * 0.035) {
                HStack(spacing: width * 0.03) {
                    VStack(spacing: 1) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: width * 0.115))
                            .foregroundStyle(Color.watchHeat)
                        Text("BPM")
                            .font(.system(size: width * 0.072, weight: .bold).width(.condensed))
                    }
                    .fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("HEART RATE")
                    .accessibilityAddTraits(.isHeader)
                    current(bpm, width: width)
                    zoneBadge(bpm, width: width)
                }
                .frame(height: width * 0.26)
                PulsePlot(points: hidden ? [] : pulse.points, heldUntil: bpm == nil ? nil : pulse.heldUntil,
                          elapsed: run.elapsed(now),
                          ink: run.dialInk, cutoffs: cutoffs)
                footer
                    .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: run.dialInk.glow))
                    .font(.system(size: width * 0.095, weight: .semibold, design: .rounded))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .foregroundStyle(.white)
            .tint(run.dialInk.glow)
            .opacity(dimmed ? 0.7 : 1)
        }
        .privacySensitive()
    }

    private func current(_ bpm: Double?, width: CGFloat) -> some View {
        let value = bpm.map { PulseReading.dialLabel($0, cutoffs: cutoffs) }
        let paused = run.start == nil
        return Text(verbatim: paused ? "PAUSED" : value ?? "—")
            .font(paused ? .system(size: width * 0.12, weight: .bold).width(.condensed) :
                    .system(size: width * 0.24, weight: .bold, design: .rounded).monospacedDigit())
            .minimumScaleFactor(0.45)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Current heart rate")
            .accessibilityValue(paused ? "Paused" : value.map { "\($0) beats per minute" } ?? "Unavailable")
    }

    private func zoneBadge(_ bpm: Double?, width: CGFloat) -> some View {
        Group {
            if let bpm, let cutoffs, let index = cutoffs.zones.zoneIndex(for: bpm) {
                Text("ZONE \(index + 1)")
                    .padding(.horizontal, width * 0.032)
                    .foregroundStyle(.black)
                    .frame(width: width * 0.35, height: width * 0.16)
                    .background(Color.watchZone(index: index, count: cutoffs.fields.count + 1), in: Capsule())
                    .accessibilityValue("Zone \(index + 1), \(cutoffs.range(for: index))")
            } else {
                Text("ZONE —")
                    .padding(.horizontal, width * 0.032)
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: width * 0.35, height: width * 0.16)
                    .background(Color.watchRaised, in: Capsule())
                    .accessibilityValue("Unavailable")
            }
        }
        .font(.system(size: width * 0.074, weight: .bold).width(.condensed).monospacedDigit())
        .accessibilityLabel("Heart rate zone")
    }

    @ViewBuilder private var footer: some View {
        #if TIMER_ONLY
        controls
        #else
        if run.start == nil {
            controls
        } else {
            PulseAccess(compact: true) { controls }
        }
        #endif
    }

    private var controls: some View {
        Button(action: showControls) {
            HStack {
                Text("Controls")
                Image(systemName: "chevron.down").fontWeight(.bold)
            }
        }
        .accessibilityLabel("Session controls")
    }
}

private struct PulsePlot: View {
    let points: [WatchPulse.Point]
    let heldUntil: TimeInterval?
    let elapsed: TimeInterval
    let ink: DialInk
    let cutoffs: ZoneCutoffs?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let low = points.lazy.map(\.bpm).min()
            let high = points.lazy.map(\.bpm).max()
            VStack(spacing: 0) {
                if let low, let high {
                    HStack(spacing: 0) {
                        stat("LOW", low, width: width)
                        Color.watchLine.frame(width: 0.5, height: width * 0.08)
                        stat("HIGH", high, width: width)
                    }
                    .frame(height: width * 0.155)
                    Color.watchLine.frame(height: 0.5)
                }
                Canvas { context, size in
                    drawGrid(in: &context, size: size)
                    if let low, let high {
                        drawSamples(in: &context, size: size, low: low, high: high)
                    }
                }
                .overlay {
                    if points.isEmpty {
                        Text("No readings yet")
                            .font(.system(size: width * 0.095, weight: .semibold, design: .rounded))
                            .padding(4)
                            .background(Color.watchSurface)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.top, 4)
                HStack {
                    Text(verbatim: clock(0))
                    Spacer()
                    Text(verbatim: clock(elapsed))
                }
                .font(.system(size: width * 0.073, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
            }
            .watchCard(padding: 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Session heart rate chart")
            .accessibilityValue(description(low: low, high: high))
        }
    }

    private func stat(_ label: String, _ bpm: Double, width: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: label)
                .font(.system(size: width * 0.068, weight: .bold).width(.condensed))
                .foregroundStyle(.secondary)
            Text(verbatim: PulseReading.dialLabel(bpm, cutoffs: cutoffs))
                .font(.system(size: width * 0.094, weight: .bold, design: .rounded).monospacedDigit())
        }
        .frame(maxWidth: .infinity)
    }

    private func description(low: Double?, high: Double?) -> String {
        guard let low, let high else { return "No readings yet" }
        if points.count == 1, let point = points.first {
            return "1 reading at \(clock(point.elapsed)). \(point.bpm.formatted()) beats per minute."
        }
        return "\(points.count) readings over \(clock(elapsed)). Low \(low.formatted()), high \(high.formatted()) beats per minute."
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        var grid = Path()
        for index in 0...4 {
            let x = size.width * CGFloat(index) / 4
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
        }
        for index in 0...2 {
            let y = size.height * CGFloat(index) / 2
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(grid, with: .color(.watchLine), lineWidth: 0.5)
    }

    private func drawSamples(in context: inout GraphicsContext, size: CGSize, low: Double, high: Double) {
        var trace = Path(), dots = Path()
        let inset: CGFloat = min(5, size.height / 2)
        for point in points {
            let progress = elapsed > 0 ? min(1, max(0, point.elapsed / elapsed)) : 0
            let x = 4 + (size.width - 8) * progress
            let fraction = high > low ? (high - point.bpm) / (high - low) : 0.5
            let y = inset + (size.height - 2 * inset) * fraction
            let position = CGPoint(x: x, y: y)
            if point.connectsToPrevious { trace.addLine(to: position) }
            else { trace.move(to: position) }
            dots.addEllipse(in: CGRect(x: x - 1.7, y: y - 1.7, width: 3.4, height: 3.4))
        }
        context.stroke(trace, with: .color(ink.stroke), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        context.fill(dots, with: .color(ink.glow))
        if let last = trace.currentPoint {
            // A dashed tail advances on the one-second clock. Only actual
            // measurements get a dot or affect the reading count and extrema.
            if let heldUntil, elapsed > 0 {
                var held = Path()
                held.move(to: last)
                held.addLine(to: CGPoint(x: 4 + (size.width - 8) * min(1, heldUntil / elapsed), y: last.y))
                context.stroke(held, with: .color(ink.glow.opacity(0.65)),
                               style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
            }
            let ring = Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6))
            context.fill(ring, with: .color(ink.white))
            context.stroke(ring, with: .color(ink.stroke), lineWidth: 1.5)
        }
    }
}
#endif
