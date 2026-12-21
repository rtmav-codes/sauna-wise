#if os(iOS) || os(macOS)
import AuthenticationServices
import CryptoKit
import Foundation
#endif

// The journal and its in-memory summary access always change together.
struct WelcomeProfile {
    static let guest = WelcomeProfile(account: "", summaryAccess: nil)
    let account: String
    let summaryAccess: String?
}

#if os(iOS) || os(watchOS)
import SwiftUI

struct Welcome: View {
    #if os(watchOS)
    private let accent = Color.watchIce
    #else
    private let accent = Color.orange
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("guest") private var guest = false
    @State private var profile: WelcomeProfile?
    @State private var ready = false
    @State private var animate = false
    @State private var message = ""
    @State private var busy = false
    #if os(iOS)
    @Environment(\.webAuthenticationSession) private var browser
    #endif

    var body: some View {
        Group {
            if ready, let profile {
                Dashboard(account: profile.account) {
                    guest = false
                    message = ""
                    self.profile = nil
                }.id(profile.account)
                #if os(iOS)
                .environment(\.summaryAccess, profile.summaryAccess)
                #endif
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        Image(systemName: "water.waves")
                            .font(.largeTitle.bold()).foregroundStyle(accent)
                            .padding(20).background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 24))
                            .overlay { Circle().stroke(accent.opacity(animate ? 0 : 0.7)).scaleEffect(animate ? 2 : 1) }
                            .scaleEffect(animate ? 1 : 0.7)
                        Text("SaunaWise").font(.title.bold())
                        #if os(iOS)
                        Text("Track sauna, steam and ice bath sessions. See how your routine changes over time.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Text("Your journal stays on this iPhone, even when you sign in.")
                            .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                        if ready {
                            ForEach(ProviderSignIn.Provider.allCases, id: \.self) { provider in
                                Button { Task { await signIn(provider) } } label: {
                                    Text("Continue with " + provider.rawValue.capitalized).frame(maxWidth: .infinity).padding(6)
                                }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                            }
                            Button("Continue as guest") { guest = true; profile = .guest }.tint(.orange)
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
                .background(RadialGradient(colors: [accent.opacity(0.15), .black], center: .top, startRadius: 0, endRadius: 480))
                .task {
                    guard !ready else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 1.3)) { animate = true }
                    if !reduceMotion { try? await Task.sleep(for: .seconds(1.5)) }
                    guard !Task.isCancelled else { return }
                    #if os(watchOS)
                    profile = .guest
                    #else
                    if guest { profile = .guest }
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
    @MainActor private func signIn(_ provider: ProviderSignIn.Provider) async {
        guard !busy, profile == nil else { return }
        guard let request = ProviderSignIn() else {
            message = "Sign-in is not configured. Continue as guest to save sessions locally."
            return
        }
        busy = true
        message = ""
        defer { busy = false }
        do {
            let hostedSummaries = CloudSummary.configured?.local == false
            let selected = try await request.signIn(provider, hostedSummaries: hostedSummaries) { url in
                try await browser.authenticate(using: url, callbackURLScheme: ProviderSignIn.scheme,
                                               preferredBrowserSession: .ephemeral)
            }
            guard profile == nil else { return }
            guest = false
            profile = selected
        } catch {
            message = ProviderSignIn.message(for: error)
        }
    }
    #endif
}
#endif

#if os(iOS) || os(macOS)
struct ProviderSignIn {
    enum Provider: String, CaseIterable { case google, apple }
    enum Failure: Error { case disabled, callback }
    static let scheme = "codes.rtmav.saunawise"
    static let redirect = scheme + "://login"
    private let endpoint: URL
    private let key: String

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

    // Only the browser follows redirects. Keep the API key and PKCE exchange on the configured origin.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    private func send(_ url: URL, body: [String: String]? = nil, session: URLSession) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        request.setValue(key, forHTTPHeaderField: "apikey")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        // Bad verifier, used code or expired flow. The user needs a new browser attempt.
        if body != nil, [400, 404, 422].contains(status) { throw Failure.callback }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    // A retry always starts at settings with a fresh verifier, even for the same provider.
    @MainActor
    func signIn(_ provider: Provider, hostedSummaries: Bool, session: URLSession = Self.transport,
                authenticate: (URL) async throws -> URL) async throws -> WelcomeProfile {
        try Task.checkCancellation()
        let verifier = Self.base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
        let url = try await authorization(provider, verifier: verifier, session: session)
        try Task.checkCancellation()
        let callback = try await authenticate(url)
        try Task.checkCancellation()
        let login = try await exchange(callback, verifier: verifier, session: session)
        try Task.checkCancellation()
        return WelcomeProfile(account: login.user.id.uuidString, summaryAccess: hostedSummaries ? login.accessToken : nil)
    }

    static func message(for error: Error) -> String {
        if error is CancellationError || (error as? URLError)?.code == .cancelled ||
            (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
            return "Sign-in canceled. Try again or continue as guest."
        }
        switch error {
        case Failure.disabled:
            return "This provider is not enabled. Try another option or continue as guest."
        case Failure.callback:
            return "Sign-in was unsuccessful. Try again or continue as guest."
        default:
            return "Could not sign in. Check your connection and try again or continue as guest."
        }
    }

    private func authorization(_ provider: Provider, verifier: String, session: URLSession) async throws -> URL {
        struct Settings: Decodable { let external: [String: Bool] }
        let data = try await send(endpoint.appending(path: "settings"), session: session)
        let settings = try JSONDecoder().decode(Settings.self, from: data)
        guard settings.external[provider.rawValue] == true else { throw Failure.disabled }
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        return endpoint.appending(path: "authorize").appending(queryItems: [
            URLQueryItem(name: "provider", value: provider.rawValue),
            URLQueryItem(name: "redirect_to", value: Self.redirect),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256")
        ])
    }

    private struct Login: Decodable {
        struct User: Decodable {
            let id: UUID
            let isAnonymous: Bool?
        }
        let user: User
        let accessToken: String
    }

    private static func isVisibleASCII(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (0x21...0x7E).contains($0) }
    }

    private func exchange(_ callback: URL, verifier: String, session: URLSession) async throws -> Login {
        // One query code on the exact registered URL. Never exchange error or implicit-flow returns.
        guard var parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              let items = parts.queryItems, items.count == 1, items[0].name == "code",
              let code = items[0].value, Self.isVisibleASCII(code)
        else { throw Failure.callback }
        parts.query = nil
        guard parts.string == Self.redirect else { throw Failure.callback }
        let url = endpoint.appending(path: "token").appending(queryItems: [URLQueryItem(name: "grant_type", value: "pkce")])
        let data = try await send(url, body: ["auth_code": code, "code_verifier": verifier], session: session)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let login = try? decoder.decode(Login.self, from: data), login.user.isAnonymous != true,
              Self.isVisibleASCII(login.accessToken) else { throw Failure.callback }
        return login
    }
}
#endif
