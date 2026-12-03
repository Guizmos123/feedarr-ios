import Foundation
import Testing
@testable import QBittorrentNetworking

@Suite("qBittorrent list dates and projections")
struct QBittorrentListOptionsTests {
    private func payload(_ object: [String: Any], rid: Int = 0) throws -> QBittorrentMainDataPayload {
        QBittorrentMainDataPayload(data: try JSONSerialization.data(withJSONObject: object), requestedRID: rid)
    }

    private func snapshot(_ torrents: [String: [String: Any]], sourceID: UUID = UUID()) async throws -> QBittorrentMonitorSnapshot {
        let data = try payload([
            "rid": 1, "full_update": true, "torrents": torrents,
            "server_state": ["dl_info_speed": 1200, "up_info_speed": 300, "free_space_on_disk": 10_000]
        ])
        return try await QBittorrentSyncEngine().merge(data, previous: nil, sourceID: sourceID,
            revision: UUID(), receivedAt: Date(), historyInterrupted: false)
    }

    @Test("Default sort is newest added first")
    func defaults() {
        let options = QBittorrentListOptions()
        #expect(options.sort == .addedDate)
        #expect(!options.ascending)
        #expect(options.quickFilter == .all)
        #expect(!options.hasAdditionalFilters)
        #expect(QBittorrentListOptions.Sort.lastActivity.title == "Dernière activité")
    }

    @Test("Both date sorts support both directions, with missing/null dates last", arguments: [false, true])
    func dates(ascending: Bool) async throws {
        let snapshot = try await snapshot([
            "a": ["name": "A", "added_on": 1_700_000_100, "last_activity": 1_700_000_300],
            "b": ["name": "B", "added_on": 1_700_000_300, "last_activity": 1_700_000_100],
            "c": ["name": "C"],
            "d": ["name": "D", "added_on": NSNull(), "last_activity": NSNull()]
        ])
        var options = QBittorrentListOptions()
        options.quickFilter = .all
        options.ascending = ascending
        let added = try await options.project(snapshot)
        #expect(added.torrents.map(\.hash) == (ascending ? ["a", "b", "c", "d"] : ["b", "a", "c", "d"]))
        options.sort = .lastActivity
        let activity = try await options.project(snapshot)
        #expect(activity.torrents.map(\.hash) == (ascending ? ["b", "a", "c", "d"] : ["a", "b", "c", "d"]))
    }

    @Test("Date sentinels remain unknown", arguments: [Int64(-1), 0, Int64.max])
    func unknownDates(value: Int64) async throws {
        let snapshot = try await snapshot(["a": ["added_on": value, "last_activity": value]])
        #expect(snapshot.torrents["a"]?.addedOn == nil)
        #expect(snapshot.torrents["a"]?.lastActivity == nil)
    }

    @Test("Date sorting covers the entire recovered catalogue, with deterministic ties")
    func fullCatalogue() async throws {
        var data: [String: [String: Any]] = [:]
        for index in 0..<150 {
            data[String(index)] = ["name": "Torrent", "added_on": 1_700_000_000 + index]
        }
        let snapshot = try await snapshot(data)
        var options = QBittorrentListOptions()
        options.quickFilter = .all
        let result = try await options.project(snapshot)
        #expect(result.torrents.count == 150)
        #expect(result.torrents.map(\.hash) == (0..<150).reversed().map(String.init))
        let ties = try await self.snapshot(["b": ["name": "Same", "added_on": 100], "a": ["name": "Same", "added_on": 100]])
        let tiedResult = try await options.project(ties)
        #expect(tiedResult.torrents.map(\.hash) == ["a", "b"])
    }

    @Test("Live deltas retain omitted dates, update activity and clear explicit nulls")
    func liveDates() async throws {
        let initial = try await snapshot([
            "a": ["name": "A", "added_on": 100, "last_activity": 200],
            "b": ["name": "B", "added_on": 150, "last_activity": 300]
        ])
        let engine = QBittorrentSyncEngine()
        let updated = try await engine.merge(payload([
            "rid": 2, "torrents": ["a": ["last_activity": 400]], "torrents_removed": []
        ], rid: 1), previous: initial, sourceID: initial.sourceID, revision: initial.configurationRevision,
            receivedAt: initial.receivedAt.addingTimeInterval(2), historyInterrupted: false)
        #expect(updated.torrents["a"]?.addedOn == 100)
        #expect(updated.torrents["a"]?.lastActivity == 400)
        #expect(initial.torrents["a"]?.lastActivity == 200)
        #expect(updated.torrents["a"]?.id == initial.torrents["a"]?.id)
        var options = QBittorrentListOptions()
        options.quickFilter = .all
        options.sort = .lastActivity
        let result = try await options.project(updated)
        #expect(result.torrents.map(\.hash) == ["a", "b"])
        let cleared = try await engine.merge(payload([
            "rid": 3, "torrents": ["a": ["added_on": NSNull(), "last_activity": NSNull()]]
        ], rid: 2), previous: updated, sourceID: initial.sourceID, revision: initial.configurationRevision,
            receivedAt: initial.receivedAt.addingTimeInterval(4), historyInterrupted: false)
        #expect(cleared.torrents["a"]?.addedOn == nil)
        #expect(cleared.torrents["a"]?.lastActivity == nil)
        let clearedResult = try await options.project(cleared)
        #expect(clearedResult.torrents.map(\.hash) == ["b", "a"])
    }

    @Test("Filters remain local and do not alter summary statistics")
    func filters() async throws {
        let snapshot = try await snapshot([
            "a": ["name": "Ubuntu", "state": "downloading", "category": "Linux", "progress": 0.5, "added_on": 100],
            "b": ["name": "Debian", "state": "uploading", "category": "Linux", "progress": 1, "added_on": 200],
            "c": ["name": "Other", "state": "pausedDL", "category": "Other", "progress": 0.1, "added_on": 300]
        ])
        var options = QBittorrentListOptions()
        options.query = "ubuntu"
        options.category = "Linux"
        options.state = .downloading
        let result = try await options.project(snapshot)
        #expect(result.torrents.map(\.hash) == ["a"])
        #expect(snapshot.totalTorrentCount == 3)
        #expect(snapshot.server.downloadBytesPerSecond == 1200)
        #expect(snapshot.server.freeSpaceBytes == 10_000)
        options.query = "absent"
        #expect(try await options.project(snapshot).torrents.isEmpty)
        options = .init()
        options.quickFilter = .uploading
        #expect(try await options.project(snapshot).torrents.map(\.hash) == ["b"])
        options.quickFilter = .completed
        #expect(try await options.project(snapshot).torrents.map(\.hash) == ["b"])
    }

    @Test("Source changes preserve isolated identities and reject cross-server merges")
    func sources() async throws {
        let first = try await snapshot(["same-hash": ["name": "First", "added_on": 100]])
        let second = try await snapshot(["same-hash": ["name": "Second", "added_on": 200]])
        var options = QBittorrentListOptions()
        options.quickFilter = .all
        let firstList = try await options.project(first)
        let secondList = try await options.project(second)
        #expect(firstList.sourceID != secondList.sourceID)
        #expect(firstList.torrents.first?.id != secondList.torrents.first?.id)
        #expect(secondList.torrents.first?.name == "Second")
        let data = try payload(["rid": 2, "torrents": [:]], rid: 1)
        await #expect(throws: QBittorrentError.obsoleteResponse) {
            try await QBittorrentSyncEngine().merge(data, previous: first, sourceID: second.sourceID,
                revision: second.configurationRevision, receivedAt: Date(), historyInterrupted: false)
        }
    }
}
