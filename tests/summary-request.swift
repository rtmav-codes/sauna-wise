import Foundation
import CryptoKit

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

func checkSummaryRequests(_ analysis: RecapAnalysis) async throws {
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
    let local = CloudSummary.resolve(origin: nil, authEndpoint: project, simulator: true)!
    precondition(local.local && local.endpoint.absoluteString == "http://127.0.0.1:8787/api/summary")
    do {
        _ = try await remote.request(analysis, token: nil, session: session)
        fatalError("Missing login")
    } catch CloudSummary.Failure.signIn {}
    let token = UUID().uuidString
    for service in [local, remote] {
        let reply = "Your ice bath session lasted 02:10, which was 00:01 longer than your previous average of 02:09."
        SummaryStub.response = { req in
            precondition(req.url?.path == "/api/summary" && req.httpMethod == "POST" && !req.httpShouldHandleCookies)
            precondition(req.value(forHTTPHeaderField: "Authorization") == (service.local ? nil : "Bearer " + token))
            let stream = req.httpBodyStream ?? InputStream(data: req.httpBody!)
            stream.open()
            defer { stream.close() }
            let request = try! JSONSerialization.jsonObject(with: stream) as! NSDictionary
            precondition(request == ["mode": "ice bath", "durationSeconds": 130, "previousAverageSeconds": 129] as NSDictionary)
            return (200, #"{"summary":"\#(reply)"}"#)
        }
        let text = try await service.request(analysis, token: token, session: session)
        precondition(text == reply)
    }
    let failures: [(Int, CloudSummary.Failure)] = [
        (-1, .offline), (401, .signIn), (422, .unverified), (429, .limited),
        (502, .unavailable), (503, .unconfigured), (200, .unverified)
    ]
    for (status, failure) in failures {
        SummaryStub.response = { _ in (status, #"{"summary":"A different time of 42:00"}"#) }
        do {
            _ = try await remote.request(analysis, token: token, session: session)
            fatalError("Expected an actionable summary error")
        } catch let error as CloudSummary.Failure {
            precondition(error == failure && !error.message.isEmpty)
        }
    }
    print("Passed native recap payload, authorization, local isolation and error handling")
}

func checkModelImport() async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let source = temp.appendingPathComponent(Gemma.filename)
    let data = Data("synthetic small fixture".utf8)
    try data.write(to: source)
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    try Gemma.verify(source, bytes: data.count, digest: digest)
    do {
        try Gemma.verify(source, bytes: data.count)
        fatalError("Accepted incorrect model digest")
    } catch Gemma.Failure.wrongFile {}
    let store = Gemma(directory: temp.appendingPathComponent("private"))
    do {
        try await store.install(source)
        fatalError("Accepted undersized model")
    } catch Gemma.Failure.wrongFile {}
    let installed = await store.installed
    precondition(!installed)
    try await store.remove()
    print("Passed synthetic file validation and rejected incomplete Gemma import")
}
