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
    private var recovery: Recovery?
    private var metrics: Metrics?

    init(_ analysis: RecapAnalysis, heartRate: SummaryHeartRate? = nil) {
        mode = analysis.mode
        durationSeconds = analysis.seconds
        previousAverageSeconds = analysis.averageSeconds
        self.heartRate = heartRate
    }

    init(_ analysis: RecapAnalysis, record: Session, pulse: RecapPulse, readiness: NextDayReadiness? = nil) {
        self.init(analysis, heartRate: pulse.heartRate)
        if let hrr = pulse.recovery, let drop = hrr.dropBPM, hrr.peakBPM == pulse.heartRate?.peakBPM {
            recovery = Recovery(peakBPM: hrr.peakBPM, tenMinuteBPM: hrr.tenMinuteBPM,
                                tenMinuteSeconds: hrr.tenMinuteSeconds, thirtyMinuteBPM: hrr.thirtyMinuteBPM,
                                thirtyMinuteSeconds: hrr.thirtyMinuteSeconds, dropBPM: drop)
        }
        metrics = Metrics(record: record, pulse: pulse, readiness: readiness)
    }

    private struct Recovery: Encodable, Hashable, Sendable {
        let peakBPM: Int
        let tenMinuteBPM, tenMinuteSeconds, thirtyMinuteBPM, thirtyMinuteSeconds: Int?
        let dropBPM: Int
    }

    // Deliberate allowlist. No venue names, notes, raw temperatures, mood tags,
    // workout timestamps or readiness dates belong in a summary request.
    private struct Metrics: Encodable, Hashable, Sendable {
        let humidityPct, strainIndex, estimatedFluidML: Int
        let strainLabel, electrolyteTier: String
        let workoutCategory: String?
        let minutesSinceWorkout, hypertrophyAlert: Int?
        let transitionLagSeconds: Int?
        let endingModality: String?
        let respiratoryRate, skinTemperatureDeltaC: Double?
        let manualAverageBPM, thermalComfort, sleepQuality, soreness, moodEnergy: Int?

        init(record: Session, pulse: RecapPulse, readiness: NextDayReadiness?) {
            let thermal = record.thermalMetrics(averageBPM: pulse.heartRate?.averageBPM)
            humidityPct = record.effectiveHumidityPct
            strainIndex = thermal.strainIndex
            strainLabel = thermal.strainLabel
            estimatedFluidML = thermal.fluidML
            electrolyteTier = thermal.electrolyteTier.rawValue
            workoutCategory = pulse.postWorkout?.workoutType.rawValue
            minutesSinceWorkout = pulse.postWorkout?.minutesSinceWorkout
            hypertrophyAlert = pulse.postWorkout.map { $0.triggersHypertrophyAlert ? 1 : 0 }
            transitionLagSeconds = record.mode == .contrast && record.transitionLags != nil
                ? record.totalTransitionSeconds : nil
            endingModality = record.contrastEnding?.rawValue
            respiratoryRate = pulse.respiratoryRate.map { ($0 * 10).rounded() / 10 }
            skinTemperatureDeltaC = pulse.skinTemperatureDeltaC.map { ($0 * 100).rounded() / 100 }
            manualAverageBPM = pulse.heartRate == nil ? record.manualAverageBPM : nil
            thermalComfort = record.thermalComfort
            sleepQuality = readiness?.sleepQuality
            soreness = readiness?.soreness
            moodEnergy = readiness?.moodEnergy
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = try encoder.encode(self)
        guard body.count <= 8192, (0...86400).contains(durationSeconds),
              (0...86400).contains(previousAverageSeconds ?? 0) else { throw CloudSummary.Failure.unverified }
        return body
    }

    // Apply the same checks to network and cached summaries, including the
    // visible text after emphasis. Keep the original Markdown for rendering.
    func validated(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (160...12_000).contains(text.utf8.count),
              text.split(separator: "\n").filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).count >= 3,
              !text.unicodeScalars.contains(where: {
                  ($0 != "\n" && $0.properties.generalCategory == .control) || $0.properties.isBidiControl
              }) else { return nil }
        let lower = text.lowercased()
        let plain = lower.filter { !"*_`".contains($0) }
        guard accepts(lower), plain == lower || accepts(plain) else { return nil }
        return text
    }

    private func accepts(_ lower: String) -> Bool {
        let time = String(format: "%02d:%02d", durationSeconds / 60, durationSeconds % 60)
        let provider = #"\b(?:open[ -]*ai|gem(?:ma|ini)|(?:chat[ -]*)?gpt|anthropic|claude|deepseek|llama|mistral)(?:\b|[0-9])"#
        let internalTemperature = #"\b(?:core|internal)[\s-]+(?:body[\s-]+)?temp(?:erature)?s?\b"#
        let unsafe = #"[<>]|https?:|www\.|javascript:|data:|\]\s*[\[(:]|&(?:#\w+|[a-z][a-z0-9]+);"#
        guard lower.range(of: provider, options: .regularExpression) == nil,
              lower.range(of: internalTemperature, options: .regularExpression) == nil,
              lower.range(of: unsafe, options: .regularExpression) == nil,
              lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: mode))\\b", options: .regularExpression) != nil,
              lower.range(of: "(?:^|[^\\w:])\(time)(?:$|[^\\w:])", options: .regularExpression) != nil
        else { return false }
        let rates = [heartRate?.averageBPM, heartRate?.peakBPM, metrics?.manualAverageBPM].compactMap { $0 }
        if !rates.isEmpty {
            guard lower.range(of: "\\bbpm\\b", options: .regularExpression) != nil else { return false }
            for rate in rates {
                guard lower.range(of: "\\b\(rate)\\b", options: .regularExpression) != nil else { return false }
            }
        }
        return true
    }
}

struct CloudSummary: Sendable {
    enum Failure: Error, Equatable {
        case signIn, offline, limited, unconfigured, unverified, unavailable

        var message: String {
            switch self {
            case .signIn: "Sign in again for an AI summary."
            case .offline: "Reconnect to the internet and try again."
            case .limited: "Wait a minute before requesting another AI summary."
            case .unconfigured: "AI summary isn’t configured for this account."
            case .unverified: "We couldn’t verify this AI summary. Try again."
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
