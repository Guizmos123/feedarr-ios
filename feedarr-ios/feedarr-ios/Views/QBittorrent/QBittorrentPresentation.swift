import Foundation
import SwiftUI

nonisolated enum QBittorrentFormatting {
    static func bytes(_ value: Int64?) -> String {
        guard let value, value >= 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func rate(_ value: Int64?) -> String {
        guard let value, value >= 0 else { return "—" }
        return bytes(value) + "/s"
    }

    static func axisRate(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < Double(Int64.max) else { return "—" }
        return rate(Int64(value))
    }

    static func eta(_ value: Int64?) -> String {
        guard let value, (0..<8_640_000).contains(value) else { return "ETA inconnue" }
        if value < 60 {
            return "ETA " + Duration.seconds(value).formatted(.units(allowed: [.seconds], width: .abbreviated))
        }
        return "ETA " + Duration.seconds(value).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
    }

    static func timestamp(_ value: Int64?) -> String {
        guard let value, value > 0, Double(value) <= Date.distantFuture.timeIntervalSince1970 else { return "Inconnue" }
        return Date(timeIntervalSince1970: Double(value)).formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
    }
}

extension QBittorrentTorrentState {
    nonisolated var title: String {
        switch self {
        case .error: "Erreur"
        case .missingFiles: "Fichiers manquants"
        case .uploading: "Envoi"
        case .stalledUP: "Partage sans pair"
        case .queuedUP: "Envoi en attente"
        case .checkingUP: "Vérification du partage"
        case .forcedUP: "Envoi forcé"
        case .downloading: "Téléchargement"
        case .stalledDL: "Téléchargement bloqué"
        case .queuedDL: "Téléchargement en attente"
        case .checkingDL: "Vérification"
        case .forcedDL: "Téléchargement forcé"
        case .metaDL: "Métadonnées"
        case .forcedMetaDL: "Métadonnées forcées"
        case .pausedUP, .stoppedUP: "Partage arrêté"
        case .pausedDL, .stoppedDL: "Téléchargement arrêté"
        case .checkingResumeData: "Vérification de la reprise"
        case .moving: "Déplacement"
        case .allocating: "Allocation de l’espace"
        case .unknown: "État inconnu"
        }
    }
}

extension QBittorrentTorrentState.Group {
    nonisolated var title: String {
        switch self {
        case .downloading: "Téléchargement"
        case .seeding: "Envoi"
        case .paused: "Arrêtés"
        case .queued: "En attente"
        case .stalled: "Bloqués / sans pair"
        case .checking: "Vérification"
        case .moving: "Déplacement"
        case .error: "Erreurs"
        case .unknown: "État inconnu"
        }
    }
}

extension QBittorrentTorrent {
    nonisolated var remainingBytes: Int64? {
        if let amountLeft, amountLeft >= 0 { return amountLeft }
        guard let total = sizeBytes ?? totalSizeBytes, total >= 0,
              let completedBytes, completedBytes >= 0, completedBytes <= total else { return nil }
        return total - completedBytes
    }

    nonisolated var connectedPeerCount: Int? {
        guard let connectedSeeders, connectedSeeders >= 0, let connectedLeechers, connectedLeechers >= 0 else { return nil }
        let (count, overflow) = connectedSeeders.addingReportingOverflow(connectedLeechers)
        return overflow ? nil : count
    }

    nonisolated var trackerHost: String? {
        guard let tracker else { return nil }
        return URLComponents(string: tracker)?.host
    }

    nonisolated var pauseResumeAction: QBittorrentTorrentAction? {
        switch state {
        case .pausedDL, .pausedUP, .stoppedDL, .stoppedUP: return .resume
        case .unknown, .error, .missingFiles: return nil
        default: return .pause
        }
    }
    nonisolated var displayName: String {
        guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Nom inconnu" }
        return name
    }

    nonisolated var isComplete: Bool {
        if let progress { return progress >= 1 }
        return [.uploading, .forcedUP, .stalledUP, .pausedUP, .stoppedUP, .queuedUP, .checkingUP].contains(state)
    }

    var progressColor: Color {
        if state.group == .error { return .red }
        if isComplete { return .green }
        switch state.group {
        case .paused, .queued, .stalled, .checking, .moving: return .orange
        case .downloading: return .blue
        default: return .secondary
        }
    }
}
