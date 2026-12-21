import Foundation
import CryptoKit

// All requests go through this protocol. No provider account, simulator or network.
private final class AuthStub: URLProtocol {
    static let key = "sb_publishable_" + UUID().uuidString
    static var respond: (URLRequest) -> (Int, String) = { _ in fatalError("Unexpected request") }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        precondition(request.value(forHTTPHeaderField: "apikey") == Self.key)
        let (status, body) = Self.respond(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: Data(body.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
}

@main struct AuthChecks {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuthStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let origin = "https://auth.example.test"
        let redirect = "codes.rtmav.saunawise://login"
        func make(_ url: String, key: String = AuthStub.key) -> ProviderSignIn? {
            ProviderSignIn(environment: ["SUPABASE_URL": url, "SUPABASE_PUBLISHABLE_KEY": key])
        }
        for url in ["", "https://", "http://auth.example.test", "https://user@auth.example.test",
                    origin + "/auth/v1", origin + "?q=1", origin + "#extra"] {
            precondition(make(url) == nil)
        }
        precondition(make(origin, key: "") == nil && make(origin, key: "wrong") == nil)
        let login = make(origin)!
        for invalid in ["other://login?code=x", redirect + ".other?code=x", redirect + ":80?code=x",
                        redirect + "/extra?code=x", redirect, redirect + "?code=%20", redirect + "?code=x&code=y",
                        redirect + "?error=access_denied", redirect + "?code=x#error=access_denied",
                        redirect + "?error_description=test&code=x"] {
            do {
                _ = try await login.exchange(URL(string: invalid)!, session: session)
                fatalError("Accepted invalid callback")
            } catch ProviderSignIn.Failure.callback {}
        }

        AuthStub.respond = { _ in (200, #"{"external":{"apple":false}}"#) }
        do {
            _ = try await login.authorization("apple", session: session)
            fatalError("Accepted disabled provider")
        } catch ProviderSignIn.Failure.disabled {}

        let callback = URL(string: redirect + "?code=test-code")!
        var challenges = Set<String>()
        for provider in ["google", "apple"] {
            let attempt = make(" \(origin)/ ")!
            AuthStub.respond = { request in
                precondition(request.httpMethod == "GET" && request.url!.absoluteString == origin + "/auth/v1/settings")
                return (200, #"{"external":{"google":true,"apple":true}}"#)
            }
            let url = try await attempt.authorization(provider, session: session)
            precondition(url.absoluteString.hasPrefix(origin + "/auth/v1/authorize?"))
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value!) })
            precondition(values["provider"] == provider && values["redirect_to"] == redirect)
            precondition(values["code_challenge_method"] == "s256")
            let challenge = values["code_challenge"]!
            precondition(challenges.insert(challenge).inserted)
            let id = UUID()
            AuthStub.respond = { request in
                precondition(request.url!.absoluteString == origin + "/auth/v1/token?grant_type=pkce")
                precondition(request.httpMethod == "POST")
                let stream = request.httpBodyStream ?? InputStream(data: request.httpBody!)
                stream.open()
                defer { stream.close() }
                let payload = try! JSONSerialization.jsonObject(with: stream) as! [String: String]
                precondition(payload["auth_code"] == "test-code")
                let hash = Data(SHA256.hash(data: Data(payload["code_verifier"]!.utf8)))
                let expected = hash.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
                precondition(challenge == expected)
                return (200, #"{"user":{"id":"\#(id.uuidString.lowercased())"},"access_token":"\#(challenge)"}"#)
            }
            let selected = try await attempt.exchange(callback, session: session)
            precondition(selected.user.id == id && selected.accessToken == challenge)
        }
        for response in [(400, "{}"), (200, #"{"user":{"id":"invalid"}}"#)] {
            AuthStub.respond = { _ in response }
            let selected = try? await login.exchange(callback, session: session)
            precondition(selected == nil)
        }
        print("Native sign-in checks passed")
    }
}
