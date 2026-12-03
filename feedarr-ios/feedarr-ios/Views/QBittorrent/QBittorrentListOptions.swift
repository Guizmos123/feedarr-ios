import Foundation

nonisolated struct QBittorrentListOptions: Hashable, Sendable {
    enum QuickFilter: String, CaseIterable, Identifiable, Sendable {
        case all, active, uploading, completed
        var id: String { rawValue }
        var title: String {
            switch self { case .all: "Tous"; case .active: "Actifs"; case .uploading: "Envoi"; case .completed: "Terminés" }
        }
    }

    enum Sort: String, CaseIterable, Identifiable, Sendable {
        case addedDate, lastActivity, name, size, progress, downloadSpeed, uploadSpeed, eta, ratio
        var id: String { rawValue }
        var title: String {
            switch self {
            case .addedDate: "Date d’ajout"
            case .lastActivity: "Dernière activité"
            case .name: "Nom"
            case .size: "Taille"
            case .progress: "Progression"
            case .downloadSpeed: "Débit de réception"
            case .uploadSpeed: "Débit d’envoi"
            case .eta: "Temps restant"
            case .ratio: "Ratio"
            }
        }

        var ascendingTitle: String {
            switch self {
            case .addedDate: "Ancien → récent"
            case .lastActivity: "Ancienne → récente"
            default: "Croissant"
            }
        }

        var descendingTitle: String {
            switch self {
            case .addedDate: "Récent → ancien"
            case .lastActivity: "Récente → ancienne"
            default: "Décroissant"
            }
        }
    }

    var quickFilter: QuickFilter = .all
    var query = ""
    var state: QBittorrentTorrentState.Group?
    /// nil: all categories; empty string: explicitly uncategorized.
    var category: String?
    var sort: Sort = .addedDate
    var ascending = false

    var hasAdditionalFilters: Bool { state != nil || category != nil || sort != .addedDate || ascending }

    @concurrent
    func project(_ snapshot: QBittorrentMonitorSnapshot) async throws -> QBittorrentListProjection {
        try Task.checkCancellation()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [QBittorrentTorrent] = []
        for torrent in snapshot.torrents.values {
            try Task.checkCancellation()
            let matchesQuick: Bool
            switch quickFilter {
            case .all: matchesQuick = true
            case .active: matchesQuick = [.downloading, .seeding].contains(torrent.state.group)
            case .uploading: matchesQuick = [.uploading, .forcedUP, .stalledUP].contains(torrent.state)
            case .completed: matchesQuick = torrent.isComplete
            }
            guard matchesQuick, state.map({ $0 == torrent.state.group }) ?? true,
                  category.map({ $0 == torrent.category }) ?? true,
                  query.isEmpty || torrent.displayName.localizedStandardContains(query) || torrent.hash.localizedStandardContains(query) else { continue }
            result.append(torrent)
        }
        result.sort { lhs, rhs in
            let order: ComparisonResult
            switch sort {
            case .addedDate: order = compare(lhs.addedOn, rhs.addedOn)
            case .lastActivity: order = compare(lhs.lastActivity, rhs.lastActivity)
            case .name:
                let comparison = lhs.displayName.localizedStandardCompare(rhs.displayName)
                order = ascending ? comparison : Self.reversed(comparison)
            case .size: order = compare(lhs.sizeBytes ?? lhs.totalSizeBytes, rhs.sizeBytes ?? rhs.totalSizeBytes)
            case .progress: order = compare(lhs.progress, rhs.progress)
            case .downloadSpeed: order = compare(lhs.downloadBytesPerSecond, rhs.downloadBytesPerSecond)
            case .uploadSpeed: order = compare(lhs.uploadBytesPerSecond, rhs.uploadBytesPerSecond)
            case .eta: order = compare(lhs.etaSeconds, rhs.etaSeconds)
            case .ratio: order = compare(lhs.ratio, rhs.ratio)
            }
            if order != .orderedSame { return order == .orderedAscending }
            let nameOrder = lhs.displayName.localizedStandardCompare(rhs.displayName)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.hash < rhs.hash
        }
        try Task.checkCancellation()
        return QBittorrentListProjection(sourceID: snapshot.sourceID,
            revision: snapshot.configurationRevision, torrents: result)
    }

    private func compare<Value: Comparable>(_ lhs: Value?, _ rhs: Value?) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedDescending
        case (_, nil): return .orderedAscending
        case let (lhs?, rhs?):
            if lhs == rhs { return .orderedSame }
            return (lhs < rhs) == ascending ? .orderedAscending : .orderedDescending
        }
    }

    private static func reversed(_ value: ComparisonResult) -> ComparisonResult {
        value == .orderedAscending ? .orderedDescending : value == .orderedDescending ? .orderedAscending : .orderedSame
    }
}

nonisolated struct QBittorrentListProjection: Sendable {
    let sourceID: UUID
    let revision: UUID
    let torrents: [QBittorrentTorrent]
}
