#if os(iOS) || os(macOS)
import Foundation

// The production service accepts a short-lived Supabase session. The simulator
// may reach the Mac's loopback listener, which must never receive that token.
struct CloudSummary {
    enum Failure: Error, Equatable {
        case signIn, offline, limited, unconfigured, unverified, unavailable

        var message: String {
            switch self {
            case .signIn: "Sign in again to request a cloud summary."
            case .offline: "Reconnect to the internet, then send the timing again."
            case .limited: "Wait a minute before requesting another summary."
            case .unconfigured: "Cloud summaries aren’t enabled on this server. Try on-device AI or contact support."
            case .unverified: "We couldn’t verify the AI summary against your timing. Try again."
            case .unavailable: "Cloud summary unavailable. Check your connection and try again later."
            }
        }
    }
    let endpoint: URL
    let local: Bool

    init?(origin: String?) {
        guard let origin, let url = URL(string: origin, encodingInvalidCharacters: false),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              let host = url.host, !host.isEmpty, url.path.isEmpty || url.path == "/" else { return nil }
        local = origin == "http://127.0.0.1:8787"
        guard url.scheme == "https" || local else { return nil }
        endpoint = url.appending(path: "api/summary")
    }

    // A developer can explicitly pair another deployment with its own login.
    // Never forward a different project's session to the production default.
    static func resolve(origin: String?, authEndpoint: URL?, simulator: Bool) -> CloudSummary? {
        if let origin { return CloudSummary(origin: origin) }
        if simulator { return CloudSummary(origin: "http://127.0.0.1:8787") }
        guard let authEndpoint, authEndpoint.scheme == "https",
              authEndpoint.host?.lowercased() == "mqkpbgpjmdvhooxtstqz.supabase.co",
              (authEndpoint.port ?? 443) == 443 else { return nil }
        return CloudSummary(origin: "https://sauna-wise.vercel.app")
    }

    static let configured: CloudSummary? = {
        let origin = ProcessInfo.processInfo.environment["SAUNAWISE_SUMMARY_ORIGIN"]
        #if targetEnvironment(simulator)
        return resolve(origin: origin, authEndpoint: nil, simulator: true)
        #elseif os(iOS)
        return resolve(origin: origin, authEndpoint: ProviderSignIn()?.endpoint, simulator: false)
        #else
        return CloudSummary(origin: origin)
        #endif
    }()

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let transport = URLSession(configuration: .ephemeral)

    func request(_ analysis: RecapAnalysis, token: String?, session: URLSession = Self.transport) async throws -> String {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 16)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !local {
            guard let token, !token.isEmpty else { throw Failure.signIn }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        struct Timing: Encodable {
            let mode: String
            let durationSeconds: Int
            let previousAverageSeconds: Int?
        }
        request.httpBody = try JSONEncoder().encode(Timing(mode: analysis.mode, durationSeconds: analysis.seconds,
                                                           previousAverageSeconds: analysis.averageSeconds))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: NoRedirect())
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            throw Failure.offline
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 401: throw Failure.signIn
        case 422: throw Failure.unverified
        case 429: throw Failure.limited
        case 503: throw Failure.unconfigured
        case 200: break
        default: throw Failure.unavailable
        }
        struct Reply: Decodable { let summary: String }
        guard let result = try? JSONDecoder().decode(Reply.self, from: data),
              let checked = await analysis.summary(using: { _ in result.summary }) else { throw Failure.unverified }
        return checked
    }
}

#if os(iOS)
import SwiftUI
private struct SummaryAccessKey: EnvironmentKey {
    static let defaultValue: String? = nil
}
extension EnvironmentValues {
    var summaryAccess: String? {
        get { self[SummaryAccessKey.self] }
        set { self[SummaryAccessKey.self] = newValue }
    }
}
#endif
#endif
