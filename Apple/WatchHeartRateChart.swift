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
            let elapsed = run.elapsed(now)
            let hidden = redaction.contains(.privacy)
            let bpm = hidden ? nil : pulse.bpm(since: run.start, now: now)
            VStack(spacing: width * 0.025) {
                HStack(spacing: width * 0.035) {
                    Image(systemName: "heart.fill").accessibilityHidden(true)
                    Text("HEART RATE")
                }
                .font(.system(size: width * 0.105, weight: .bold).width(.condensed))
                .accessibilityAddTraits(.isHeader)
                current(bpm, width: width)
                PulsePlot(points: hidden ? [] : pulse.points, elapsed: elapsed, ink: run.dialInk)
                footer
                    .buttonStyle(ChartButtonStyle(width: width, color: run.dialInk.glow))
                    .font(.system(size: width * 0.095, weight: .semibold, design: .rounded))
                    .frame(height: width * 0.22)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .foregroundStyle(run.dialInk.glow)
            .tint(run.dialInk.glow)
            .opacity(dimmed ? 0.7 : 1)
        }
        .privacySensitive()
    }

    private func current(_ bpm: Double?, width: CGFloat) -> some View {
        let value = bpm.map { PulseReading.dialValue($0, cutoffs: cutoffs).formatted() }
        let paused = run.start == nil
        return HStack(alignment: value == nil ? .center : .firstTextBaseline, spacing: width * 0.035) {
            if paused {
                Image(systemName: "pause.fill")
            } else {
                Text(verbatim: value ?? "—")
                    .font(.system(size: width * 0.21, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(run.dialInk.white)
            }
            Text(paused ? "PAUSED" : "BPM")
        }
        .font(.system(size: width * 0.11, weight: .bold).width(.condensed))
        .frame(height: width * 0.25)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Current heart rate")
        .accessibilityValue(paused ? "Paused" : value.map { "\($0) beats per minute" } ?? "Unavailable")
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

    private struct ChartButtonStyle: ButtonStyle {
        let width: CGFloat
        let color: Color

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .frame(width: width * 0.84, height: width * 0.22)
                .background(color.opacity(configuration.isPressed ? 0.32 : 0.15), in: Capsule())
                .contentShape(Capsule())
        }
    }
}

private struct PulsePlot: View {
    let points: [WatchPulse.Point]
    let elapsed: TimeInterval
    let ink: DialInk

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let low = points.lazy.map(\.bpm).min()
            let high = points.lazy.map(\.bpm).max()
            let axisWidth = points.isEmpty ? 0 : width * 0.26
            VStack(spacing: width * 0.025) {
                HStack(spacing: 0) {
                    if let low, let high {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(high, format: .number.precision(.fractionLength(0...1)))
                            if low < high {
                                Spacer(minLength: 0)
                                Text(low, format: .number.precision(.fractionLength(0...1)))
                            }
                        }
                        .padding(.trailing, width * 0.03)
                        .padding(.bottom, 5)
                        .frame(width: axisWidth, alignment: .trailing)
                    }
                    Canvas { context, size in
                        let plot = CGSize(width: size.width, height: size.height - 5)
                        drawGrid(in: &context, size: plot)
                        if let low, let high {
                            drawSamples(in: &context, size: plot, low: low, high: high)
                        }
                    }
                    .overlay {
                        if points.isEmpty {
                            Text("No readings yet")
                                .font(.system(size: width * 0.103, weight: .medium, design: .rounded))
                                .foregroundStyle(ink.white)
                                .padding(.horizontal, width * 0.045)
                                .padding(.vertical, width * 0.025)
                                .background(.black)
                                .padding(.bottom, 5)
                        }
                    }
                }
                HStack {
                    Text(verbatim: clock(0))
                    Spacer()
                    Text(verbatim: clock(elapsed))
                }
                .padding(.leading, axisWidth)
            }
            .font(.system(size: width * 0.084, weight: .semibold, design: .rounded).monospacedDigit())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Session heart rate chart")
            .accessibilityValue(description(low: low, high: high))
        }
    }

    private func description(low: Double?, high: Double?) -> String {
        guard let low, let high else { return "No readings yet" }
        if points.count == 1, let point = points.first {
            return "1 reading at \(clock(point.elapsed)). \(point.bpm.formatted()) beats per minute."
        }
        return "\(points.count) readings over \(clock(elapsed)). Low \(low.formatted()), high \(high.formatted()) beats per minute."
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        var grid = Path(), ticks = Path()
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
        for index in 0...40 {
            let x = size.width * CGFloat(index) / 40
            ticks.move(to: CGPoint(x: x, y: size.height))
            ticks.addLine(to: CGPoint(x: x, y: size.height + (index.isMultiple(of: 5) ? 4 : 2)))
        }
        context.stroke(grid, with: .color(ink.scale.opacity(0.35)), lineWidth: 0.6)
        context.stroke(ticks, with: .color(ink.scale.opacity(0.8)), lineWidth: 0.8)
    }

    private func drawSamples(in context: inout GraphicsContext, size: CGSize, low: Double, high: Double) {
        var trace = Path(), dots = Path()
        let inset: CGFloat = 6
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
            let ring = Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6))
            context.fill(ring, with: .color(ink.white))
            context.stroke(ring, with: .color(ink.stroke), lineWidth: 1.5)
        }
    }
}
#endif
