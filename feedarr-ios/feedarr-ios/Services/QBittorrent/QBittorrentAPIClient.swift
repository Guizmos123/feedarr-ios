import Foundation

/// Independent of FeedarrAPIClient. Future endpoints share this source/revision boundary.
@MainActor
final class QBittorrentAPIClient {
    private let sources: QBittorrentSourcesManager

    init(sources: QBittorrentSourcesManager) { self.sources = sources }

    func perform(_ action: QBittorrentTorrentAction, target: QBittorrentTorrentTarget) async throws {
        try validate(source: target.source, revision: target.revision)
        try QBittorrentTorrentTarget.validateHash(target.hash)
        let session = try sources.session(for: target.source)
        do {
            try await session.perform(action, hash: target.hash)
            try Task.checkCancellation()
            try validate(source: target.source, revision: target.revision)
        } catch {
            try Task.checkCancellation()
            try validate(source: target.source, revision: target.revision)
            throw error
        }
    }

    func mainData(rid: Int, source: QBittorrentSource, revision: UUID) async throws -> QBittorrentMainDataPayload {
        try validate(source: source, revision: revision)
        let session = try sources.session(for: source)
        do {
            let result = try await session.mainData(rid: rid)
            try Task.checkCancellation()
            try validate(source: source, revision: revision)
            return result
        } catch {
            try Task.checkCancellation()
            try validate(source: source, revision: revision)
            throw error
        }
    }

    func activeServerVersions() async throws -> QBittorrentServerVersions {
        guard let source = sources.source else { throw QBittorrentError.sourceNotFound }
        let revision = sources.configurationRevision
        let session = try sources.session(for: source)
        do {
            let result = try await session.versions()
            try Task.checkCancellation()
            try validate(source: source, revision: revision)
            return result
        } catch {
            try Task.checkCancellation()
            try validate(source: source, revision: revision)
            throw error
        }
    }

    private func validate(source: QBittorrentSource, revision: UUID) throws {
        guard sources.configurationRevision == revision, sources.source == source, sources.loadError == nil else {
            throw QBittorrentError.obsoleteResponse
        }
    }
}
