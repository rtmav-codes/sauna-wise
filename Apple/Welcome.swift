#if os(iOS) || os(watchOS)
import SwiftUI
#if os(iOS)
import AuthenticationServices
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
    @State private var summaryAccess: String?
    #endif

    var body: some View {
        Group {
            if ready, let account {
                Dashboard(account: account) {
                    #if os(iOS)
                    summaryAccess = nil
                    #endif
                    guest = false
                    message = ""
                    self.account = nil
                }.id(account)
                #if os(iOS)
                .environment(\.summaryAccess, summaryAccess)
                #endif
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
                        Text("Your journal stays on this iPhone, even when you sign in.")
                            .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                        if ready {
                            ForEach(["Google", "Apple"], id: \.self) { provider in
                                Button { Task { await signIn(provider.lowercased()) } } label: {
                                    Text("Continue with " + provider).frame(maxWidth: .infinity).padding(6)
                                }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                            }
                            Button("Continue as guest") { guest = true; account = "" }.tint(.orange)
                            if busy { ProgressView("Signing in…") }
                            Text(message).foregroundStyle(.secondary).font(.footnote).multilineTextAlignment(.center)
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
                    guard !ready else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 1.3)) { animate = true }
                    if !reduceMotion { try? await Task.sleep(for: .seconds(1.5)) }
                    guard !Task.isCancelled else { return }
                    #if os(watchOS)
                    account = ""
                    #else
                    if guest { account = "" }
                    if ProviderSignIn() == nil { message = "Local preview · Provider sign-in needs configuration." }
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
        guard !busy, account == nil else { return }
        guard let request = ProviderSignIn() else {
            message = "Sign-in is not configured. Continue as guest to save sessions locally."
            return
        }
        busy = true
        message = ""
        defer { busy = false }
        do {
            let url = try await request.authorization(provider)
            let callback = try await browser.authenticate(using: url, callbackURLScheme: ProviderSignIn.scheme,
                                                          preferredBrowserSession: .ephemeral)
            let login = try await request.exchange(callback)
            try Task.checkCancellation()
            guest = false
            summaryAccess = CloudSummary.configured?.local == false ? login.accessToken : nil
            account = login.user.id.uuidString
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            message = "Sign-in canceled."
        } catch is CancellationError {
            message = "Sign-in canceled."
        } catch ProviderSignIn.Failure.disabled {
            message = "This provider is not enabled. Try another option or continue as guest."
        } catch ProviderSignIn.Failure.callback {
            message = "Sign-in was canceled or unsuccessful. Try again or continue as guest."
        } catch {
            message = "Could not sign in. Check your connection or continue as guest."
        }
    }
    #endif
}
#endif

#if os(iOS) || os(macOS)
import Foundation
import CryptoKit

struct ProviderSignIn {
    enum Failure: Error { case disabled, callback }
    static let scheme = "codes.rtmav.saunawise"
    static let redirect = scheme + "://login"
    private let endpoint: URL
    private let key: String
    private let verifier = UUID().uuidString + UUID().uuidString

    init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let trim = CharacterSet.whitespacesAndNewlines
        guard let raw = environment["SUPABASE_URL"]?.trimmingCharacters(in: trim),
              let url = URL(string: raw, encodingInvalidCharacters: false),
              url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/",
              let key = environment["SUPABASE_PUBLISHABLE_KEY"]?.trimmingCharacters(in: trim),
              key.range(of: "^sb_publishable_[A-Za-z0-9_-]+$", options: .regularExpression) != nil
        else { return nil }
        endpoint = url.appending(path: "auth/v1")
        self.key = key
    }

    private func send(_ url: URL, body: [String: String]? = nil, session: URLSession) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue(key, forHTTPHeaderField: "apikey")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    func authorization(_ provider: String, session: URLSession = .shared) async throws -> URL {
        struct Settings: Decodable { let external: [String: Bool] }
        let data = try await send(endpoint.appending(path: "settings"), session: session)
        let settings = try JSONDecoder().decode(Settings.self, from: data)
        guard settings.external[provider] == true else { throw Failure.disabled }
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return endpoint.appending(path: "authorize").appending(queryItems: [
            URLQueryItem(name: "provider", value: provider),
            URLQueryItem(name: "redirect_to", value: Self.redirect),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256")
        ])
    }

    struct Login: Decodable {
        struct User: Decodable { let id: UUID }
        let user: User
        let accessToken: String?
        enum CodingKeys: String, CodingKey {
            case user
            case accessToken = "access_token"
        }
    }

    func exchange(_ callback: URL, session: URLSession = .shared) async throws -> Login {
        // A successful Supabase PKCE return has one query code and no error fragment.
        guard var parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              let items = parts.queryItems, items.count == 1, items[0].name == "code",
              let code = items[0].value, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Failure.callback }
        parts.query = nil
        guard parts.string == Self.redirect else { throw Failure.callback }
        let url = endpoint.appending(path: "token").appending(queryItems: [URLQueryItem(name: "grant_type", value: "pkce")])
        let data = try await send(url, body: ["auth_code": code, "code_verifier": verifier], session: session)
        return try JSONDecoder().decode(Login.self, from: data)
    }
}
#endif
