import Foundation

/// Pure snapshot transformation on its own actor. Rejected results never advance a hidden cursor.
actor QBittorrentSyncEngine {
    func merge(_ payload: QBittorrentMainDataPayload, previous: QBittorrentMonitorSnapshot?,
               sourceID: UUID, revision: UUID, receivedAt: Date,
               historyInterrupted: Bool) throws -> QBittorrentMonitorSnapshot {
        try Task.checkCancellation()
        let response: QBittorrentSyncResponse
        do { response = try JSONDecoder().decode(QBittorrentSyncResponse.self, from: payload.data) }
        catch { throw QBittorrentError.invalidResponse }
        guard response.rid >= 0,
              previous.map({ $0.sourceID == sourceID && $0.configurationRevision == revision }) ?? true else {
            throw QBittorrentError.obsoleteResponse
        }
        let full = response.fullUpdate == true
        // A lost / reset cursor must never be merged as a partial initial catalogue.
        guard full || (payload.requestedRID != 0 && previous?.rid == payload.requestedRID) else {
            throw QBittorrentError.invalidResponse
        }
        var torrents = full ? [:] : (previous?.torrents ?? [:])
        for (hash, patch) in response.torrents ?? [:] {
            try Task.checkCancellation()
            guard !hash.isEmpty else { throw QBittorrentError.invalidResponse }
            var torrent = torrents[hash] ?? QBittorrentTorrent(sourceID: sourceID, hash: hash)
            torrent.merge(patch)
            torrents[hash] = torrent
        }
        for hash in response.torrentsRemoved ?? [] {
            try Task.checkCancellation()
            torrents.removeValue(forKey: hash)
        }
        var server = full ? QBittorrentServerState() : (previous?.server ?? QBittorrentServerState())
        if let patch = response.serverState { server.merge(patch) }
        var categories = full ? Set<String>() : (previous?.categoryNames ?? [])
        categories.formUnion((response.categories ?? [:]).keys)
        categories.subtract(response.categoriesRemoved ?? [])
        var tags = full ? Set<String>() : (previous?.tagNames ?? [])
        tags.formUnion(response.tags ?? [])
        tags.subtract(response.tagsRemoved ?? [])

        var stateCounts: [QBittorrentTorrentState: Int] = [:]
        var rawCounts: [String: Int] = [:]
        var groupCounts: [QBittorrentTorrentState.Group: Int] = [:]
        for torrent in torrents.values {
            try Task.checkCancellation()
            stateCounts[torrent.state, default: 0] += 1
            rawCounts[torrent.rawState ?? "unknown", default: 0] += 1
            groupCounts[torrent.state.group, default: 0] += 1
        }
        let cutoff = receivedAt.addingTimeInterval(-60)
        var history = (previous?.speedHistory ?? []).filter { $0.date >= cutoff && $0.date <= receivedAt }
        let last = history.last
        // A full catalogue response is not an interruption of transfer-rate sampling.
        // Successful reads can take more than 4s: use the real lifecycle/error boundary,
        // rather than splitting every slow response into a one-point series.
        let continuous = !historyInterrupted && last.map { receivedAt > $0.date } == true
        let segmentID = continuous ? (last?.segmentID ?? UUID()) : UUID()
        let downloadSeriesID = continuous && last?.downloadBytesPerSecond != nil && server.downloadBytesPerSecond != nil
            ? (last?.downloadSeriesID ?? UUID()) : UUID()
        let uploadSeriesID = continuous && last?.uploadBytesPerSecond != nil && server.uploadBytesPerSecond != nil
            ? (last?.uploadSeriesID ?? UUID()) : UUID()
        history.append(QBittorrentSpeedSample(id: UUID(), date: receivedAt, segmentID: segmentID,
            downloadBytesPerSecond: server.downloadBytesPerSecond,
            uploadBytesPerSecond: server.uploadBytesPerSecond,
            downloadSeriesID: downloadSeriesID, uploadSeriesID: uploadSeriesID))
        // Bound memory even with injected clocks or manual refreshes faster than the normal cadence.
        history = Array(history.suffix(64))
        try Task.checkCancellation()
        return QBittorrentMonitorSnapshot(sourceID: sourceID, configurationRevision: revision,
            rid: response.rid, receivedAt: receivedAt, torrents: torrents, server: server,
            categoryNames: categories, tagNames: tags, countsByState: stateCounts,
            countsByRawState: rawCounts, countsByGroup: groupCounts, speedHistory: history)
    }
}
