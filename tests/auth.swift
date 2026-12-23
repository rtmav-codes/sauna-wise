import AuthenticationServices
import CryptoKit
import Foundation

// Each step accepts one request. An unexpected exchange, retry or redirect fails the test.
private final class AuthStub: URLProtocol {
    static let origin = "https://auth.example.test"
    static let key = "sb_publishable_" + UUID().uuidString
    private static var respond: ((URLRequest) -> (Int, String))?

    static func settings(_ status: Int = 200, _ body: String = #"{"external":{"google":true,"apple":true}}"#) {
        precondition(respond == nil)
        respond = { request in
            precondition(request.httpMethod == "GET" && request.url!.absoluteString == origin + "/auth/v1/settings")
            return (status, body)
        }
    }

    static func exchange(code: String, challenge: String, status: Int, body: String) {
        precondition(respond == nil)
        respond = { request in
            precondition(request.url!.absoluteString == origin + "/auth/v1/token?grant_type=pkce")
            precondition(request.httpMethod == "POST")
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let stream = request.httpBodyStream ?? InputStream(data: request.httpBody!)
            stream.open()
            defer { stream.close() }
            let payload = try! JSONSerialization.jsonObject(with: stream) as! [String: String]
            precondition(payload.count == 2 && payload["auth_code"] == code)
            let verifier = payload["code_verifier"]!
            precondition(verifier.range(of: "^[A-Za-z0-9._~-]{43,128}$", options: .regularExpression) != nil)
            let hash = Data(SHA256.hash(data: Data(verifier.utf8)))
            let expected = hash.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            precondition(challenge == expected)
            return (status, body)
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let respond = Self.respond else { fatalError("Unexpected auth request") }
        Self.respond = nil
        precondition(request.value(forHTTPHeaderField: "apikey") == Self.key)
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        precondition(!request.httpShouldHandleCookies && request.value(forHTTPHeaderField: "Cookie") == nil)
        let (status, body) = respond(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        if status == 307 {
            let redirect = URLRequest(url: URL(string: "https://other.example.test/")!)
            client!.urlProtocol(self, wasRedirectedTo: redirect, redirectResponse: response)
        }
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: Data(body.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
}

@main struct AuthChecks {
    @MainActor static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuthStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let origin = AuthStub.origin
        let redirect = "codes.rtmav.saunawise://login"
        func make(_ url: String, key: String = AuthStub.key) -> ProviderSignIn? {
            ProviderSignIn(environment: ["SUPABASE_URL": url, "SUPABASE_PUBLISHABLE_KEY": key])
        }
        for url in ["", "https://", "http://auth.example.test", "https://user@auth.example.test",
                    origin + "/auth/v1", origin + "?q=1", origin + "#extra"] {
            precondition(make(url) == nil)
        }
        precondition(make(origin, key: "") == nil && make(origin, key: "wrong") == nil)
        let login = make(" \(origin)/ ")!
        let bundled = ["SUPABASE_URL": origin, "SUPABASE_PUBLISHABLE_KEY": AuthStub.key]
        let standalone = ProviderSignIn(environment: [:], bundleInfo: bundled)!
        precondition(ProviderSignIn(environment: [:]) == nil)
        precondition(ProviderSignIn(environment: ["SUPABASE_URL": ""], bundleInfo: bundled) == nil)
        precondition(ProviderSignIn(environment: ["SUPABASE_PUBLISHABLE_KEY": "wrong"], bundleInfo: bundled) == nil)
        precondition(ProviderSignIn(environment: ["SUPABASE_URL": origin],
                                    bundleInfo: ["SUPABASE_PUBLISHABLE_KEY": AuthStub.key]) != nil)
        precondition(ProviderSignIn(environment: ["SUPABASE_PUBLISHABLE_KEY": AuthStub.key],
                                    bundleInfo: ["SUPABASE_URL": origin + "/path"]) == nil)
        precondition(ProviderSignIn(environment: ["SUPABASE_URL": origin],
                                    bundleInfo: ["SUPABASE_PUBLISHABLE_KEY": "wrong"]) == nil)
        precondition(WelcomeProfile.guest.account.isEmpty && WelcomeProfile.guest.summaryAccess == nil)
        let failures: [Error] = [CancellationError(), ProviderSignIn.Failure.disabled(.apple),
                                 ProviderSignIn.Failure.callback, URLError(.notConnectedToInternet)]
        for error in failures {
            precondition(!ProviderSignIn.message(for: error).localizedCaseInsensitiveContains("guest"))
        }
        precondition(ProviderSignIn.scheme == "codes.rtmav.saunawise")

        for invalid in ["other://login?code=x", "https://sauna-wise.vercel.app/?code=x",
                        redirect + ".other?code=x", redirect + ":80?code=x", redirect + "/?code=x",
                        redirect + "/extra?code=x", redirect, redirect + "?code", redirect + "?code=",
                        redirect + "?code=%20", redirect + "?code=x%0A", redirect + "?code=x&code=y",
                        redirect + "?error=access_denied", redirect + "?code=x#error=access_denied",
                        redirect + "?code=x#access_token=test", redirect + "?error_description=test&code=x"] {
            AuthStub.settings()
            do {
                _ = try await login.signIn(.google, hostedSummaries: true, session: session) { _ in URL(string: invalid)! }
                fatalError("Accepted invalid callback")
            } catch ProviderSignIn.Failure.callback {}
        }

        for provider in ProviderSignIn.Provider.allCases {
            AuthStub.settings(200, #"{"external":{"apple":\#(provider != .apple),"google":\#(provider != .google)}}"#)
            do {
                _ = try await standalone.signIn(provider, hostedSummaries: true, session: session) { _ in
                    fatalError("Opened browser")
                }
                fatalError("Accepted disabled provider")
            } catch {
                let message = ProviderSignIn.message(for: error)
                precondition(message.contains("\(provider.rawValue.capitalized) sign-in is not enabled"))
                precondition(message.contains("Try the other sign-in option"))
            }
        }

        // A browser may still deliver a callback after its enclosing task was canceled.
        AuthStub.settings()
        let canceled = Task {
            try await login.signIn(.google, hostedSummaries: true, session: session) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return URL(string: redirect + "?code=late")!
            }
        }
        do {
            _ = try await canceled.value
            fatalError("Accepted a late callback")
        } catch is CancellationError {}

        var challenges = Set<String>()
        func checkAuthorization(_ url: URL, _ provider: ProviderSignIn.Provider) -> String {
            precondition(url.absoluteString.hasPrefix(origin + "/auth/v1/authorize?"))
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value!) })
            precondition(values.count == 4 && values["provider"] == provider.rawValue && values["redirect_to"] == redirect)
            precondition(values["code_challenge_method"] == "s256")
            let challenge = values["code_challenge"]!
            precondition(challenges.insert(challenge).inserted)
            return challenge
        }

        func attempt(_ provider: ProviderSignIn.Provider, hosted: Bool = true, status: Int = 200,
                     body: String) async throws -> WelcomeProfile {
            AuthStub.settings()
            return try await login.signIn(provider, hostedSummaries: hosted, session: session) { url in
                let code = UUID().uuidString
                AuthStub.exchange(code: code, challenge: checkAuthorization(url, provider), status: status, body: body)
                return URL(string: redirect + "?code=" + code.replacingOccurrences(of: "-", with: "%2D"))!
            }
        }

        for provider in [ProviderSignIn.Provider.google, .apple] {
            AuthStub.settings()
            do {
                _ = try await login.signIn(provider, hostedSummaries: true, session: session) { url in
                    _ = checkAuthorization(url, provider)
                    throw ASWebAuthenticationSessionError(.canceledLogin)
                }
                fatalError("Ignored browser cancellation")
            } catch {
                precondition(ProviderSignIn.message(for: error).contains("canceled"))
            }

            do {
                _ = try await attempt(provider, status: 422, body: #"{"error_code":"flow_state_expired"}"#)
                fatalError("Accepted expired code")
            } catch ProviderSignIn.Failure.callback {}

            let id = UUID()
            let access = UUID().uuidString
            let success = #"{"user":{"id":"\#(id.uuidString.lowercased())"},"access_token":"\#(access)","refresh_token":"discard"}"#
            for hosted in [true, false] {
                let selected = try await attempt(provider, hosted: hosted, body: success)
                precondition(selected.account == id.uuidString && selected.summaryAccess == (hosted ? access : nil))
            }
        }

        let id = UUID().uuidString
        for (status, body) in [(400, #"{"error_description":"test-only"}"#), (404, ""), (307, ""), (500, "test-only"),
                               (200, #"{"user":{"id":"invalid"},"access_token":"test-only"}"#),
                               (200, #"{"user":{"id":"\#(id)","is_anonymous":true},"access_token":"test-only"}"#),
                               (200, #"{"user":{"id":"\#(id)"}}"#),
                               (200, #"{"user":{"id":"\#(id)"},"access_token":" "}"#)] {
            do {
                _ = try await attempt(.google, status: status, body: body)
                fatalError("Selected a profile from a failed exchange")
            } catch {
                if status == 307 { precondition((error as? URLError)?.code == .badServerResponse) }
                let message = ProviderSignIn.message(for: error)
                precondition(!message.contains("test-only") && message.lowercased().contains("try again"))
            }
        }
        let browserError = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "test-only"])
        precondition(!ProviderSignIn.message(for: browserError).contains("test-only"))
        print("Native sign-in checks passed")
    }
}
