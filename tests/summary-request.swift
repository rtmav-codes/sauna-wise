import Foundation

private final class SummaryStub: URLProtocol {
    static var response: (URLRequest) -> (Int, String) = { _ in fatalError("Unexpected network access") }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (status, body) = Self.response(request)
        if status < 0 {
            client!.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: Data(body.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
}

private func checkThermalSummary() throws {
    let start = Date(timeIntervalSinceReferenceDate: 10_000)
    var record = Session(date: start, mode: .contrast, temperature: "185°F", humidityPct: 15,
                         venueName: "private venue", manualAverageBPM: 99, thermalComfort: 4, moodTag: "private mood")
    precondition(record.setContrastRounds([1060, 140], lags: [72], ending: .warmRest))
    record.intervals = record.manualIntervals
    let analysis = RecapAnalysis(record: record, history: [], format: RecapTests.clock)
    func reading(_ at: Date, bpm: Double) -> PulseReading {
        PulseReading(id: UUID(), sourceID: "private source", sourceName: "private watch", start: at,
                     end: at, bpm: bpm, count: 1, userEntered: false)!
    }
    let end = record.exposureEnd
    let samples = [reading(start, bpm: 80), reading(start + 60, bpm: 150), reading(end - 1, bpm: 100),
                   reading(end + 589, bpm: 98), reading(end + 1794, bpm: 81)]
    let workout = PostWorkoutContext(workoutType: .traditionalStrengthTraining, workoutEnd: start - 5400,
                                     sessionStart: start, mode: .contrast)
    let pulse = RecapPulse(record: record, readings: samples, cutoffs: nil, postWorkout: workout,
                           respiration: [(start, 18.5)], skinTemperatureDeltaC: -0.2)
    let readiness = NextDayReadiness(date: end + 86_400, sleepQuality: 5, soreness: 2, moodEnergy: 3)
    let input = SummaryRequest(analysis, record: record, pulse: pulse, readiness: readiness)
    let data = try input.encoded()
    let body = try JSONSerialization.jsonObject(with: data) as! NSDictionary
    let model = record.thermalMetrics(averageBPM: 110)
    let metrics: [String: Any] = [
        "humidityPct": 15, "strainIndex": model.strainIndex, "strainLabel": model.strainLabel,
        "estimatedFluidML": model.fluidML, "electrolyteTier": model.electrolyteTier.rawValue,
        "workoutCategory": "traditional_strength", "minutesSinceWorkout": 90, "hypertrophyAlert": 1,
        "transitionLagSeconds": 72, "endingModality": "warm_rest", "respiratoryRate": 18.5,
        "skinTemperatureDeltaC": -0.2, "thermalComfort": 4, "sleepQuality": 5, "soreness": 2, "moodEnergy": 3
    ]
    let recovery = ["peakBPM": 150, "tenMinuteBPM": 98, "tenMinuteSeconds": 589,
                    "thirtyMinuteBPM": 81, "thirtyMinuteSeconds": 1794, "dropBPM": 69]
    precondition(body.count == 5 && body["metrics"] as? NSDictionary == metrics as NSDictionary)
    precondition(body["recovery"] as? NSDictionary == recovery as NSDictionary)
    precondition(!String(decoding: data, as: UTF8.self).contains("private"))
    precondition(input != SummaryRequest(analysis, record: record, pulse: pulse))
    record.venueName = "changed private venue"
    record.moodTag = nil
    precondition(input == SummaryRequest(analysis, record: record, pulse: pulse, readiness: readiness))
    record.thermalComfort = 3
    precondition(input != SummaryRequest(analysis, record: record, pulse: pulse, readiness: readiness))
    let fallback = SummaryRequest(analysis, record: record, pulse: .empty)
    let manual = try JSONSerialization.jsonObject(with: fallback.encoded()) as! NSDictionary
    let fallbackMetrics = manual["metrics"] as! NSDictionary
    precondition(manual["heartRate"] == nil && manual["recovery"] == nil)
    precondition(fallbackMetrics["manualAverageBPM"] as? Int == 99 && fallbackMetrics["moodEnergy"] == nil)
    let text = """
    Session overview
    Your contrast session lasted 20:00. Your manual average was 99 BPM.

    Recovery
    Without a continuous trace or a post-session reading, there is no way to estimate a cooldown drop.
    """
    precondition(fallback.validated(text) == text)
    precondition(fallback.validated(text.replacingOccurrences(of: "99", with: "98")) == nil)
    print("Passed thermal summary fields, measured and manual pulse selection, privacy and cache invalidation")
}

func checkSummaryRequests(_ input: SummaryRequest, detailed: SummaryRequest, response: String) async throws {
    try checkThermalSummary()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SummaryStub.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    for origin in ["http://example.test", "http://127.0.0.1:1000", "https://name@example.test",
                   "https://example.test/api", "https://example.test?key=x", "https://example.test/#anything"] {
        precondition(CloudSummary(origin: origin) == nil)
    }
    let project = URL(string: "https://mqkpbgpjmdvhooxtstqz.supabase.co/auth/v1")!
    let other = URL(string: "https://other.supabase.co/auth/v1")!
    let remote = CloudSummary.resolve(origin: nil, authEndpoint: project, simulator: false)!
    precondition(remote.endpoint.absoluteString == "https://sauna-wise.vercel.app/api/summary")
    precondition(CloudSummary.resolve(origin: nil, authEndpoint: other, simulator: false) == nil)
    precondition(CloudSummary.resolve(origin: "http://example.test", authEndpoint: project, simulator: false) == nil)
    let override = CloudSummary.resolve(origin: "https://example.test", authEndpoint: other, simulator: false)!
    precondition(override.endpoint.absoluteString == "https://example.test/api/summary")
    let simulator = CloudSummary.resolve(origin: nil, authEndpoint: project, simulator: true)!
    precondition(simulator.endpoint == remote.endpoint)
    let localOrigin = "http://127.0.0.1:8787"
    precondition(CloudSummary.resolve(origin: localOrigin, authEndpoint: project, simulator: false) == nil)
    let local = CloudSummary.resolve(origin: localOrigin, authEndpoint: project, simulator: true)!
    precondition(local.local && local.endpoint.absoluteString == localOrigin + "/api/summary")

    for invalid in [nil, "", "line\nbreak"] {
        do {
            _ = try await remote.request(input, token: invalid, session: session)
            fatalError("Missing or invalid login")
        } catch CloudSummary.Failure.signIn {}
    }

    // Invoke the transport's actual redirect decision as well as testing a
    // final 307 below. URLProtocol fixtures don't follow redirects by default.
    let redirect = URLRequest(url: URL(string: "https://other.example.test")!)
    let response307 = HTTPURLResponse(url: remote.endpoint, statusCode: 307, httpVersion: nil, headerFields: nil)!
    let decision = await withCheckedContinuation { continuation in
        CloudSummary.NoRedirect().urlSession(session, task: session.dataTask(with: remote.endpoint),
            willPerformHTTPRedirection: response307, newRequest: redirect) { request in
                continuation.resume(returning: request)
            }
    }
    precondition(decision == nil)
    let token = UUID().uuidString
    let reply = String(decoding: try JSONEncoder().encode(["summary": response]), as: UTF8.self)
    for service in [local, remote] {
        for payload in [input, detailed] {
            SummaryStub.response = { req in
                precondition(req.url == service.endpoint && req.httpMethod == "POST" && !req.httpShouldHandleCookies)
                precondition(req.timeoutInterval >= 60)
                precondition(req.value(forHTTPHeaderField: "Content-Type") == "application/json")
                precondition(req.value(forHTTPHeaderField: "Authorization") == (service.local ? nil : "Bearer " + token))
                let stream = req.httpBodyStream ?? InputStream(data: req.httpBody!)
                stream.open()
                defer { stream.close() }
                let request = try! JSONSerialization.jsonObject(with: stream) as! NSDictionary
                var expected: [String: Any] = ["mode": "ice bath", "durationSeconds": 130, "previousAverageSeconds": 129]
                if payload.heartRate != nil {
                    expected["heartRate"] = [
                        "sampleCount": 3, "entryBPM": 84, "lowBPM": 84, "averageBPM": 104, "peakBPM": 127, "endBPM": 101,
                        "series": [[0, 84], [10, 127], [129, 101]], "zoneCutoffs": [100, 120], "zoneSeconds": [5, 0, 5],
                        "recoveryBPM": 89, "recoverySeconds": 60, "recentAverageBPM": 102, "recentPeakBPM": 118,
                        "recentCount": 1
                    ] as [String: Any]
                }
                precondition(request == expected as NSDictionary)
                return (200, reply)
            }
            let text = try await service.request(payload, token: token, session: session)
            precondition(text == response)
        }
    }
    let failures: [(Int, CloudSummary.Failure)] = [
        (-1, .offline), (307, .unavailable), (401, .signIn), (422, .unverified), (429, .limited),
        (502, .unavailable), (503, .unconfigured), (200, .unverified)
    ]
    for (status, failure) in failures {
        SummaryStub.response = { _ in (status, #"{"summary":"A different time of 42:00"}"#) }
        do {
            _ = try await remote.request(input, token: token, session: session)
            fatalError("Expected an actionable summary error")
        } catch let error as CloudSummary.Failure {
            precondition(error == failure && !error.message.isEmpty)
        }
    }
    SummaryStub.response = { _ in (200, reply + String(repeating: " ", count: 65_536)) }
    do {
        _ = try await remote.request(input, token: token, session: session)
        fatalError("Accepted oversized response")
    } catch CloudSummary.Failure.unverified {}
    print("Passed bounded native requests, Bearer auth, loopback isolation, no redirects and error handling")

    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    let account = UUID().uuidString
    let id = UUID()
    let cache = SummaryCache(directory: temp)
    let calls = RequestCount()
    SummaryStub.response = { _ in
        calls.increment()
        Thread.sleep(forTimeInterval: 0.025)
        return (200, reply)
    }
    async let first = cache.summary(id: id, account: account, input: detailed, service: remote, token: token, session: session)
    async let second = cache.summary(id: id, account: account, input: detailed, service: remote, token: token, session: session)
    let both = try await [first, second]
    precondition(both == [response, response] && calls.value == 1)
    let relaunched = SummaryCache(directory: temp)
    let previous = try await relaunched.summary(id: id, account: account, input: detailed,
                                                service: remote, token: UUID().uuidString, session: session)
    precondition(previous == response && calls.value == 1)
    _ = try await relaunched.summary(id: id, account: account, input: input, service: remote, token: token, session: session)
    _ = try await relaunched.summary(id: UUID(), account: account, input: detailed, service: remote, token: token, session: session)
    _ = try await relaunched.summary(id: id, account: UUID().uuidString, input: detailed, service: remote, token: token, session: session)
    let changed = SummaryRequest(RecapTests.example(.ice, 130, [120]), heartRate: detailed.heartRate)
    _ = try await relaunched.summary(id: id, account: account, input: changed, service: remote, token: token, session: session)
    precondition(calls.value == 5)

    // Leaving the recap while the response is pending must not throw away
    // the result or make a reopened sheet pay for another request.
    let closingID = UUID()
    let closing = Task {
        try await cache.summary(id: closingID, account: account, input: detailed, service: remote,
                                token: token, session: session)
    }
    for _ in 0..<200 where calls.value == 5 { try await Task.sleep(for: .milliseconds(10)) }
    precondition(calls.value == 6)
    closing.cancel()
    _ = try await closing.value
    let reopened = try await relaunched.summary(id: closingID, account: account, input: detailed,
                                                service: remote, token: token, session: session)
    precondition(reopened == response && calls.value == 6)
    let files = try FileManager.default.contentsOfDirectory(
        at: temp.appendingPathComponent("SessionSummaries-v1"), includingPropertiesForKeys: nil)
    precondition(files.count == 6)
    for file in files {
        let stored = try String(contentsOf: file, encoding: .utf8)
        precondition(file.lastPathComponent.count == 64 && stored == response)
        try Data("Corrupt".utf8).write(to: file)
    }
    let repaired = try await relaunched.summary(id: closingID, account: account, input: detailed,
                                                service: remote, token: token, session: session)
    precondition(repaired == response && calls.value == 7)
    // A failed generation should be retryable and must never poison the cache.
    let retryID = UUID()
    SummaryStub.response = { _ in (422, "") }
    do {
        _ = try await cache.summary(id: retryID, account: account, input: input, service: remote, token: token, session: session)
        fatalError("Expected invalid output")
    } catch CloudSummary.Failure.unverified {}
    SummaryStub.response = { _ in (200, reply) }
    let retried = try await cache.summary(id: retryID, account: account, input: input, service: remote, token: token, session: session)
    precondition(retried == response)
    print("Passed summary deduplication, cancellation, relaunch, isolation, content invalidation and retry")
}

private final class RequestCount {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
