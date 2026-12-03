import Foundation

/// Immutable source binding: a hash alone is never a sufficient command target.
nonisolated struct QBittorrentTorrentTarget: Identifiable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let source: QBittorrentSource
    let revision: UUID
    let hash: String
    var id: QBittorrentTorrent.ID { .init(sourceID: source.id, hash: hash) }
    var description: String { "QBittorrentTorrentTarget(redacted)" }
    var debugDescription: String { description }

    func isCurrent(source: QBittorrentSource?, revision: UUID) -> Bool {
        self.source == source && self.revision == revision
    }

    static func validateHash(_ hash: String) throws {
        guard [40, 64].contains(hash.utf8.count),
              hash.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw QBittorrentError.invalidTorrentHash
        }
    }
}

nonisolated enum QBittorrentTorrentAction: Equatable, Sendable {
    case pause, resume, recheck, reannounce
    case delete(deleteFiles: Bool)

    var title: String {
        switch self {
        case .pause: "Mettre en pause"
        case .resume: "Reprendre"
        case .recheck: "Revérifier"
        case .reannounce: "Réannoncer"
        case .delete: "Supprimer"
        }
    }

    var isDeletion: Bool { if case .delete = self { return true }; return false }

    func endpoint(versions: QBittorrentServerVersions) -> String {
        let modern = versions.application.hasPrefix("v5.") || versions.application.hasPrefix("5.")
        switch self {
        case .pause: return modern ? "stop" : "pause"
        case .resume: return modern ? "start" : "resume"
        case .recheck: return "recheck"
        case .reannounce: return "reannounce"
        case .delete: return "delete"
        }
    }

    func form(hash: String) throws -> [(String, String)] {
        try QBittorrentTorrentTarget.validateHash(hash)
        var fields = [("hashes", hash)]
        if case .delete(let deleteFiles) = self { fields.append(("deleteFiles", deleteFiles ? "true" : "false")) }
        return fields
    }
}
