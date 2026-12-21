import SwiftUI
#if os(iOS)
import AuthenticationServices
import CryptoKit
#endif

struct Welcome: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("guest") private var guest = false
    @State private var account: String?
    @State private var ready = false
    @State private var animate = false
    @State private var message = ""
    @State private var busy = false
    #if os(iOS)
    @Environment(\.webAuthenticationSession) private var browser
    #endif

    var body: some View {
        Group {
            if ready, let account {
                Dashboard(account: account) {
                    guest = false
                    self.account = nil
                }.id(account)
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        Image(systemName: "water.waves")
                            .font(.largeTitle.bold()).foregroundStyle(.orange)
                            .padding(20).background(.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 24))
                            .overlay { Circle().stroke(.orange.opacity(animate ? 0 : 0.7)).scaleEffect(animate ? 2 : 1) }
                            .scaleEffect(animate ? 1 : 0.7)
                        Text("SaunaWise").font(.title.bold())
                        #if os(iOS)
                        Text("Track sauna, steam and ice bath sessions. See how your routine changes over time.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        if ready {
                            ForEach(["Google", "Apple"], id: \.self) { provider in
                                Button { Task { await signIn(provider.lowercased()) } } label: {
                                    Text("Continue with " + provider).frame(maxWidth: .infinity).padding(6)
                                }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                            }
                            Button("Continue as guest") { guest = true; account = "" }.tint(.orange)
                            Text(message).foregroundStyle(.secondary).font(.footnote)
                        }
                        #endif
                    }
                    .disabled(busy)
                    #if os(iOS)
                    .padding(.top, 100).padding(26)
                    #endif
                }
                .background(RadialGradient(colors: [.orange.opacity(0.15), .black], center: .top, startRadius: 0, endRadius: 480))
                .task {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 1.3)) { animate = true }
                    if !reduceMotion { try? await Task.sleep(for: .seconds(1.5)) }
                    #if os(watchOS)
                    account = ""
                    #else
                    if guest { account = "" }
                    if !Identity.configured { message = "Local preview · Provider sign-in needs configuration." }
                    #endif
                    ready = true
                }
            }
        }.preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { GuestTransfer.shared.start() }
        }
    }

    #if os(iOS)
    @MainActor private func signIn(_ provider: String) async {
        guard Identity.configured else {
            message = "Sign-in is not configured. Continue as guest to save sessions locally."
            return
        }
        busy = true
        defer { busy = false }
        do {
            let request = Identity()
            let callback = try await browser.authenticate(using: request.authorization(provider), callbackURLScheme: "codes.rtmav.saunawise")
            account = try await request.exchange(callback)
        } catch {
            message = "Sign-in canceled or unavailable. Retry or continue as guest."
        }
    }
    #endif
}

#if os(iOS)
private struct Identity {
    static let endpoint = ProcessInfo.processInfo.environment["SUPABASE_URL"] ?? ""
    static let key = ProcessInfo.processInfo.environment["SUPABASE_PUBLISHABLE_KEY"] ?? ""
    static var configured: Bool { endpoint.hasPrefix("https://") && !key.isEmpty }
    let verifier = UUID().uuidString + UUID().uuidString
    func authorization(_ provider: String) throws -> URL {
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var parts = URLComponents(string: Self.endpoint + "/auth/v1/authorize")
        parts?.queryItems = [
            URLQueryItem(name: "provider", value: provider),
            URLQueryItem(name: "redirect_to", value: "codes.rtmav.saunawise://login"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256")
        ]
        guard let url = parts?.url else { throw URLError(.badURL) }
        return url
    }
    func exchange(_ callback: URL) async throws -> String {
        guard callback.host == "login",
              let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value,
              let url = URL(string: Self.endpoint + "/auth/v1/token?grant_type=pkce") else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(Self.key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["auth_code": code, "code_verifier": verifier])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.userAuthenticationRequired) }
        struct Login: Decodable {
            struct User: Decodable { let id: UUID }
            let user: User
        }
        return try JSONDecoder().decode(Login.self, from: data).user.id.uuidString
    }
}
#endif
