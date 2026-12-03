import Foundation

/// Keeps the wire state separately so new server states remain inspectable and filterable.
nonisolated enum QBittorrentTorrentState: String, CaseIterable, Hashable, Sendable {
    case error, missingFiles, uploading, stalledUP, queuedUP, checkingUP, forcedUP
    case downloading, stalledDL, queuedDL, checkingDL, forcedDL, metaDL, forcedMetaDL
    case pausedUP, pausedDL, stoppedUP, stoppedDL, checkingResumeData, moving, allocating, unknown

    enum Group: String, CaseIterable, Hashable, Sendable {
        case downloading, seeding, paused, queued, stalled, checking, moving, error, unknown
    }

    var group: Group {
        switch self {
        case .downloading, .forcedDL, .metaDL, .forcedMetaDL, .allocating: .downloading
        case .uploading, .forcedUP: .seeding
        case .pausedUP, .pausedDL, .stoppedUP, .stoppedDL: .paused
        case .queuedUP, .queuedDL: .queued
        case .stalledUP, .stalledDL: .stalled
        case .checkingUP, .checkingDL, .checkingResumeData: .checking
        case .moving: .moving
        case .error, .missingFiles: .error
        case .unknown: .unknown
        }
    }
}

nonisolated struct QBittorrentTorrent: Identifiable, Sendable {
    struct ID: Hashable, Sendable { let sourceID: UUID; let hash: String }
    let sourceID: UUID
    let hash: String
    var id: ID { ID(sourceID: sourceID, hash: hash) }
    var name: String?
    var rawState: String?
    var progress: Double?
    var sizeBytes: Int64?
    var totalSizeBytes: Int64?
    var completedBytes: Int64?
    var category: String?
    var rawTags: String?
    var downloadBytesPerSecond: Int64?
    var uploadBytesPerSecond: Int64?
    var etaSeconds: Int64?
    var ratio: Double?
    var connectedSeeders: Int?
    var connectedLeechers: Int?
    var totalSeeders: Int?
    var totalLeechers: Int?
    var addedOn: Int64?
    /// Last upload/download of a piece, not a torrent modification date.
    var lastActivity: Int64?
    var amountLeft: Int64?
    var tracker: String?
    var savePath: String?

    var state: QBittorrentTorrentState { rawState.flatMap(QBittorrentTorrentState.init(rawValue:)) ?? .unknown }
    var tags: [String]? {
        rawTags.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    }

    mutating func merge(_ patch: QBittorrentTorrentPatch) {
        patch.name.assign(to: &name)
        patch.rawState.assign(to: &rawState)
        patch.progress.assign(to: &progress)
        patch.sizeBytes.assign(to: &sizeBytes)
        patch.totalSizeBytes.assign(to: &totalSizeBytes)
        patch.completedBytes.assign(to: &completedBytes)
        patch.category.assign(to: &category)
        patch.rawTags.assign(to: &rawTags)
        patch.downloadBytesPerSecond.assign(to: &downloadBytesPerSecond)
        patch.uploadBytesPerSecond.assign(to: &uploadBytesPerSecond)
        patch.etaSeconds.assign(to: &etaSeconds)
        patch.ratio.assign(to: &ratio)
        patch.connectedSeeders.assign(to: &connectedSeeders)
        patch.connectedLeechers.assign(to: &connectedLeechers)
        patch.totalSeeders.assign(to: &totalSeeders)
        patch.totalLeechers.assign(to: &totalLeechers)
        patch.addedOn.assign(to: &addedOn)
        patch.lastActivity.assign(to: &lastActivity)
        patch.amountLeft.assign(to: &amountLeft)
        patch.tracker.assign(to: &tracker)
        patch.savePath.assign(to: &savePath)
        // Unknown / sentinel values are nil, never fabricated zeroes.
        progress = progress.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        ratio = ratio.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        etaSeconds = etaSeconds.flatMap { (0..<8_640_000).contains($0) ? $0 : nil }
        sizeBytes = sizeBytes.flatMap { $0 >= 0 ? $0 : nil }
        totalSizeBytes = totalSizeBytes.flatMap { $0 >= 0 ? $0 : nil }
        completedBytes = completedBytes.flatMap { $0 >= 0 ? $0 : nil }
        downloadBytesPerSecond = downloadBytesPerSecond.flatMap { $0 >= 0 ? $0 : nil }
        uploadBytesPerSecond = uploadBytesPerSecond.flatMap { $0 >= 0 ? $0 : nil }
        connectedSeeders = connectedSeeders.flatMap { $0 >= 0 ? $0 : nil }
        connectedLeechers = connectedLeechers.flatMap { $0 >= 0 ? $0 : nil }
        totalSeeders = totalSeeders.flatMap { $0 >= 0 ? $0 : nil }
        totalLeechers = totalLeechers.flatMap { $0 >= 0 ? $0 : nil }
        addedOn = Self.validTimestamp(addedOn)
        lastActivity = Self.validTimestamp(lastActivity)
        amountLeft = amountLeft.flatMap { $0 >= 0 ? $0 : nil }
    }

    private static func validTimestamp(_ value: Int64?) -> Int64? {
        guard let value, value > 0, Double(value) <= Date.distantFuture.timeIntervalSince1970 else { return nil }
        return value
    }
}

/// Distinguishes omission (keep previous value) from JSON null (clear to unknown).
nonisolated enum QBittorrentPatchField<Value: Decodable & Sendable>: Sendable {
    case absent
    case value(Value?)

    func assign(to target: inout Value?) {
        if case .value(let value) = self { target = value }
    }
}

extension KeyedDecodingContainer {
    nonisolated func patch<Value: Decodable & Sendable>(_ key: Key) throws -> QBittorrentPatchField<Value> {
        contains(key) ? .value(try decodeIfPresent(Value.self, forKey: key)) : .absent
    }
}

nonisolated struct QBittorrentTorrentPatch: Decodable, Sendable {
    let name: QBittorrentPatchField<String>
    let rawState: QBittorrentPatchField<String>
    let progress: QBittorrentPatchField<Double>
    let sizeBytes: QBittorrentPatchField<Int64>
    let totalSizeBytes: QBittorrentPatchField<Int64>
    let completedBytes: QBittorrentPatchField<Int64>
    let category: QBittorrentPatchField<String>
    let rawTags: QBittorrentPatchField<String>
    let downloadBytesPerSecond: QBittorrentPatchField<Int64>
    let uploadBytesPerSecond: QBittorrentPatchField<Int64>
    let etaSeconds: QBittorrentPatchField<Int64>
    let ratio: QBittorrentPatchField<Double>
    let connectedSeeders: QBittorrentPatchField<Int>
    let connectedLeechers: QBittorrentPatchField<Int>
    let totalSeeders: QBittorrentPatchField<Int>
    let totalLeechers: QBittorrentPatchField<Int>
    let addedOn: QBittorrentPatchField<Int64>
    let lastActivity: QBittorrentPatchField<Int64>
    let amountLeft: QBittorrentPatchField<Int64>
    let tracker: QBittorrentPatchField<String>
    let savePath: QBittorrentPatchField<String>

    private enum CodingKeys: String, CodingKey {
        case name = "name"
        case rawState = "state"
        case progress = "progress"
        case sizeBytes = "size"
        case totalSizeBytes = "total_size"
        case completedBytes = "completed"
        case category = "category"
        case rawTags = "tags"
        case downloadBytesPerSecond = "dlspeed"
        case uploadBytesPerSecond = "upspeed"
        case etaSeconds = "eta"
        case ratio = "ratio"
        case connectedSeeders = "num_seeds"
        case connectedLeechers = "num_leechs"
        case totalSeeders = "num_complete"
        case totalLeechers = "num_incomplete"
        case addedOn = "added_on"
        case lastActivity = "last_activity"
        case amountLeft = "amount_left"
        case tracker
        case savePath = "save_path"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.patch(.name)
        rawState = try values.patch(.rawState)
        progress = try values.patch(.progress)
        sizeBytes = try values.patch(.sizeBytes)
        totalSizeBytes = try values.patch(.totalSizeBytes)
        completedBytes = try values.patch(.completedBytes)
        category = try values.patch(.category)
        rawTags = try values.patch(.rawTags)
        downloadBytesPerSecond = try values.patch(.downloadBytesPerSecond)
        uploadBytesPerSecond = try values.patch(.uploadBytesPerSecond)
        etaSeconds = try values.patch(.etaSeconds)
        ratio = try values.patch(.ratio)
        connectedSeeders = try values.patch(.connectedSeeders)
        connectedLeechers = try values.patch(.connectedLeechers)
        totalSeeders = try values.patch(.totalSeeders)
        totalLeechers = try values.patch(.totalLeechers)
        addedOn = try values.patch(.addedOn)
        lastActivity = try values.patch(.lastActivity)
        amountLeft = try values.patch(.amountLeft)
        tracker = try values.patch(.tracker)
        savePath = try values.patch(.savePath)
    }
}
