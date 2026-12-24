#if os(iOS) || os(macOS)
import Combine
import Foundation
import Security

struct AuthSession: Codable, Equatable {
    let userID: UUID
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let email: String?
    let displayName: String?
    let provider: ProviderSignIn.Provider

    func timeUntilRefresh(at now: Date) -> TimeInterval {
        expiresAt.timeIntervalSince(now) - 60
    }

    // Decode only the fields we need. In particular, don't persist OAuth provider tokens.
    static func decode(_ data: Data, provider: ProviderSignIn.Provider, previous: AuthSession? = nil,
                       now: Date = Date()) throws -> AuthSession {
        struct Response: Decodable {
            struct User: Decodable {
                struct Metadata: Decodable {
                    let name: String?
                    private enum Keys: CodingKey { case fullName, name, displayName }

                    init(from decoder: Decoder) {
                        // Provider metadata is user-editable. Unexpected values don't invalidate credentials.
                        let fields = try? decoder.container(keyedBy: Keys.self)
                        name = [Keys.fullName, .name, .displayName]
                            .compactMap { try? fields?.decode(String.self, forKey: $0) }
                            .first { !$0.isEmpty }
                    }
                }
                let id: UUID
                let isAnonymous: Bool?
                let email: String?
                let userMetadata: Metadata?
            }
            let user: User
            let accessToken: String
            let refreshToken: String
            let expiresAt: TimeInterval?
            let expiresIn: TimeInterval?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(Response.self, from: data)
        let user = response.user
        let expiration = response.expiresAt.map(Date.init(timeIntervalSince1970:))
            ?? response.expiresIn.map(now.addingTimeInterval)
        guard let expiration, user.isAnonymous != true, previous == nil || previous?.userID == user.id,
              [response.accessToken, response.refreshToken].allSatisfy({ token in
                  !token.isEmpty && token.utf8.allSatisfy { (0x21...0x7E).contains($0) }
              }) else { throw URLError(.cannotParseResponse) }
        return AuthSession(userID: user.id, accessToken: response.accessToken, refreshToken: response.refreshToken,
                           expiresAt: expiration, email: user.email ?? previous?.email,
                           displayName: user.userMetadata?.name ?? previous?.displayName,
                           provider: provider)
    }
}

extension ProviderSignIn {
    func refresh(_ current: AuthSession, session: URLSession) async throws -> AuthSession {
        let url = endpoint.appending(path: "token").appending(queryItems: [
            URLQueryItem(name: "grant_type", value: "refresh_token")
        ])
        let data = try await send(url, body: ["refresh_token": current.refreshToken], session: session)
        return try AuthSession.decode(data, provider: current.provider, previous: current)
    }
}

protocol AuthSessionStore: Sendable {
    func load() async throws -> Data?
    func save(_ data: Data) async throws
    func clear() async throws
}

// Serialize the blocking Security calls away from the UI. No actor method suspends
// between looking up a record and modifying it.
actor KeychainAuthSessionStore: AuthSessionStore {
    private struct Failure: Error { let status: OSStatus }
    let service: String
    let account: String

    init(endpoint: URL, bundleID: String = Bundle.main.bundleIdentifier ?? "codes.rtmav.SaunaWise") {
        service = bundleID + ".auth"
        // ProviderSignIn accepts HTTPS origins only. Never send another project's refresh token.
        account = (endpoint.host ?? "").lowercased() + ":" + String(endpoint.port ?? 443)
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func load() throws -> Data? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw Failure(status: status) }
        return data
    }

    func save(_ data: Data) throws {
        try Task.checkCancellation()
        let values: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        // Update the entire record in place so rotation cannot leave a gap between delete and add.
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}

@MainActor final class AuthSessionManager: ObservableObject {
    let provider: ProviderSignIn?
    @Published private(set) var session: AuthSession? {
        didSet {
            #if os(iOS)
            // Switch the delivery destination synchronously with sign-in,
            // restoration, sign-out and revocation, even with no dashboard.
            if oldValue?.userID != session?.userID {
                JournalStore.activate(account: session?.userID.uuidString ?? "", sync: SupabaseSync(auth: self))
            }
            #endif
        }
    }
    @Published private(set) var message: String?
    @Published private(set) var needsClear = false
    private let store: AuthSessionStore?
    private let transport: URLSession
    private var refreshing: Task<Void, Never>?
    private var needsSave = false
    private var generation = 0

    init(provider: ProviderSignIn? = ProviderSignIn(), store: AuthSessionStore? = nil,
         transport: URLSession = ProviderSignIn.transport) {
        self.provider = provider
        self.store = store ?? provider.map { KeychainAuthSessionStore(endpoint: $0.endpoint) }
        self.transport = transport
    }

    // Install the account before any network work, even if the access token expired offline.
    func restore() async throws {
        let expected = generation
        guard !needsClear, session == nil, let data = try await store?.load(), expected == generation else { return }
        session = try JSONDecoder().decode(AuthSession.self, from: data)
    }

    func signIn(_ login: AuthSession) async throws {
        guard let store else { throw URLError(.badURL) }
        reset()
        let expected = generation
        try await store.save(JSONEncoder().encode(login))
        guard expected == generation else { return }
        session = login
    }

    func signOut() async throws {
        reset()
        let expected = generation
        do {
            try await store?.clear()
        } catch {
            guard expected == generation else { return }
            needsClear = true
            throw error
        }
    }

    private func reset() {
        generation += 1
        refreshing?.cancel()
        refreshing = nil
        needsSave = false
        needsClear = false
        message = nil
        session = nil
    }

    // While the scene is active, wake one minute early. Retry transient failures without
    // taking away the local journal or busy-looping on a token that already expired.
    func maintainSession() async {
        while !Task.isCancelled, session != nil {
            await refreshIfNeeded()
            guard let session else { return }
            let remaining = session.timeUntilRefresh(at: Date())
            let delay = needsSave || remaining <= 0 ? 30 : min(remaining, 3600)
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    func refreshIfNeeded(force: Bool = false) async {
        if let refreshing { return await refreshing.value }
        guard let provider, let current = session else { return }
        let due = force || current.timeUntilRefresh(at: Date()) <= 0
        guard due || needsSave else { return }
        // A refresh token rotates on use. Share a single request across foreground events,
        // let it finish after scene cancellation, and discard its result after sign-out.
        let task = Task {
            defer { if !Task.isCancelled { refreshing = nil } }
            if needsSave { await saveRotation(current) }
            guard due, !Task.isCancelled else { return }
            do {
                let updated = try await provider.refresh(current, session: transport)
                guard !Task.isCancelled else { return }
                session = updated
                await saveRotation(updated)
            } catch ProviderSignIn.Failure.server(let status, let code?) where
                [400, 401, 403, 404, 422].contains(status) && ProviderSignIn.revokedCodes.contains(code) {
                guard !Task.isCancelled else { return }
                do {
                    try await signOut()
                    guard session == nil else { return }
                    message = "Your session expired. Sign in again."
                } catch {
                    message = "Your session expired. Couldn’t remove the saved login."
                }
            } catch {
                // Offline, throttling, redirects and ambiguous responses cannot prove revocation.
            }
        }
        refreshing = task
        await task.value
    }

    private func saveRotation(_ updated: AuthSession) async {
        let expected = generation
        do {
            try await store?.save(JSONEncoder().encode(updated))
            guard expected == generation else { return }
            needsSave = false
            message = nil
        } catch {
            guard expected == generation else { return }
            // Keep the newer refresh token in memory and retry the write on the next wake.
            needsSave = true
            message = "Couldn’t save the renewed session. We’ll retry."
        }
    }
}
#endif
