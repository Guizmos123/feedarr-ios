import Foundation

nonisolated struct QBittorrentServerState: Sendable {
    var downloadBytesPerSecond: Int64?
    var uploadBytesPerSecond: Int64?
    var freeSpaceBytes: Int64?
    var connectionStatus: String?

    mutating func merge(_ patch: QBittorrentServerStatePatch) {
        patch.downloadBytesPerSecond.assign(to: &downloadBytesPerSecond)
        patch.uploadBytesPerSecond.assign(to: &uploadBytesPerSecond)
        patch.freeSpaceBytes.assign(to: &freeSpaceBytes)
        patch.connectionStatus.assign(to: &connectionStatus)
        downloadBytesPerSecond = downloadBytesPerSecond.flatMap { $0 >= 0 ? $0 : nil }
        uploadBytesPerSecond = uploadBytesPerSecond.flatMap { $0 >= 0 ? $0 : nil }
        freeSpaceBytes = freeSpaceBytes.flatMap { $0 >= 0 ? $0 : nil }
    }
}

nonisolated struct QBittorrentSpeedSample: Identifiable, Sendable {
    let id: UUID
    let date: Date
    /// A new segment prevents future Charts from connecting across a pause or disconnection.
    let segmentID: UUID
    let downloadBytesPerSecond: Int64?
    let uploadBytesPerSecond: Int64?
    /// Stable per-direction runs survive view reconstruction and expiry of the window's first sample.
    /// A missing value interrupts only its own direction.
    let downloadSeriesID: UUID
    let uploadSeriesID: UUID
}

/// All fields, including rid, are published together. Nothing in this snapshot is persisted.
nonisolated struct QBittorrentMonitorSnapshot: Sendable {
    let sourceID: UUID
    let configurationRevision: UUID
    let rid: Int
    let receivedAt: Date
    let torrents: [String: QBittorrentTorrent]
    let server: QBittorrentServerState
    let categoryNames: Set<String>
    let tagNames: Set<String>
    let countsByState: [QBittorrentTorrentState: Int]
    let countsByRawState: [String: Int]
    let countsByGroup: [QBittorrentTorrentState.Group: Int]
    let speedHistory: [QBittorrentSpeedSample]

    var totalTorrentCount: Int { torrents.count }
    /// Excludes queued, paused and stalled downloads; includes active metadata retrieval.
    var activeDownloadCount: Int { countsByGroup[.downloading, default: 0] }
}

nonisolated struct QBittorrentMainDataPayload: Sendable {
    let data: Data
    /// Can differ from the caller's rid when authentication required a new session.
    let requestedRID: Int
}

nonisolated struct QBittorrentServerStatePatch: Decodable, Sendable {
    let downloadBytesPerSecond: QBittorrentPatchField<Int64>
    let uploadBytesPerSecond: QBittorrentPatchField<Int64>
    let freeSpaceBytes: QBittorrentPatchField<Int64>
    let connectionStatus: QBittorrentPatchField<String>

    private enum CodingKeys: String, CodingKey {
        case downloadBytesPerSecond = "dl_info_speed"
        case uploadBytesPerSecond = "up_info_speed"
        case freeSpaceBytes = "free_space_on_disk"
        case connectionStatus = "connection_status"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        downloadBytesPerSecond = try values.patch(.downloadBytesPerSecond)
        uploadBytesPerSecond = try values.patch(.uploadBytesPerSecond)
        freeSpaceBytes = try values.patch(.freeSpaceBytes)
        connectionStatus = try values.patch(.connectionStatus)
    }
}

nonisolated struct QBittorrentSyncResponse: Decodable, Sendable {
    struct Category: Decodable, Sendable { let name: String? }
    let rid: Int
    let fullUpdate: Bool?
    let torrents: [String: QBittorrentTorrentPatch]?
    let torrentsRemoved: [String]?
    let categories: [String: Category]?
    let categoriesRemoved: [String]?
    let tags: [String]?
    let tagsRemoved: [String]?
    let serverState: QBittorrentServerStatePatch?

    private enum CodingKeys: String, CodingKey {
        case rid, torrents, categories, tags
        case fullUpdate = "full_update"
        case torrentsRemoved = "torrents_removed"
        case categoriesRemoved = "categories_removed"
        case tagsRemoved = "tags_removed"
        case serverState = "server_state"
    }
}
