import Foundation

@MainActor private final class MemoryStore: AuthSessionStore {
    enum Failure: Error { case locked }
    var data: Data?
    var locked = false
    var onSave: (() -> Void)?

    func load() throws -> Data? {
        if locked { throw Failure.locked }
        return data
    }
    func save(_ data: Data) throws {
        if locked { throw Failure.locked }
        self.data = data
        onSave?()
    }
    func clear() throws {
        if locked { throw Failure.locked }
        data = nil
    }
}

private final class RefreshStub: URLProtocol {
    static let origin = "https://auth.example.test"
    static let key = "sb_publishable_" + UUID().uuidString
    @MainActor static var respond: (@MainActor (RefreshStub) async -> Void)?

    @MainActor static func expect(_ token: String, reply: @escaping @MainActor (RefreshStub) async -> Void) {
        precondition(respond == nil)
        respond = { stub in
            let request = stub.request
            precondition(request.url?.absoluteString == origin + "/auth/v1/token?grant_type=refresh_token")
            precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "apikey") == key)
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil && !request.httpShouldHandleCookies)
            let stream = request.httpBodyStream ?? InputStream(data: request.httpBody!)
            stream.open()
            defer { stream.close() }
            let payload = try! JSONSerialization.jsonObject(with: stream) as! [String: String]
            precondition(payload == ["refresh_token": token])
            await reply(stub)
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Task { @MainActor in
            guard let respond = Self.respond else { fatalError("Unexpected refresh") }
            Self.respond = nil
            await respond(self)
        }
    }

    func finish(_ status: Int, _ body: String) {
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

@main struct AuthSessionChecks {
    @MainActor static func main() async throws {
        let provider = ProviderSignIn(environment: [:], bundleInfo: [
            "SUPABASE_URL": RefreshStub.origin, "SUPABASE_PUBLISHABLE_KEY": RefreshStub.key
        ])!
        let bundle = "codes.rtmav.SaunaWise"
        let production = KeychainAuthSessionStore(endpoint: provider.endpoint, bundleID: bundle)
        let dev = KeychainAuthSessionStore(endpoint: provider.endpoint, bundleID: bundle + ".dev")
        precondition(production.service != dev.service)
        for (origin, same) in [("AUTH.example.test:443/", true), ("other.example.test", false),
                               ("auth.example.test:8443", false)] {
            let other = KeychainAuthSessionStore(endpoint: URL(string: "https://" + origin)!, bundleID: bundle)
            precondition((production.account == other.account) == same)
        }

        let id = UUID()
        let now = Date()
        let access = UUID().uuidString
        let refresh = UUID().uuidString
        let login = """
        {"access_token":"\(access)", "refresh_token":"\(refresh)", "expires_in":3600,
         "provider_token":"discard-me", "user":{"id":"\(id.uuidString.lowercased())","email":"a@example.test",
         "user_metadata":{"full_name":"Test Person", "name":"Secondary", "other":true}}}
        """
        let valid = try AuthSession.decode(Data(login.utf8), provider: .apple, now: now)
        precondition(valid.userID == id && valid.provider == .apple && valid.accessToken == access)
        precondition(valid.refreshToken == refresh && valid.email == "a@example.test" && valid.displayName == "Test Person")
        precondition(valid.timeUntilRefresh(at: now) == 3540)
        precondition(valid.timeUntilRefresh(at: now.addingTimeInterval(3540)) == 0)
        let expired = try AuthSession.decode(Data(login.utf8), provider: .google, now: now.addingTimeInterval(-7200))
        let soon = try AuthSession.decode(Data(login.utf8), provider: .apple, now: now.addingTimeInterval(-3570))
        precondition(expired.expiresAt < now && soon.expiresAt > now && soon.timeUntilRefresh(at: now) < 0)
        for malformed in [login.replacingOccurrences(of: refresh, with: ""),
                          login.replacingOccurrences(of: access, with: "bad token"),
                          login.replacingOccurrences(of: "expires_in", with: "missing")] {
            precondition((try? AuthSession.decode(Data(malformed.utf8), provider: .google)) == nil)
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefreshStub.self]
        let transport = URLSession(configuration: configuration)
        defer { transport.invalidateAndCancel() }
        let store = MemoryStore()
        func launch() async throws -> AuthSessionManager {
            let auth = AuthSessionManager(provider: provider, store: store, transport: transport)
            try await auth.restore()
            return auth
        }
        let first = try await launch()
        precondition(first.session == nil)
        try await first.signIn(valid)
        precondition(!String(decoding: store.data!, as: UTF8.self).contains("discard-me"))
        let restored = try await launch()
        precondition(restored.session == valid)
        await restored.refreshIfNeeded() // A valid session must not send a request.
        try await restored.signOut()
        let signedOut = try await launch()
        precondition(restored.session == nil && store.data == nil && signedOut.session == nil)

        // Foreground maintenance refreshes early even if the view disappears during the request.
        try await signedOut.signIn(soon)
        let active = try await launch()
        let newAccess = UUID().uuidString
        let rotated = UUID().uuidString
        let deadline = Int(now.timeIntervalSince1970) + 3600
        let success = """
        {"access_token":"\(newAccess)","refresh_token":"\(rotated)","expires_at":\(deadline),
         "expires_in":5,"user":{"id":"\(id.uuidString)","user_metadata":{"full_name":false}}}
        """
        let loop = Task { await active.maintainSession() }
        RefreshStub.expect(refresh) { stub in
            loop.cancel()
            stub.finish(200, success)
        }
        await loop.value
        let renewed = active.session!
        precondition(renewed.accessToken == newAccess && renewed.refreshToken == rotated)
        precondition(renewed.expiresAt.timeIntervalSince1970 == Double(deadline))
        precondition(renewed.email == valid.email && renewed.displayName == valid.displayName && renewed.provider == .apple)
        let relaunched = try await launch()
        precondition(relaunched.session == renewed)

        // Expired credentials still restore the journal. Neither a network failure nor
        // an ambiguous response can invalidate a saved refresh token.
        try await relaunched.signIn(expired)
        let offline = try await launch()
        let saved = store.data
        precondition(offline.session == expired)
        RefreshStub.expect(refresh) { stub in
            stub.client!.urlProtocol(stub, didFailWithError: URLError(.notConnectedToInternet))
        }
        await offline.refreshIfNeeded()
        precondition(offline.session == expired && store.data == saved)
        for (status, body) in [(400, "{}"), (401, #"{"error":"invalid_api_key"}"#),
                               (429, #"{"error":"invalid_grant"}"#), (503, #"{"error":"invalid_grant"}"#),
                               (307, ""), (200, "{}"),
                               (200, success.replacingOccurrences(of: id.uuidString, with: UUID().uuidString))] {
            RefreshStub.expect(refresh) { $0.finish(status, body) }
            await offline.refreshIfNeeded()
            precondition(offline.session == expired && store.data == saved)
        }

        // Multiple wakes share one refresh. If Keychain is locked during rotation,
        // retry the write with the newer token instead of refreshing the old one again.
        store.locked = true
        RefreshStub.expect(refresh) { $0.finish(200, success) }
        async let one: Void = offline.refreshIfNeeded()
        async let two: Void = offline.refreshIfNeeded()
        _ = await (one, two)
        precondition(offline.session?.refreshToken == rotated && offline.message != nil && store.data == saved)
        store.locked = false
        let retry = Task { await offline.maintainSession() }
        store.onSave = { retry.cancel() }
        await retry.value
        store.onSave = nil
        let recovered = try await launch()
        precondition(offline.message == nil && recovered.session == offline.session && recovered.session?.provider == .google)

        for (status, body) in [(400, #"{"error":"invalid_grant","code":400}"#),
                               (401, #"{"error_code":"refresh_token_not_found"}"#),
                               (400, #"{"code":"refresh_token_already_used"}"#),
                               (403, #"{"error_code":"session_expired"}"#),
                               (401, #"{"error_code":"session_not_found"}"#)] {
            try await recovered.signIn(expired)
            RefreshStub.expect(refresh) { $0.finish(status, body) }
            await recovered.refreshIfNeeded()
            precondition(recovered.session == nil && store.data == nil && recovered.message != nil)
        }

        // A late rotation must not resurrect a signed-out account.
        try await recovered.signIn(expired)
        RefreshStub.expect(refresh) {
            $0.finish(200, success)
            try! await recovered.signOut()
        }
        await recovered.refreshIfNeeded()
        precondition(recovered.session == nil && store.data == nil && recovered.message == nil)

        try await recovered.signIn(valid)
        store.locked = true
        do { try await recovered.signOut(); fatalError("Ignored failed deletion") } catch MemoryStore.Failure.locked {}
        precondition(recovered.session == nil && recovered.needsClear)
        do { _ = try await launch(); fatalError("Ignored unreadable store") } catch MemoryStore.Failure.locked {}
        store.locked = false
        try await recovered.restore()
        precondition(recovered.session == nil)
        try await recovered.signOut()
        precondition(!recovered.needsClear && store.data == nil)
        store.data = Data("corrupt".utf8)
        do { _ = try await launch(); fatalError("Accepted corrupt session") } catch is DecodingError {}
        precondition(RefreshStub.respond == nil)
        print("Persistent session, refresh and sign-out checks passed")
    }
}
