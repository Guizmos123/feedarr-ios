import Foundation
import Testing
@testable import QBittorrentNetworking

/// Scripted transport checks the production request builder and validator, with no real server traffic.
private final class LoginTransport: QBittorrentHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private var invalidated = false
    let loginStatus: Int
    let loginBody: String
    let cookie: String?
    let probeStatus: Int
    let applicationVersion: String

    init(status: Int, body: String, cookie: String? = "SID=test-session; Path=/qbittorrent/; HttpOnly; Secure",
         probeStatus: Int = 200, applicationVersion: String = "v5.2.0") {
        loginStatus = status
        loginBody = body
        self.cookie = cookie
        self.probeStatus = probeStatus
        self.applicationVersion = applicationVersion
    }

    var requests: [URLRequest] { lock.withLock { recorded } }
    var isInvalidated: Bool { lock.withLock { invalidated } }
    func invalidate() { lock.withLock { invalidated = true } }

    func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(request) }
        let url = try #require(request.url)
        #expect(url.host == "qbt.example.test")
        #expect(url.port == 8443)
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://qbt.example.test:8443")
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://qbt.example.test:8443/qbittorrent/")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let status: Int
        let body: String
        var headers: [String: String] = [:]
        switch url.path {
        case "/qbittorrent/api/v2/auth/login":
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded; charset=utf-8")
            #expect(request.httpBody == Data("username=user%2Bname&password=p%26ss%3Dword".utf8))
            status = loginStatus
            body = loginBody
            headers["Set-Cookie"] = cookie
        case "/qbittorrent/api/v2/app/version", "/qbittorrent/api/v2/app/webapiVersion":
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Cookie") == "SID=test-session")
            status = probeStatus
            body = url.lastPathComponent == "version" ? applicationVersion : "2.14.0"
        default:
            Issue.record("Unexpected API path")
            throw QBittorrentError.invalidURL
        }
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
        return (Data(body.utf8), response)
    }
}

private func validate(using transport: LoginTransport) async throws -> QBittorrentValidatedConfiguration {
    let validator = QBittorrentConnectionValidator(loginGate: QBittorrentLoginGate(), makeTransport: { transport })
    let source = try QBittorrentSource(name: "Proxy", serverURL: "https://qbt.example.test:8443/qbittorrent/")
    let credentials = try QBittorrentCredentials(username: "user+name", password: "p&ss=word")
    return try await validator.validate(source: source, credentials: credentials)
}

@Suite("qBittorrent login compatibility")
struct QBittorrentLoginTests {
    @Test("Legacy 200 / Ok. and recent empty 204 both validate authenticated versions", arguments: [200, 204])
    func successfulLogin(status: Int) async throws {
        let transport = LoginTransport(status: status, body: status == 200 ? "Ok." : "",
                                       applicationVersion: status == 200 ? "v4.6.7" : "v5.2.0")
        let result = try await validate(using: transport)
        #expect(result.versions.application == (status == 200 ? "v4.6.7" : "v5.2.0"))
        #expect(result.versions.api == "2.14.0")
        #expect(transport.requests.count == 3)
        #expect(transport.isInvalidated)
    }

    @Test("No cookie rejects either login status before any authenticated probe", arguments: [200, 204])
    func missingCookie(status: Int) async {
        let transport = LoginTransport(status: status, body: status == 200 ? "Ok." : "", cookie: nil)
        await #expect(throws: QBittorrentError.authenticationFailed) { try await validate(using: transport) }
        #expect(transport.requests.count == 1)
        #expect(transport.isInvalidated)
    }

    @Test("403 login is refused without retries")
    func forbiddenLogin() async {
        let transport = LoginTransport(status: 403, body: "Forbidden")
        await #expect(throws: QBittorrentError.accessDenied) { try await validate(using: transport) }
        #expect(transport.requests.count == 1)
        #expect(transport.isInvalidated)
    }

    @Test("200 Fails. is not a successful login even with a cookie")
    func failedLegacyBody() async {
        let transport = LoginTransport(status: 200, body: "Fails.")
        await #expect(throws: QBittorrentError.authenticationFailed) { try await validate(using: transport) }
        #expect(transport.requests.count == 1)
    }

    @Test("Nonempty 204 is not accepted")
    func nonemptyNoContent() async {
        let transport = LoginTransport(status: 204, body: "unexpected")
        await #expect(throws: QBittorrentError.authenticationFailed) { try await validate(using: transport) }
        #expect(transport.requests.count == 1)
    }

    @Test("Cookie alone is insufficient when the authenticated API refuses access", arguments: [200, 204])
    func rejectedAuthenticatedProbe(status: Int) async {
        let transport = LoginTransport(status: status, body: status == 200 ? "Ok." : "", probeStatus: 403)
        await #expect(throws: QBittorrentError.accessDenied) { try await validate(using: transport) }
        #expect(transport.requests.count == 2)
        #expect(transport.isInvalidated)
    }

    @Test("204 remains an error for version endpoints")
    func noContentProbe() async {
        let transport = LoginTransport(status: 204, body: "", probeStatus: 204)
        await #expect(throws: QBittorrentError.httpStatus(204)) { try await validate(using: transport) }
        #expect(transport.requests.count == 2)
    }
}
