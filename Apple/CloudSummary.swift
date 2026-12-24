#if os(iOS) || os(macOS)
import CryptoKit
import Foundation

// Only these fields cross the network. The session and account IDs are used
// by the local cache, never encoded with the summary facts.
struct SummaryRequest: Encodable, Hashable, Sendable {
    let mode: String
    let durationSeconds: Int
    let previousAverageSeconds: Int?
    let heartRate: SummaryHeartRate?

    init(_ analysis: RecapAnalysis, heartRate: SummaryHeartRate? = nil) {
        mode = analysis.mode
        durationSeconds = analysis.seconds
        previousAverageSeconds = analysis.averageSeconds
        self.heartRate = heartRate
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = try encoder.encode(self)
        guard body.count <= 8192, (0...86400).contains(durationSeconds),
              (0...86400).contains(previousAverageSeconds ?? 0) else { throw CloudSummary.Failure.unverified }
        return body
    }

    // Same plain-text, mode and clock checks as the Go service. Interpret no
    // markup or links, including when reading previously cached responses.
    func validated(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let time = String(format: "%02d:%02d", durationSeconds / 60, durationSeconds % 60)
        let lower = text.lowercased()
        guard (160...12_000).contains(text.utf8.count),
              text.split(separator: "\n").filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).count >= 3,
              lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: mode))\\b", options: .regularExpression) != nil,
              lower.range(of: "(?:^|[^\\w:])\(time)(?:$|[^\\w:])", options: .regularExpression) != nil,
              !["<", ">", "http:", "https:", "www.", "javascript:", "data:"].contains(where: lower.contains),
              !text.unicodeScalars.contains(where: {
                  ($0 != "\n" && $0.properties.generalCategory == .control) || $0.properties.isBidiControl
              }) else { return nil }
        if let heartRate {
            for value in ["bpm", String(heartRate.averageBPM), String(heartRate.peakBPM)] {
                guard lower.range(of: "\\b\(value)\\b", options: .regularExpression) != nil else { return nil }
            }
        }
        return text
    }
}

struct CloudSummary: Sendable {
    enum Failure: Error, Equatable {
        case signIn, offline, limited, unconfigured, unverified, unavailable

        var message: String {
            switch self {
            case .signIn: "Sign in again for an AI summary."
            case .offline: "Reconnect to the internet and try again."
            case .limited: "Wait a minute before requesting another summary."
            case .unconfigured: "AI summaries aren’t configured for this account."
            case .unverified: "We couldn’t verify this summary. Try again."
            case .unavailable: "AI summary unavailable. Try again later."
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
        if let origin {
            guard let service = CloudSummary(origin: origin), simulator || !service.local else { return nil }
            return service
        }
        guard let authEndpoint, authEndpoint.scheme == "https",
              authEndpoint.host?.lowercased() == "mqkpbgpjmdvhooxtstqz.supabase.co",
              (authEndpoint.port ?? 443) == 443 else { return nil }
        return CloudSummary(origin: "https://sauna-wise.vercel.app")
    }

    #if os(iOS)
    static let configured = resolve(origin: ProcessInfo.processInfo.environment["SAUNAWISE_SUMMARY_ORIGIN"],
                                    authEndpoint: ProviderSignIn()?.endpoint,
                                    simulator: isSimulator)
    private static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }
    #endif

    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static let transport: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForResource = 80
        return URLSession(configuration: configuration)
    }()

    func request(_ input: SummaryRequest, token: String?, session: URLSession = Self.transport) async throws -> String {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 75)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !local {
            guard let token, !token.isEmpty, token.utf8.count <= 8185,
                  token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Failure.signIn }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try input.encoded()
        var data = Data()
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
            defer { bytes.task.cancel() }
            switch (response as? HTTPURLResponse)?.statusCode {
            case 401: throw Failure.signIn
            case 422: throw Failure.unverified
            case 429: throw Failure.limited
            case 503: throw Failure.unconfigured
            case 200: break
            default: throw Failure.unavailable
            }
            let limit = 64 * 1024
            guard response.expectedContentLength <= limit else { throw Failure.unverified }
            for try await byte in bytes {
                guard data.count < limit else { throw Failure.unverified }
                data.append(byte)
            }
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            throw Failure.offline
        }
        struct Reply: Decodable { let summary: String }
        guard let result = try? JSONDecoder().decode(Reply.self, from: data),
              let checked = input.validated(result.summary) else { throw Failure.unverified }
        return checked
    }
}

// The actor owns the request so closing a sheet cannot cancel another reader's
// request or lose a completed response. No credentials or raw readings persist.
actor SummaryCache {
    static let shared = SummaryCache()
    private let directory: URL
    private var inFlight = [String: Task<String, Error>]()
    private var memory = [String: String]()

    init(directory: URL = .applicationSupportDirectory) {
        self.directory = directory.appendingPathComponent("SessionSummaries-v1", isDirectory: true)
    }

    func summary(id: UUID, account: String, input: SummaryRequest, service: CloudSummary,
                 token: String?, session: URLSession = CloudSummary.transport) async throws -> String {
        var hash = SHA256()
        hash.update(data: Data("\(account)\n\(service.endpoint.absoluteString)\n\(id.uuidString)\n".utf8))
        hash.update(data: try input.encoded())
        let key = hash.finalize().map { String(format: "%02x", $0) }.joined()
        if let cached = memory[key] { return cached }
        if let task = inFlight[key] { return try await task.value }
        let file = directory.appendingPathComponent(key)
        if let cached = try? String(contentsOf: file, encoding: .utf8),
           let checked = input.validated(cached) { return checked }

        let task = Task { try await service.request(input, token: token, session: session) }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let result = try await task.value
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var options: Data.WritingOptions = .atomic
            #if os(iOS)
            var folder = directory
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try folder.setResourceValues(attributes)
            options.insert(.completeFileProtection)
            #endif
            try Data(result.utf8).write(to: file, options: options)
        } catch {
            // Still show and reuse the successful result if storage is full.
            memory[key] = result
        }
        return result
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
