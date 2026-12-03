import Foundation
import Testing
@testable import QBittorrentNetworking

private actor ActionBarrier {
    private var waiting: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?
    private var started = false

    func hold() async {
        started = true
        observer?.resume()
        observer = nil
        await withCheckedContinuation { waiting = $0 }
    }

    func waitForStart() async {
        if started { return }
        await withCheckedContinuation { observer = $0 }
    }

    func release() { waiting?.resume(); waiting = nil }
    func failed() { started = true; observer?.resume(); observer = nil }
}

private final class ActionTransport: QBittorrentHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var captured: [URLRequest] = []
    let application: String
    let status: Int
    let failure: URLError.Code?
    let barrier: ActionBarrier?

    init(application: String = "v5.2.0", status: Int = 200, failure: URLError.Code? = nil, barrier: ActionBarrier? = nil) {
        self.application = application
        self.status = status
        self.failure = failure
        self.barrier = barrier
    }

    var requests: [URLRequest] { lock.withLock { captured } }
    var mutations: [URLRequest] { requests.filter { $0.url?.path.contains("/torrents/") == true } }
    func invalidate() {}

    func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { captured.append(request) }
        let url = try #require(request.url)
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://qbt.example.test:8443")
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://qbt.example.test:8443/base/")
        var headers: [String: String] = [:]
        let body: String
        let responseStatus: Int
        switch url.lastPathComponent {
        case "login":
            headers["Set-Cookie"] = "SID=action-session; Path=/base/; Secure; HttpOnly"
            body = "Ok."
            responseStatus = 200
        case "version": body = application; responseStatus = 200
        case "webapiVersion": body = application.contains("4.6") ? "2.8.19" : "2.14.0"; responseStatus = 200
        default:
            #expect(request.httpMethod == "POST")
            #expect(url.path.hasPrefix("/base/api/v2/torrents/"))
            #expect(url.query == nil)
            #expect(request.value(forHTTPHeaderField: "Cookie") == "SID=action-session")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded; charset=utf-8")
            if let barrier { await barrier.hold() }
            if let failure { throw URLError(failure) }
            body = ""
            responseStatus = status
        }
        return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: responseStatus, httpVersion: "HTTP/1.1", headerFields: headers)))
    }
}

@Suite("qBittorrent targeted commands")
struct QBittorrentActionTests {
    private let hash = String(repeating: "a", count: 40)

    private func session(_ transport: ActionTransport) throws -> QBittorrentSession {
        QBittorrentSession(baseURL: try QBittorrentServerURL.normalize("https://qbt.example.test:8443/base"),
            credentials: try QBittorrentCredentials(username: "user", password: "pass"),
            transport: transport, loginGate: QBittorrentLoginGate())
    }

    @Test("Pause/resume use verified server versions and the authenticated SID", arguments: ["v4.6.7", "v5.0.0", "v5.2.0"])
    func pauseResume(application: String) async throws {
        let transport = ActionTransport(application: application)
        let session = try session(transport)
        try await session.perform(.pause, hash: hash)
        try await session.perform(.resume, hash: hash)
        #expect(transport.mutations.map { $0.url?.lastPathComponent } == (application == "v4.6.7" ? ["pause", "resume"] : ["stop", "start"]))
        #expect(transport.mutations.allSatisfy { $0.httpBody == Data("hashes=\(hash)".utf8) })
        #expect(transport.requests.filter { $0.url?.lastPathComponent == "login" }.count == 1)
    }

    @Test("Recheck, reannounce and both deletion modes target exactly one hash", arguments: [200, 204])
    func commands(status: Int) async throws {
        let transport = ActionTransport(status: status)
        let session = try session(transport)
        try await session.perform(.recheck, hash: hash)
        try await session.perform(.reannounce, hash: hash)
        try await session.perform(.delete(deleteFiles: false), hash: hash)
        try await session.perform(.delete(deleteFiles: true), hash: hash)
        #expect(transport.mutations.map { $0.url?.lastPathComponent } == ["recheck", "reannounce", "delete", "delete"])
        #expect(transport.mutations.compactMap { $0.httpBody.flatMap { String(data: $0, encoding: .utf8) } } == [
            "hashes=\(hash)", "hashes=\(hash)", "hashes=\(hash)&deleteFiles=false", "hashes=\(hash)&deleteFiles=true"
        ])
    }

    @Test("Invalid, global or multi-torrent targets never reach the network", arguments: ["all", "ALL", "", "abc|def", String(repeating: "a", count: 40) + "|all", String(repeating: "g", count: 40)])
    func invalidTarget(hash: String) async throws {
        let transport = ActionTransport()
        await #expect(throws: QBittorrentError.invalidTorrentHash) {
            try await session(transport).perform(.delete(deleteFiles: true), hash: hash)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("Mutation failures never replay or try an alternative endpoint", arguments: [403, 404])
    func rejected(status: Int) async throws {
        let transport = ActionTransport(status: status)
        let expected: QBittorrentError = status == 403 ? .accessDenied : .unsupportedTorrentAction
        await #expect(throws: expected) { try await session(transport).perform(.pause, hash: hash) }
        #expect(transport.mutations.count == 1)
        #expect(transport.requests.filter { $0.url?.lastPathComponent == "login" }.count == 1)
    }

    @Test("An ambiguous deletion timeout is never replayed")
    func timeout() async throws {
        let transport = ActionTransport(failure: .timedOut)
        await #expect(throws: URLError(.timedOut)) {
            try await session(transport).perform(.delete(deleteFiles: true), hash: hash)
        }
        #expect(transport.mutations.count == 1)
    }

    @Test("Concurrent commands on a session are rejected")
    func concurrentCommands() async throws {
        let barrier = ActionBarrier()
        let transport = ActionTransport(barrier: barrier)
        let session = try session(transport)
        let first = Task {
            do { try await session.perform(.pause, hash: hash) }
            catch { await barrier.failed(); throw error }
        }
        await barrier.waitForStart()
        await #expect(throws: QBittorrentError.operationInProgress) { try await session.perform(.recheck, hash: hash) }
        await barrier.release()
        try await first.value
        #expect(transport.mutations.count == 1)
    }

    @Test("A captured target cannot follow a source or revision change")
    func sourceBinding() throws {
        let source = try QBittorrentSource(name: "Original", serverURL: "https://original.example.test/base")
        let revision = UUID()
        let target = QBittorrentTorrentTarget(source: source, revision: revision, hash: hash)
        let other = try QBittorrentSource(name: "Other", serverURL: "https://other.example.test")
        #expect(target.isCurrent(source: source, revision: revision))
        #expect(!target.isCurrent(source: other, revision: revision))
        #expect(!target.isCurrent(source: source, revision: UUID()))
        #expect(!target.isCurrent(source: nil, revision: revision))
        let edited = try QBittorrentSource(id: source.id, name: source.name, serverURL: "https://changed.example.test")
        #expect(!target.isCurrent(source: edited, revision: revision))
        #expect(!target.description.contains(source.serverURL.absoluteString))
        try QBittorrentTorrentTarget.validateHash(String(repeating: "B", count: 64))
    }

    @Test("Additional detail fields merge incrementally without inventing values")
    func detailValues() throws {
        var torrent = QBittorrentTorrent(sourceID: UUID(), hash: hash)
        let patch = try JSONDecoder().decode(QBittorrentTorrentPatch.self, from: Data(#"{"size":1000,"completed":400,"amount_left":600,"tracker":"https://user:secret@tracker.example.test/announce?passkey=secret","save_path":"/downloads","num_seeds":2,"num_leechs":3,"state":"stoppedDL"}"#.utf8))
        torrent.merge(patch)
        #expect(torrent.remainingBytes == 600)
        #expect(torrent.connectedPeerCount == 5)
        #expect(torrent.trackerHost == "tracker.example.test")
        #expect(torrent.pauseResumeAction == .resume)
        let changed = try JSONDecoder().decode(QBittorrentTorrentPatch.self, from: Data(#"{"completed":500,"amount_left":null,"state":"downloading"}"#.utf8))
        torrent.merge(changed)
        #expect(torrent.remainingBytes == 500)
        #expect(torrent.savePath == "/downloads")
        #expect(torrent.pauseResumeAction == .pause)
        let unknown = QBittorrentTorrent(sourceID: UUID(), hash: hash)
        #expect(unknown.remainingBytes == nil)
        #expect(unknown.connectedPeerCount == nil)
        #expect(unknown.pauseResumeAction == nil)
    }
}
