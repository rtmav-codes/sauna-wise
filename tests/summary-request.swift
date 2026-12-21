import Foundation
import CryptoKit

private final class SummaryStub: URLProtocol {
    static var response: (URLRequest) -> (Int, String) = { _ in fatalError("Unexpected network access") }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (status, body) = Self.response(request)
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
    let remote = CloudSummary(origin: "https://example.test")!
    let local = CloudSummary(origin: "http://127.0.0.1:8787")!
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
    for result in [(401,"{}"), (429,"{}"), (502,"{}"), (200,#"{"summary":"A different time of 42:00"}"#)] {
        SummaryStub.response = { _ in result }
        let text = try? await remote.request(analysis, token: token, session: session)
        precondition(text == nil)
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
