import Foundation

actor RecordingTransport: FeedarrHTTPTransport {
    var requests: [URLRequest] = []
    var payload = "{}"
    var status = 200
    var blocked = false
    var waiter: CheckedContinuation<Void, Never>?
    func configure(_ payload: String, status: Int = 200, blocked: Bool = false) {
        self.payload = payload; self.status = status; self.blocked = blocked
    }
    func release() { blocked = false; waiter?.resume(); waiter = nil }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        let payload = self.payload; let status = self.status
        if blocked { await withCheckedContinuation { waiter = $0 } }
        return (Data(payload.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor final class MemoryCredentials: FeedarrCredentialsStoring {
    let value = try! FeedarrCredentials(username: "fixture", password: "fixture")
    func credentials(for sourceID: UUID) throws -> FeedarrCredentials? { value }
    func setCredentials(_ credentials: FeedarrCredentials, for sourceID: UUID) throws {}
    func deleteCredentials(for sourceID: UUID) throws {}
}

@main struct Contracts {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }
    @MainActor static func settle(_ predicate: () -> Bool) async {
        for _ in 0..<1000 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        fatalError("Timed out")
    }
    @MainActor static func main() async throws {
        let manager = FeedarrSourcesManager()
        manager.source = try FeedarrSource(name: "Fixture", serverURL: "https://fixture.invalid/feedarr", usesBasicAuth: true)
        let transport = RecordingTransport()
        let api = FeedarrAPIClient(sources: manager, credentialsStore: MemoryCredentials(), transport: transport)
        let decoder = JSONDecoder()
        let candidate = try decoder.decode(FeedarrPosterCandidate.self, from: Data(#"{"provider":"tmdb","tmdbId":42,"mediaType":"movie","posterPath":"/cover.jpg","posterUrl":"https://image.invalid/cover.jpg"}"#.utf8))
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(candidate.payload)) as! [String: Any]
        check(Set(body.keys) == ["provider", "tmdbId", "mediaType", "posterPath"], "TMDB payload keys")
        for provider in ["igdb", "rawg", "theaudiodb", "googlebooks", "openlibrary", "comicvine", "musicbrainz"] {
            let row = try decoder.decode(FeedarrPosterCandidate.self, from: Data("{\"provider\":\"\(provider)\",\"igdbId\":21,\"providerId\":\"123\",\"posterUrl\":\"https://image.invalid/cover.jpg\"}".utf8))
            check(row.canApply, "Supported provider")
            let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(row.payload)) as! [String: Any]
            check(Set(payload.keys) == ["provider", provider == "igdb" ? "igdbId" : "providerId", "posterPath"], "Provider payload keys")
            check(payload["posterPath"] as? String == row.posterUrl, "Preview fallback path")
        }
        let release = try decoder.decode(FeedarrRelease.self, from: Data(#"{"id":7,"sourceId":1,"title":"Original.2024.1080p","titleClean":"Original","mediaType":"movie"}"#.utf8))
        // The sheet receives release and identity as one value, not two independent @State updates.
        let posterSelection = FeedarrPosterSelection(release: release, source: manager.source!,
                                                     configurationRevision: manager.configurationRevision)
        check(posterSelection.release.id == release.id &&
              posterSelection.matches(source: manager.source, revision: manager.configurationRevision), "Fresh selection opens immediately")
        let selectedModel = FeedarrManualPosterModel(release: release, manager: manager, api: api,
                                                     selection: posterSelection) {}
        check(selectedModel.isCurrent && selectedModel.canSaveTitle && selectedModel.canSearch, "Fresh sheet permits poster actions")
        check(selectedModel.title == "Original.2024.1080p" && selectedModel.cleanTitle == "Original" &&
              selectedModel.query == "Original", "Original title, parsed title and search query")
        try checkTorrentExport(release: release)
        manager.invalidateCatalogue(expectedConfiguration: manager.configurationRevision)
        check(selectedModel.isCurrent, "Catalogue refresh is not a server change")
        check(!posterSelection.matches(source: manager.source, revision: UUID()), "Revision/credential changes block sheet")
        var changedURL = manager.source!
        changedURL.serverURL = URL(string: "https://other.invalid/feedarr")!
        check(!posterSelection.matches(source: changedURL, revision: manager.configurationRevision), "URL changes block sheet")
        var changedAuth = manager.source!
        changedAuth.usesBasicAuth.toggle()
        check(!posterSelection.matches(source: changedAuth, revision: manager.configurationRevision), "Authentication mode changes block sheet")
        let originalSource = manager.source!
        manager.source = try FeedarrSource(name: "Other", serverURL: originalSource.serverURL.absoluteString, usesBasicAuth: true)
        check(!selectedModel.isCurrent && !selectedModel.canSearch && !selectedModel.canSaveTitle, "Different server ID blocks actions even at same URL")
        let requestsBeforeObsoleteSelection = await transport.requests.count
        selectedModel.saveTitle(rebind: true); selectedModel.apply(candidate); selectedModel.retryAutomatic(); selectedModel.search()
        try? await Task.sleep(for: .milliseconds(10))
        let requestsAfterObsoleteSelection = await transport.requests.count
        check(requestsAfterObsoleteSelection == requestsBeforeObsoleteSelection, "Obsolete selection sends no mutation or search")
        manager.source = originalSource
        let outdatedSelection = FeedarrPosterSelection(release: release, source: originalSource, configurationRevision: UUID())
        let outdatedModel = FeedarrManualPosterModel(release: release, manager: manager, api: api, selection: outdatedSelection) {}
        check(!outdatedModel.isCurrent, "Model keeps captured context instead of silently rebasing on current revision")
        let pagination = #"{"items":[],"pagination":{"limit":50,"hasMore":false,"snapshotMaxId":7}}"#
        await transport.configure(pagination)
        _ = try await api.releases(q: "a & b", unifiedCategory: "films", cursor: "opaque+cursor", missingPoster: true)
        let listRequest = await transport.requests.last!
        let query = URLComponents(url: listRequest.url!, resolvingAgainstBaseURL: false)!.queryItems!
        check(query.contains(.init(name: "missingPoster", value: "true")), "Missing filter")
        check(query.contains(.init(name: "q", value: "a & b")), "Search escaping")
        check(query.contains(.init(name: "cursor", value: "opaque+cursor")), "Opaque cursor")
        for rebind in [false, true] {
            await transport.configure(rebind ? #"{"releaseId":7,"title":"New"}"# : #"{"id":7,"title":"New"}"#)
            _ = try await api.updatePosterTitle(id: 7, title: "New", rebind: rebind)
            let request = await transport.requests.last!
            check(request.httpMethod == (rebind ? "POST" : "PUT"), "Distinct title methods")
            check(request.url!.path.hasSuffix(rebind ? "/7/rename" : "/7/title"), "Distinct title endpoints")
            check(request.value(forHTTPHeaderField: "X-Feedarr-Request") == "1", "Non-browser write header")
            check(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true, "Existing Basic authentication")
        }
        await transport.configure(#"{"ok":true,"posterFile":null,"posterUrl":null}"#, blocked: true)
        var changed = 0
        let model = FeedarrManualPosterModel(release: release, manager: manager, api: api) { changed += 1 }
        let countBefore = await transport.requests.count
        model.apply(candidate); model.apply(candidate)
        try? await Task.sleep(for: .milliseconds(20))
        let countAfter = await transport.requests.count
        check(countAfter == countBefore + 1, "Double submission blocked")
        await transport.release()
        await settle { !model.busy }
        check(changed == 1 && model.message?.contains("pas encore") == true, "Pending poster is not claimed available")
        await transport.configure(#"{"ok":true,"enqueued":true,"coalesced":false}"#, status: 202)
        model.retryAutomatic()
        await settle { !model.busy }
        check(model.message?.contains("mise en file") == true, "Accepted is queued, not ready")
        let retryRequest = await transport.requests.last!
        check(retryRequest.url!.path.hasSuffix("/api/posters/7/refresh"), "Force refresh endpoint")
        await transport.configure(#"{"results":[],"providersErrored":true}"#)
        model.search()
        await settle { !model.busy }
        check(model.hasSearched && model.results.isEmpty && model.providersErrored, "Empty/partial provider response")
        await transport.configure(#"{"results":[],"providersErrored":false}"#, blocked: true)
        model.search()
        try? await Task.sleep(for: .milliseconds(20))
        model.cancel()
        await transport.release()
        try? await Task.sleep(for: .milliseconds(20))
        check(!model.hasSearched && !model.busy, "Cancelled search is ignored")
        await transport.configure(#"{"title":"not_found"}"#, status: 404)
        model.retryAutomatic()
        await settle { !model.busy }
        check(model.error != nil && model.message == nil, "Failure unlocks actions without success")
        // A server change while the response is in flight must not report success or invalidate the new server.
        await transport.configure(#"{"ok":true,"posterFile":"cover.jpg"}"#, blocked: true)
        let oldChangeCount = changed
        model.apply(candidate)
        try? await Task.sleep(for: .milliseconds(20))
        manager.configurationRevision = UUID()
        let catalogueRevision = manager.catalogueRevision
        await transport.release()
        await settle { !model.busy }
        check(changed == oldChangeCount && manager.catalogueRevision == catalogueRevision, "Stale response rejected")
        let obsoleteCount = await transport.requests.count
        model.retryAutomatic()
        try? await Task.sleep(for: .milliseconds(10))
        let finalCount = await transport.requests.count
        check(obsoleteCount == finalCount, "Stale sheet cannot submit")
        // Catalogue invalidation must keep queued releases until an authoritative missing-poster page excludes them.
        let pageWithMissing = #"{"items":[{"id":7,"sourceId":1,"title":"Original.2024.1080p","titleClean":"Original","posterUrl":null,"seen":0,"isInSonarr":null,"isInRadarr":false}],"totalCount":1,"facets":{"categories":[],"qualities":[]},"pagination":{"limit":50,"hasMore":false,"nextCursor":null,"snapshotMaxId":7},"query":{"sort":"date","direction":"desc","q":null,"sourceIds":[],"unifiedCategory":null,"seen":null,"minSeeders":null}}"#
        await transport.configure(pageWithMissing)
        let list = FeedarrReleasesModel(sources: manager) { q, cursor, sort, category in
            try await api.releases(sort: sort, q: q, unifiedCategory: category?.rawValue, cursor: cursor, missingPoster: true)
        }
        list.setVisible(true)
        await settle { list.hasLoadedInitial && !list.isLoading }
        check(list.items.map(\.id) == [7], "Missing release loaded")
        check(list.items.first?.title == "Original.2024.1080p" && list.items.first?.titleClean == "Original",
              "Missing-poster endpoint decodes both titles separately")
        let initialRequest = await transport.requests.last!
        check(initialRequest.url!.path == "/feedarr/api/feed/releases", "Initial missing-poster route")
        let initialQuery = URLComponents(url: initialRequest.url!, resolvingAgainstBaseURL: false)!.queryItems!
        check(Set(initialQuery.map(\.name)) == ["limit", "sort", "missingPoster"], "Initial request has no search, category or cursor")
        check(initialQuery.contains(.init(name: "sort", value: "date")), "Initial supported sort")
        check(initialQuery.contains(.init(name: "missingPoster", value: "true")), "Initial missing-poster filter")
        let generation = list.catalogGeneration
        manager.invalidateCatalogue(expectedConfiguration: manager.configurationRevision)
        await settle { list.catalogGeneration != generation && list.hasLoadedInitial && !list.isLoading }
        check(list.items.map(\.id) == [7], "Queued release remains missing according to server")
        await transport.configure(pagination)
        let nextGeneration = list.catalogGeneration
        manager.invalidateCatalogue(expectedConfiguration: manager.configurationRevision)
        await settle { list.catalogGeneration != nextGeneration && list.hasLoadedInitial && !list.isLoading }
        check(list.isEmpty, "Remove only after authoritative server page excludes release")
        await transport.configure(#"{"title":"server_error"}"#, status: 500)
        await list.refresh()
        check(list.failure == .server, "Server error remains visible even after an empty page")
        await transport.configure(#"{"items":[{"id":"invalid"}],"pagination":{}}"#)
        await list.refresh()
        check(list.failure == .invalidResponse, "Invalid JSON contract is an error, not empty success")
        // Reproduce the generic error reported on the phone, then verify real retry recovery.
        let failingList = FeedarrReleasesModel(sources: manager) { _, _, _, _ in
            throw FeedarrAPIError.transport(.responseTooLarge(maximumBytes: 8 * 1_024 * 1_024))
        }
        failingList.setVisible(true)
        await settle { failingList.failure != nil }
        check(failingList.failure == .other, "Phone label previously hid a typed transport failure")
        check(failingList.failureDetail?.contains("volumineuse") == true, "Safe transport reason exposed")
        check(!failingList.isEmpty, "Failed first load never becomes empty success")
        failingList.setVisible(false)
        await transport.configure(pageWithMissing)
        list.retry()
        await settle { list.failure == nil && !list.isLoading }
        check(list.items.map(\.id) == [7] && list.failureDetail == nil, "Retry recovers and clears old diagnostics")
        list.setVisible(false)
        print("Poster contracts: payloads, pagination/search, title methods, authentication, duplicate submission, queued/pending and stale-server checks passed.")
    }
    @MainActor static func checkTorrentExport(release: FeedarrRelease) throws {
        typealias Outcome = FeedarrTorrentExportOutcome
        check(Outcome(activitySelected: false, completed: false, error: nil) == .cancelled, "Dismissal without activity")
        check(Outcome(activitySelected: true, completed: false, error: nil) == .unconfirmed, "Selected extension without confirmation")
        check(Outcome(activitySelected: true, completed: true, error: nil) == .shared, "Successful share")
        let cancel = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        check(Outcome(activitySelected: true, completed: false, error: cancel) == .cancelled, "Explicit cancellation")
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError)
        check(Outcome(activitySelected: true, completed: false, error: error) == .failed(.exportInterrupted), "Reported share error")

        let suite = "feedarr.contracts.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FeedarrActivityStore(defaults: defaults)
        let serverID = UUID()
        let oldAttempt = store.beginDownload(serverID: serverID, release: release)
        oldAttempt.finish(.magnetCopied)
        let attempt = store.beginDownload(serverID: serverID, release: release)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FeedarrTorrent-\(UUID())")
        let url = directory.appendingPathComponent("fixture.torrent")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try Data("d4:infod6:lengthi0e4:name1:x12:piece lengthi1e6:pieces0:ee".utf8).write(to: url)
        var export: FeedarrTorrentExport? = try FeedarrTorrentExport(url: url) { outcome in
            switch outcome {
            case .unconfirmed: attempt.finish(.exportUnconfirmed)
            case .shared: attempt.finish(.exportSucceeded)
            case .cancelled: attempt.finish(.cancelled)
            case .failed: attempt.finish(.failed)
            }
        }
        export?.dismissed()
        check(store.count(.exportUnconfirmed) == 1, "Dismissal alone leaves sharing unconfirmed")
        check(FileManager.default.fileExists(atPath: url.path), "Dismissal keeps the file for UIKit")
        check(export?.complete(.shared) == true, "Late successful completion")
        export?.dismissed()
        check(export?.complete(.cancelled) == false, "Duplicate completion ignored")
        attempt.finish(.cancelled)
        export = nil
        check(!FileManager.default.fileExists(atPath: url.path), "File cleaned when its owner is released")
        let reloaded = FeedarrActivityStore(defaults: defaults)
        check(reloaded.downloadCount == 2 && reloaded.count(.exportSucceeded) == 1 &&
              reloaded.count(.magnetCopied) == 1, "One persistent event per attempt, with legacy outcomes intact")
        print("Torrent contracts: callback classification, late completion, file lifetime and history passed.")
    }

}
