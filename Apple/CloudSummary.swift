#if os(iOS) || os(macOS)
import Foundation

// The production service accepts a short-lived Supabase session. The simulator
// may reach the Mac's loopback listener, which must never receive that token.
struct CloudSummary {
    enum Failure: Error { case signIn, unavailable, limited }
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

    static let configured: CloudSummary? = {
        var origin = ProcessInfo.processInfo.environment["SAUNAWISE_SUMMARY_ORIGIN"]
        #if targetEnvironment(simulator)
        if origin == nil { origin = "http://127.0.0.1:8787" }
        #endif
        return CloudSummary(origin: origin)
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
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        switch (response as? HTTPURLResponse)?.statusCode {
        case 401: throw Failure.signIn
        case 429: throw Failure.limited
        case 200: break
        default: throw Failure.unavailable
        }
        struct Reply: Decodable { let summary: String }
        let result = try JSONDecoder().decode(Reply.self, from: data)
        guard let checked = await analysis.summary(using: { _ in result.summary }) else { throw Failure.unavailable }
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
