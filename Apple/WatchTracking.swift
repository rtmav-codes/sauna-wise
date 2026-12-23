#if os(watchOS)
import SwiftUI

extension Color {
    static let watchHeat = DialInk.warm.stroke
    static let watchIce = DialInk.ice.stroke
    static let watchSurface = Color(red: 20 / 255, green: 20 / 255, blue: 22 / 255)
    static let watchRaised = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    static let watchLine = Color.white.opacity(0.12)
}

extension Mode {
    var watchAccent: Color { self == .ice ? .watchIce : .watchHeat }
}

extension View {
    func watchCard(padding inset: CGFloat = 10) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.watchSurface, in: shape)
            .overlay { shape.strokeBorder(Color.watchLine, lineWidth: 0.5).allowsHitTesting(false) }
    }

    func watchRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            .listRowBackground(Color.clear)
    }
}

struct WatchPillStyle: ButtonStyle {
    let fill: Color
    var ink: Color = .black
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.bold())
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.75)
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(fill, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.watchLine, lineWidth: 0.5) }
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
    }
}

struct WatchTracking<Controls: View>: View {
    let run: Session
    let rounds: Int
    let pulse: WatchPulse
    @ViewBuilder let controls: () -> Controls

    private enum Page { case dial, heartRate, controls }
    @State private var page = Page.dial
    @EnvironmentObject private var settings: PulseSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private func show(_ destination: Page) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { page = destination }
    }

    var body: some View {
        GeometryReader { screen in
            pages(size: screen.size)
        }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func pages(size: CGSize) -> some View {
        // Let the native vertical pager own both Digital Crown and swipe input.
        TabView(selection: $page) {
            Button {
                show(.controls)
            } label: {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let now = context.date
                    WatchSessionDial(run: run, now: now, bpm: pulse.bpm(since: run.start, now: now),
                                     cutoffs: settings.cutoffs, rounds: rounds,
                                     animate: page == .dial && scenePhase == .active && !reduceMotion)
                }
                .frame(width: size.width, height: size.height * 0.83)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, size.height * 0.03)
            .accessibilityHint("Show session controls")
            .tag(Page.dial)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                WatchHeartRateChart(run: run, now: context.date, pulse: pulse, cutoffs: settings.cutoffs) {
                    show(.controls)
                }
            }
            .frame(width: size.width * 0.86, height: size.height * 0.81)
            .padding(.top, size.height * 0.06)
            .tag(Page.heartRate)

            List {
                Button { show(.dial) } label: {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.up").accessibilityHidden(true)
                            Text(run.stage.rawValue)
                            Spacer(minLength: 0)
                            Text(clock(run.elapsed(context.date))).monospacedDigit().foregroundStyle(.white)
                        }
                        .font(.subheadline.bold())
                        .foregroundStyle(run.dialInk.glow)
                        .lineLimit(1).minimumScaleFactor(0.72)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .watchRow()
                .accessibilityHint("Return to session dial")
                controls()
            }
            .scrollContentBackground(.hidden)
            .background(.black)
            .tag(Page.controls)
        }
        .tabViewStyle(.verticalPage)
    }
}
#endif
