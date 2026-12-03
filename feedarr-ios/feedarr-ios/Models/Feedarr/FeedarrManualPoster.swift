import Foundation

nonisolated struct FeedarrPosterSearch: Decodable, Sendable {
    let results: [FeedarrPosterCandidate]
    let providersErrored: Bool?
}

nonisolated struct FeedarrPosterCandidate: Decodable, Hashable, Sendable {
    let provider: String?
    let providerId: String?
    let tmdbId: Int?
    let igdbId: Int?
    let title: String?
    let year: Int?
    let mediaType: String?
    let posterPath: String?
    let posterUrl: String?

    var providerKey: String { (provider ?? "tmdb").lowercased() }
    var canApply: Bool {
        guard ["tmdb", "igdb", "rawg", "theaudiodb", "googlebooks", "openlibrary", "comicvine", "musicbrainz"].contains(providerKey) else { return false }
        if providerKey == "tmdb" { return tmdbId != nil && posterPath?.isEmpty == false }
        guard (posterPath?.isEmpty == false || posterUrl?.isEmpty == false) else { return false }
        if providerKey == "igdb" { return igdbId != nil }
        if providerKey == "rawg" { return Int(providerId ?? "").map { $0 > 0 } == true }
        return true
    }
    var payload: Payload { Payload(candidate: self) }

    // Match Library.jsx's provider-specific bodies; never submit the preview URL as a TMDB path.
    struct Payload: Encodable, Sendable {
        let candidate: FeedarrPosterCandidate
        enum CodingKeys: String, CodingKey { case provider, providerId, tmdbId, igdbId, mediaType, posterPath }
        func encode(to encoder: Encoder) throws {
            let c = candidate
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(c.providerKey, forKey: .provider)
            if c.providerKey == "tmdb" {
                try values.encode(c.tmdbId, forKey: .tmdbId)
                try values.encode(c.mediaType, forKey: .mediaType)
                try values.encode(c.posterPath, forKey: .posterPath)
            } else {
                if c.providerKey == "igdb" { try values.encode(c.igdbId, forKey: .igdbId) }
                else { try values.encode(c.providerId, forKey: .providerId) }
                try values.encode(c.posterPath?.isEmpty == false ? c.posterPath : c.posterUrl, forKey: .posterPath)
            }
        }
    }
}

nonisolated struct FeedarrPosterMutation: Decodable, Sendable {
    let ok: Bool?
    let id: Int64?
    let releaseId: Int64?
    let title: String?
    let titleClean: String?
    let mediaType: String?
    let posterUrl: String?
    let posterFile: String?
    let enqueued: Bool?
    let coalesced: Bool?
}

/// One atomic sheet selection: release and server identity must arrive together.
nonisolated struct FeedarrPosterSelection: Identifiable, Sendable {
    let id = UUID()
    let release: FeedarrRelease
    let sourceID: UUID
    let serverURL: URL
    let usesBasicAuth: Bool
    let configurationRevision: UUID

    init(release: FeedarrRelease, source: FeedarrSource, configurationRevision: UUID) {
        self.release = release
        sourceID = source.id
        serverURL = source.serverURL
        usesBasicAuth = source.usesBasicAuth
        self.configurationRevision = configurationRevision
    }

    func matches(source: FeedarrSource?, revision: UUID) -> Bool {
        guard let source else { return false }
        return source.id == sourceID && source.serverURL == serverURL &&
            source.usesBasicAuth == usesBasicAuth && revision == configurationRevision
    }
}
