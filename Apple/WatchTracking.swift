#if os(watchOS)
import SwiftUI

extension Color {
    static let watchIce = Color(red: 0.41, green: 0.76, blue: 1)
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
            .frame(width: size.width * 0.82, height: size.height * 0.78)
            .padding(.top, size.height * 0.06)
            .tag(Page.heartRate)

            List {
                Button { show(.dial) } label: {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Label(clock(run.elapsed(context.date)), systemImage: "chevron.up")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(run.dialInk.glow)
                    }
                }
                .accessibilityHint("Return to session dial")
                controls()
            }
            .tag(Page.controls)
        }
        .tabViewStyle(.verticalPage)
    }
}
#endif
