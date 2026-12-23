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
        if status == 0 {
            client!.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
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
                                 ProviderSignIn.Failure.missingCode, URLError(.notConnectedToInternet)]
        for error in failures {
            precondition(!ProviderSignIn.message(for: error).localizedCaseInsensitiveContains("guest"))
        }
        precondition(ProviderSignIn.scheme == "codes.rtmav.saunawise")

        for valid in [redirect + "?code=a-b", redirect + "/?code=a%2Db",
                      redirect.uppercased() + "?code=a-b", redirect + "?code=a-b#",
                      redirect + "?code=a-b#_=_", redirect + "?code=a-b&",
                      redirect + "?code=a-b&sb_flow_id=flow",
                      redirect + "?extra=1&code=a-b&state=test#more=1", redirect + "#code=a-b",
                      redirect + "?state=test#?code=a%2Db&extra=test"] {
            let code = try ProviderSignIn.callbackCode(URL(string: valid)!)
            precondition(code == "a-b")
        }
        let invalidReturns: [(String, String)] = [
            ("other://login?code=x", "address"), ("https://sauna-wise.vercel.app/?code=x", "address"),
            (redirect + ".other?code=x", "address"), (redirect + ":80?code=x", "address"),
            (ProviderSignIn.scheme + "://user@login?code=x", "address"),
            (redirect + "/extra?code=x", "address"), (redirect, "missing"), (redirect + "?extra=1", "missing"),
            (redirect + "?code", "invalid"), (redirect + "?code=", "invalid"), (redirect + "?code=%20", "invalid"),
            (redirect + "?code=x%0A", "invalid"), (redirect + "?code=x&code=y", "duplicate"),
            (redirect + "?code=x#code=x", "duplicate"), (redirect + "?error=access_denied", "denied"),
            (redirect + "?code=x#error=access_denied", "denied"), (redirect + "?error=test-only", "provider"),
            (redirect + "?code=x#access_token=test-only", "token"), (redirect + "?code=x&refresh_token=test-only", "token"),
            (redirect + "?error_description=test-only&code=x", "provider"),
            (redirect + "#error_description=test-only", "provider"), (redirect + "?code=x#error_code=test-only", "provider")
        ]
        for (invalid, reason) in invalidReturns {
            AuthStub.settings()
            do {
                _ = try await login.signIn(.google, session: session) { _ in URL(string: invalid)! }
                fatalError("Accepted invalid callback")
            } catch {
                let message = ProviderSignIn.message(for: error)
                precondition(message.contains(reason) && !message.contains("test-only"))
            }
        }

        for provider in ProviderSignIn.Provider.allCases {
            AuthStub.settings(200, #"{"external":{"apple":\#(provider != .apple),"google":\#(provider != .google)}}"#)
            do {
                _ = try await standalone.signIn(provider, session: session) { _ in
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
            try await login.signIn(.google, session: session) { _ in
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

        let callback = SignInCallback()
        func attempt(_ provider: ProviderSignIn.Provider, status: Int = 200, body: String) async throws -> AuthSession {
            AuthStub.settings()
            return try await login.signIn(provider, session: session) { url in
                let code = UUID().uuidString
                AuthStub.exchange(code: code, challenge: checkAuthorization(url, provider), status: status, body: body)
                return try await callback.authenticate {
                    URL(string: redirect + "?code=" + code.replacingOccurrences(of: "-", with: "%2D"))!
                }
            }
        }

        for provider in [ProviderSignIn.Provider.google, .apple] {
            AuthStub.settings()
            do {
                _ = try await login.signIn(provider, session: session) { url in
                    _ = checkAuthorization(url, provider)
                    return try await callback.authenticate { throw ASWebAuthenticationSessionError(.canceledLogin) }
                }
                fatalError("Ignored browser cancellation")
            } catch {
                precondition(ProviderSignIn.message(for: error).contains("canceled"))
            }

            for (code, reason) in [("flow_state_expired", "expired"), ("flow_state_not_found", "already used"),
                                   ("bad_code_verifier", "match this attempt"), ("invalid_grant", "rejected")] {
                do {
                    _ = try await attempt(provider, status: 422, body: #"{"error_code":"\#(code)","msg":"test-only"}"#)
                    fatalError("Accepted rejected code")
                } catch {
                    let message = ProviderSignIn.message(for: error)
                    precondition(message.contains(reason) && !message.contains("test-only"))
                }
            }

            let id = UUID()
            let access = UUID().uuidString
            let success = #"{"user":{"id":"\#(id.uuidString.lowercased())"},"access_token":"\#(access)","refresh_token":"rotating","expires_in":3600}"#
            let signedIn = try await attempt(provider, body: success)
            precondition(signedIn.provider == provider && signedIn.refreshToken == "rotating")
            for hosted in [true, false] {
                let selected = WelcomeProfile.signedIn(signedIn, hostedSummaries: hosted)
                precondition(selected.account == id.uuidString && selected.summaryAccess == (hosted ? access : nil))
            }

            // Either the app URL or the sheet dismissal can arrive first. Only one exchange
            // should occur, using the original challenge, despite duplicate notifications.
            for dismissFirst in [true, false] {
                callback.open(URL(string: redirect + "?code=unsolicited")!)
                AuthStub.settings()
                let routed = try await login.signIn(provider, session: session) { url in
                    let code = UUID().uuidString
                    AuthStub.exchange(code: code, challenge: checkAuthorization(url, provider), status: 200, body: success)
                    let target = URL(string: redirect.uppercased() + "/?extra=1&code=" + code + "#")!
                    return try await callback.authenticate {
                        callback.open(URL(string: "other://login?code=wrong")!)
                        callback.open(URL(string: ProviderSignIn.scheme + "://other?code=wrong")!)
                        if dismissFirst {
                            Task { @MainActor in callback.open(target) }
                            throw ASWebAuthenticationSessionError(.canceledLogin)
                        }
                        callback.open(target)
                        callback.open(target)
                        return target
                    }
                }
                precondition(routed.userID == id && routed.provider == provider)
            }
        }

        // An old browser completion must never consume a subsequent attempt.
        let first = URL(string: redirect + "?code=first")!
        let second = URL(string: redirect + "?code=second")!
        var oldBrowser: CheckedContinuation<URL, Never>?
        let routed = try await callback.authenticate {
            await withCheckedContinuation { continuation in
                oldBrowser = continuation
                callback.open(first)
            }
        }
        precondition(routed == first)
        let retried = try await callback.authenticate {
            oldBrowser!.resume(returning: first)
            await Task.yield()
            return second
        }
        precondition(retried == second)

        // Cancelling the enclosing task must free the pending callback for the next attempt.
        let started = AsyncStream<Void>.makeStream()
        let pending = Task {
            try await callback.authenticate {
                started.continuation.yield()
                try await Task.sleep(for: .seconds(5))
                return first
            }
        }
        for await _ in started.stream { break }
        do {
            _ = try await callback.authenticate { second }
            fatalError("Replaced a pending callback")
        } catch ProviderSignIn.Failure.busy {}
        pending.cancel()
        do {
            _ = try await pending.value
            fatalError("Accepted a canceled sign-in")
        } catch is CancellationError {}

        do {
            _ = try await attempt(.google, status: 0, body: "")
            fatalError("Accepted a failed token request")
        } catch {
            precondition(ProviderSignIn.message(for: error).contains("connection"))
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
                let message = ProviderSignIn.message(for: error)
                precondition(!message.contains("test-only") && message.lowercased().contains("try again"))
                precondition(message.contains(status == 200 ? "invalid session" : "token exchange failed (HTTP \(status))"))
            }
        }
        let browserError = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "test-only"])
        precondition(!ProviderSignIn.message(for: browserError).contains("test-only"))
        print("Native sign-in checks passed")
    }
}
