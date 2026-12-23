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

// The three curves in web/public/steam.svg, cropped to the stroke bounds.
private struct SteamMark: Shape {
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
    #if os(watchOS)
    private let accent = Color.watchIce
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var profile: WelcomeProfile?
    @State private var ready = false
    @State private var animate = false
    @State private var message = ""
    @State private var busy = false
    #if os(iOS)
    @Environment(\.webAuthenticationSession) private var browser
    private let notConfigured = "Sign-in is not configured for this build."
    #endif

    var body: some View {
        Group {
            if ready, let profile {
                Dashboard(account: profile.account) {
                    message = ""
                    self.profile = nil
                }.id(profile.account)
                #if os(iOS)
                .environment(\.summaryAccess, profile.summaryAccess)
                #endif
            } else {
                splash
                    .task {
                        guard !ready else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 1.3)) { animate = true }
                        if !reduceMotion { try? await Task.sleep(for: .seconds(1.5)) }
                        guard !Task.isCancelled else { return }
                        #if os(watchOS)
                        profile = .guest
                        #else
                        #if targetEnvironment(simulator) && SAUNAWISE_UI_TESTS
                        if ProcessInfo.processInfo.arguments.contains("-ui-test-dashboard") {
                            profile = .guest
                        }
                        #endif
                        if ProviderSignIn() == nil { message = notConfigured }
                        #endif
                        ready = true
                    }
            }
        }.preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { GuestTransfer.shared.start() }
        }
    }

    #if os(watchOS)
    private var splash: some View {
        ScrollView {
            VStack(spacing: 16) {
                SteamMark().fill(accent).frame(width: 36, height: 36)
                    .padding(20).background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 24))
                    .overlay { Circle().stroke(accent.opacity(animate ? 0 : 0.7)).scaleEffect(animate ? 2 : 1) }
                    .scaleEffect(animate ? 1 : 0.7)
                Text("SaunaWise").font(.title.bold())
            }
            .disabled(busy)
        }
        .background(RadialGradient(colors: [accent.opacity(0.15), .black], center: .top, startRadius: 0, endRadius: 480))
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
                            ForEach(ProviderSignIn.Provider.allCases, id: \.self) { provider in
                                providerButton(provider)
                            }
                        }
                        .disabled(busy)
                        .padding(.top, 36)
                        if busy {
                            ProgressView("Signing in…").padding(.top, 18)
                        } else if !message.isEmpty {
                            Text(message).font(.footnote).foregroundStyle(.secondary).padding(.top, 18)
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
        guard !busy, profile == nil else { return }
        guard let request = ProviderSignIn() else {
            message = notConfigured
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
    enum Failure: Error { case disabled(Provider), callback }
    static let scheme = "codes.rtmav.saunawise"
    static let redirect = scheme + "://login"
    private let endpoint: URL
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
            return "Sign-in canceled. Try again."
        }
        switch error {
        case Failure.disabled(let provider):
            return "\(provider.rawValue.capitalized) sign-in is not enabled for this app yet. Try the other sign-in option."
        case Failure.callback:
            return "Sign-in was unsuccessful. Try again."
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
