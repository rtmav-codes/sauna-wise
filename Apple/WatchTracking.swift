#if os(watchOS)
import SwiftUI

extension Color {
    static let watchIce = Color(red: 0.41, green: 0.76, blue: 1)
}

struct WatchTracking<Controls: View>: View {
    let run: Session
    let rounds: Int
    let reading: PulseReading?
    @ViewBuilder let controls: () -> Controls

    @State private var page = 0
    @EnvironmentObject private var pulse: PulseSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private func show(_ index: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { page = index }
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
        TabView(selection: $page) {
            Button {
                show(1)
            } label: {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let now = context.date
                    let fresh = reading?.isFresh(since: run.start, now: now) == true
                    WatchSessionDial(run: run, now: now, bpm: fresh ? reading?.bpm : nil,
                                     cutoffs: pulse.cutoffs, rounds: rounds,
                                     animate: page == 0 && scenePhase == .active && !reduceMotion)
                }
                .frame(width: size.width, height: size.height * 0.83)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, size.height * 0.03)
            .accessibilityHint("Show session controls")
            .tag(0)

            List {
                Button { show(0) } label: {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Label(clock(run.elapsed(context.date)), systemImage: "chevron.up")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(Color.watchIce)
                    }
                }
                .accessibilityHint("Return to session dial")
                controls()
            }
            .tag(1)
        }
        .tabViewStyle(.verticalPage)
    }
}
#endif
