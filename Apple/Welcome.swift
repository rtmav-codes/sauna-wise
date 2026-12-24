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

    #if os(iOS) || os(macOS)
    static func signedIn(_ session: AuthSession, hostedSummaries: Bool) -> WelcomeProfile {
        // Keep the UUID spelling used by the existing journal and onboarding keys.
        WelcomeProfile(account: session.userID.uuidString, summaryAccess: hostedSummaries ? session.accessToken : nil)
    }
    #endif
}

#if os(iOS) || os(watchOS)
import SwiftUI

// The three curves in web/public/steam.svg, cropped to the stroke bounds.
struct SteamMark: Shape {
    func path(in rect: CGRect) -> Path {
        var steam = Path()
        steam.move(to: CGPoint(x: 29, y: 29))
        steam.addCurve(to: CGPoint(x: 26, y: 71), control1: CGPoint(x: 14, y: 48), control2: CGPoint(x: 41, y: 52))
        steam.move(to: CGPoint(x: 53, y: 20))
        steam.addCurve(to: CGPoint(x: 47, y: 80), control1: CGPoint(x: 33, y: 46), control2: CGPoint(x: 67, y: 54))
        steam.move(to: CGPoint(x: 74, y: 29))
        steam.addCurve(to: CGPoint(x: 71, y: 71), control1: CGPoint(x: 59, y: 48), control2: CGPoint(x: 86, y: 52))
        let scale = min(rect.width, rect.height) / 70
        let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale).translatedBy(x: -50, y: -50)
        return steam.strokedPath(StrokeStyle(lineWidth: 10, lineCap: .round)).applying(transform)
    }
}

struct Welcome: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var ready = false
    @State private var animate = false
    #if os(iOS)
    let callback: SignInCallback
    @StateObject private var auth = AuthSessionManager()
    @Environment(\.webAuthenticationSession) private var browser
    @State private var message = ""
    @State private var progress: String?
    private enum StoreAction { case restore, signOut }
    @State private var restoreFailed = false
    private var retry: StoreAction? {
        if auth.needsClear { return .signOut }
        return restoreFailed ? .restore : nil
    }
    private let notConfigured = "Sign-in is not configured for this build."
    #if targetEnvironment(simulator) && SAUNAWISE_UI_TESTS
    @State private var testDashboard = ProcessInfo.processInfo.arguments.contains("-ui-test-dashboard")
    #endif

    private var profile: WelcomeProfile? {
        #if targetEnvironment(simulator) && SAUNAWISE_UI_TESTS
        if testDashboard { return .guest }
        #endif
        return auth.session.map { .signedIn($0, hostedSummaries: CloudSummary.configured?.local == false) }
    }

    @MainActor private func updateStore(_ action: StoreAction) async {
        guard progress == nil else { return }
        progress = action == .restore ? "Restoring login…" : "Signing out…"
        defer { progress = nil }
        message = ""
        do {
            switch action {
            case .restore:
                #if targetEnvironment(simulator) && SAUNAWISE_UI_TESTS
                // Seed only the isolated test project. Subsequent launches use the real Keychain.
                if auth.provider?.endpoint.host == "auth-ui.example.test",
                   let value = ProcessInfo.processInfo.environment["SAUNAWISE_TEST_USER"],
                   let id = UUID(uuidString: value) {
                    // Simulators cannot deliver transferUserInfo. Exercise the
                    // cold-launch race with a v1 packet before restoring auth.
                    if let raw = ProcessInfo.processInfo.environment["SAUNAWISE_TEST_WATCH_ID"],
                       let sessionID = UUID(uuidString: raw) {
                        let record = Session(id: sessionID, mode: .ice, saved: 130)
                        if let packet = GuestCompletion(record)?.userInfo,
                           let received = GuestCompletion(userInfo: packet) {
                            _ = JournalStore.receiveWatch(received)
                        }
                    }
                    let testSession = AuthSession(userID: id, accessToken: UUID().uuidString,
                                                  refreshToken: UUID().uuidString, expiresAt: Date().addingTimeInterval(3600),
                                                  email: nil, displayName: nil, provider: .google)
                    try await auth.signIn(testSession)
                }
                #endif
                try await auth.restore()
                if auth.provider == nil { message = notConfigured }
            case .signOut:
                #if targetEnvironment(simulator) && SAUNAWISE_UI_TESTS
                if testDashboard {
                    testDashboard = false
                    return
                }
                #endif
                try await auth.signOut()
            }
            restoreFailed = false
        } catch {
            restoreFailed = action == .restore
            message = action == .restore
                ? "Couldn’t read your saved login. Unlock your iPhone and try again."
                : "Couldn’t remove your saved login. Unlock your iPhone and try again."
        }
    }
    #else
    @State private var profile: WelcomeProfile?
    #endif

    var body: some View {
        Group {
            if ready, let profile {
                Dashboard(account: profile.account) {
                    #if os(iOS)
                    Task { await updateStore(.signOut) }
                    #else
                    self.profile = nil
                    #endif
                }.id(profile.account)
                #if os(iOS)
                .environment(\.summaryAccess, profile.summaryAccess)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let warning = auth.message {
                        Text(warning).font(.footnote).padding(8).background(Color.swSurface)
                    }
                }
                #endif
            } else {
                splash
                    .task {
                        guard !ready else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 1.3)) { animate = true }
                        #if os(iOS)
                        if profile == nil { await updateStore(.restore) }
                        if profile != nil {
                            ready = true
                            return
                        }
                        #endif
                        if !reduceMotion { try? await Task.sleep(for: .seconds(1.5)) }
                        guard !Task.isCancelled else { return }
                        #if os(watchOS)
                        profile = .guest
                        #endif
                        ready = true
                    }
            }
        }.preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            GuestTransfer.shared.start()
            #if os(iOS)
            if let retry { Task { await updateStore(retry) } }
            #endif
        }
        #if os(iOS)
        .task(id: scenePhase == .active && auth.session != nil) {
            guard scenePhase == .active, auth.session != nil else { return }
            await auth.maintainSession()
        }
        #endif
    }

    #if os(watchOS)
    private var splash: some View {
        VStack(spacing: 14) {
            SteamMark()
                .fill(LinearGradient(colors: [DialInk.warm.glow, .watchHeat], startPoint: .top, endPoint: .bottom))
                .frame(width: 44, height: 44)
                .scaleEffect(animate ? 1 : 0.84)
                .accessibilityHidden(true)
            Text("SaunaWise")
                .font(.title2.weight(.heavy)).tracking(-0.6)
                .lineLimit(1).minimumScaleFactor(0.65)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }
    #else
    private var splash: some View {
        GeometryReader { page in
            ScrollView {
                VStack(spacing: 0) {
                    SteamMark()
                        .fill(LinearGradient(colors: [
                            Color(red: 1, green: 171/255, blue: 81/255),
                            .swHeat, Color(red: 1, green: 82/255, blue: 28/255)
                        ], startPoint: .top, endPoint: .bottom))
                        .frame(width: 92, height: 92)
                        .background {
                            RadialGradient(colors: [.swHeat.opacity(0.19), .swHeat.opacity(0.055), .clear],
                                           center: .center, startRadius: 0, endRadius: 205)
                                .frame(width: 410, height: 410)
                        }
                        .scaleEffect(animate ? 1 : 0.88)
                        .accessibilityHidden(true)
                    Text("SaunaWise")
                        .font(.largeTitle.weight(.heavy)).tracking(-1.3)
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 18)
                    if ready {
                        Text("Track sauna, steam and ice bath sessions. See how your routine changes over time.")
                            .foregroundStyle(.secondary).lineSpacing(3)
                            .frame(maxWidth: 320)
                            .padding(.top, 12)
                        VStack(spacing: 12) {
                            if let retry {
                                Button("Try again") { Task { await updateStore(retry) } }
                                if retry == .restore {
                                    Button("Sign out", role: .destructive) { Task { await updateStore(.signOut) } }
                                }
                            } else {
                                ForEach(ProviderSignIn.Provider.allCases, id: \.self) { provider in
                                    providerButton(provider)
                                }
                            }
                        }
                        .disabled(progress != nil)
                        .padding(.top, 36)
                        if let progress {
                            ProgressView(progress).padding(.top, 18)
                        } else if let reason = message.isEmpty ? auth.message : message {
                            Text(reason).font(.footnote).foregroundStyle(.secondary).padding(.top, 18)
                        }
                        Label("Your journal stays on this iPhone.", systemImage: "lock.fill")
                            .font(.footnote).foregroundStyle(.secondary).padding(.top, 20)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .padding(.horizontal, 28).padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: page.size.height)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: ready)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func providerButton(_ provider: ProviderSignIn.Provider) -> some View {
        let google = provider == .google
        let title = google ? "Continue with Google" : "Continue with Apple"
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return Button { Task { await signIn(provider) } } label: {
            HStack(spacing: 12) {
                Group {
                    if google {
                        Image("GoogleMark").renderingMode(.original).resizable().scaledToFit()
                    } else {
                        Image(systemName: "apple.logo").font(.system(size: 22))
                    }
                }
                .frame(width: 21, height: 21).accessibilityHidden(true)
                Text(title).font(.headline)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(google ? Color.black : .white)
            .background(google ? Color.white : .swSurface, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.28), lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    @MainActor private func signIn(_ provider: ProviderSignIn.Provider) async {
        guard progress == nil, profile == nil else { return }
        guard let request = auth.provider else {
            message = notConfigured
            return
        }
        progress = "Signing in…"
        message = ""
        defer { progress = nil }
        do {
            let selected = try await request.signIn(provider) { url in
                try await callback.authenticate {
                    try await self.browser.authenticate(using: url, callbackURLScheme: ProviderSignIn.scheme,
                                                        preferredBrowserSession: .ephemeral)
                }
            }
            guard profile == nil else { return }
            do {
                try await auth.signIn(selected)
            } catch {
                message = "Couldn’t save your login in Keychain. Unlock your iPhone and try again."
            }
        } catch {
            message = ProviderSignIn.message(for: error)
        }
    }
    #endif
}
#endif

#if os(iOS) || os(macOS)
// Both the browser and the app can receive the same redirect. The first delivery
// resumes the original sign-in task, which owns that attempt's only PKCE verifier.
@MainActor final class SignInCallback {
    private var pending: AsyncThrowingStream<URL, Error>.Continuation?

    func open(_ url: URL) {
        guard let pending, ProviderSignIn.redirectParts(url) != nil else { return }
        pending.yield(url)
        pending.finish()
    }

    func authenticate(_ browse: @escaping @MainActor () async throws -> URL) async throws -> URL {
        guard pending == nil else { throw ProviderSignIn.Failure.busy }
        try Task.checkCancellation()
        let (stream, continuation) = AsyncThrowingStream<URL, Error>.makeStream()
        pending = continuation
        let browser = Task {
            do {
                try Task.checkCancellation()
                continuation.yield(try await browse())
                continuation.finish()
            } catch {
                // An app-routed URL may arrive just after the web sheet dismisses.
                if ProviderSignIn.isCancellation(error) {
                    try? await Task.sleep(for: .seconds(1))
                }
                continuation.finish(throwing: error)
            }
        }
        defer {
            pending = nil
            browser.cancel()
            continuation.finish()
        }
        for try await url in stream { return url }
        throw CancellationError()
    }
}

struct ProviderSignIn {
    enum Provider: String, CaseIterable, Codable { case google, apple }
    enum Failure: Error {
        case disabled(Provider), busy, settings(Int)
        case callbackAddress, missingCode, invalidCode, implicitToken, denied, providerError
        case server(Int, String?), exchangeNetwork, invalidSession
    }
    static let scheme = "codes.rtmav.saunawise"
    static let redirect = scheme + "://login"
    static let revokedCodes: Set<String> = [
        "invalid_grant", "refresh_token_already_used", "refresh_token_not_found", "session_expired", "session_not_found"
    ]
    let endpoint: URL
    private let key: String

    init?() {
        self.init(environment: ProcessInfo.processInfo.environment, bundleInfo: Bundle.main.infoDictionary ?? [:])
    }

    init?(environment: [String: String], bundleInfo: [String: Any] = [:]) {
        func setting(_ name: String) -> String? {
            (environment[name] ?? bundleInfo[name] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let raw = setting("SUPABASE_URL"),
              let url = URL(string: raw, encodingInvalidCharacters: false),
              url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/",
              let key = setting("SUPABASE_PUBLISHABLE_KEY"),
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

    static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    func send(_ url: URL, body: [String: String]? = nil, session: URLSession) async throws -> Data {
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
        guard status == 200 else {
            guard body != nil else { throw Failure.settings(status) }
            // Never propagate server text, which may contain credentials or personal data.
            let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let codes = ["error_code", "error", "code"].compactMap { fields?[$0] as? String }
            let code = codes.first(where: Self.revokedCodes.contains)
                ?? codes.first { ["flow_state_expired", "flow_state_not_found", "bad_code_verifier"].contains($0) }
            throw Failure.server(status, code)
        }
        return data
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    // A retry always starts at settings with a fresh verifier, even for the same provider.
    @MainActor
    func signIn(_ provider: Provider, session: URLSession = Self.transport,
                authenticate: (URL) async throws -> URL) async throws -> AuthSession {
        try Task.checkCancellation()
        let verifier = Self.base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
        let url = try await authorization(provider, verifier: verifier, session: session)
        try Task.checkCancellation()
        let callback = try await authenticate(url)
        try Task.checkCancellation()
        let login = try await exchange(callback, provider: provider, verifier: verifier, session: session)
        try Task.checkCancellation()
        return login
    }

    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled ||
            (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
    }

    static func message(for error: Error) -> String {
        if isCancellation(error) { return "Sign-in canceled. Try again." }
        switch error {
        case Failure.disabled(let provider):
            return "\(provider.rawValue.capitalized) sign-in is not enabled for this app yet. Try the other sign-in option."
        case Failure.busy:
            return "A sign-in is already in progress."
        case Failure.settings(let status):
            return "Could not load sign-in settings (HTTP \(status)). Try again."
        case Failure.callbackAddress:
            return "Unexpected sign-in return address. Try again."
        case Failure.missingCode:
            return "The sign-in response was missing a code. Try again."
        case Failure.invalidCode:
            return "The sign-in response contained an invalid or duplicate code. Try again."
        case Failure.implicitToken:
            return "Unexpected sign-in token in the return link. Try again."
        case Failure.denied:
            return "Sign-in permission was denied. Try again."
        case Failure.providerError:
            return "The sign-in provider returned an error. Try again."
        case Failure.server(_, "bad_code_verifier"):
            return "The sign-in code didn’t match this attempt. Try again."
        case Failure.server(_, "flow_state_expired"), Failure.server(_, "flow_state_not_found"):
            return "The sign-in code expired or was already used. Try again."
        case Failure.server(_, "invalid_grant"):
            return "The server rejected this sign-in code. Try again."
        case Failure.server(let status, _):
            return "Sign-in token exchange failed (HTTP \(status)). Try again."
        case Failure.exchangeNetwork:
            return "Could not exchange the sign-in code. Check your connection and try again."
        case Failure.invalidSession:
            return "The sign-in server returned an invalid session. Try again."
        case is ASWebAuthenticationSessionError:
            return "Could not open the sign-in browser. Try again."
        default:
            return "Could not sign in. Check your connection and try again."
        }
    }

    private func authorization(_ provider: Provider, verifier: String, session: URLSession) async throws -> URL {
        struct Settings: Decodable { let external: [String: Bool] }
        let data = try await send(endpoint.appending(path: "settings"), session: session)
        let settings = try JSONDecoder().decode(Settings.self, from: data)
        guard settings.external[provider.rawValue] == true else { throw Failure.disabled(provider) }
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        return endpoint.appending(path: "authorize").appending(queryItems: [
            URLQueryItem(name: "provider", value: provider.rawValue),
            URLQueryItem(name: "redirect_to", value: Self.redirect),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256")
        ])
    }

    static func redirectParts(_ url: URL) -> URLComponents? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == scheme, parts.percentEncodedHost?.lowercased() == "login",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/" else { return nil }
        return parts
    }

    static func callbackCode(_ url: URL) throws -> String {
        guard let parts = redirectParts(url) else { throw Failure.callbackAddress }
        var items = parts.queryItems ?? []
        if let fragment = parts.percentEncodedFragment, !fragment.isEmpty {
            let query = fragment.hasPrefix("?") ? fragment : "?" + fragment
            items += URLComponents(string: query)?.queryItems ?? []
        }
        if items.contains(where: { $0.name == "error" && $0.value == "access_denied" }) { throw Failure.denied }
        if items.contains(where: { ["error", "error_description", "error_code"].contains($0.name) }) {
            throw Failure.providerError
        }
        let tokens = ["access_token", "refresh_token", "id_token", "provider_token", "provider_refresh_token"]
        if items.contains(where: { tokens.contains($0.name) }) { throw Failure.implicitToken }
        let codes = items.filter { $0.name == "code" }
        guard !codes.isEmpty else { throw Failure.missingCode }
        guard codes.count == 1, let code = codes[0].value, !code.isEmpty,
              code.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { throw Failure.invalidCode }
        return code
    }

    private func exchange(_ callback: URL, provider: Provider, verifier: String, session: URLSession) async throws -> AuthSession {
        let code = try Self.callbackCode(callback)
        let url = endpoint.appending(path: "token").appending(queryItems: [URLQueryItem(name: "grant_type", value: "pkce")])
        let data: Data
        do {
            data = try await send(url, body: ["auth_code": code, "code_verifier": verifier], session: session)
        } catch {
            if error is Failure || Self.isCancellation(error) { throw error }
            throw Failure.exchangeNetwork
        }
        guard let login = try? AuthSession.decode(data, provider: provider) else { throw Failure.invalidSession }
        return login
    }
}
#endif
