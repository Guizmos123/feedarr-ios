import Foundation
import Observation

@MainActor
@Observable
final class FeedarrManualPosterModel {
    let release: FeedarrRelease
    let revision: UUID
    private let selection: FeedarrPosterSelection?
    var title: String
    private(set) var cleanTitle: String?
    var query: String
    var mediaType: String
    private(set) var results: [FeedarrPosterCandidate] = []
    private(set) var providersErrored = false
    private(set) var hasSearched = false
    private(set) var busy = false
    private(set) var isMutating = false
    private(set) var message: String?
    private(set) var error: String?
    @ObservationIgnored private let manager: FeedarrSourcesManager
    @ObservationIgnored private let api: FeedarrAPIClient
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var token = UUID()
    @ObservationIgnored private let changed: @MainActor () async -> Void

    init(release: FeedarrRelease, manager: FeedarrSourcesManager, api: FeedarrAPIClient? = nil, selection: FeedarrPosterSelection? = nil, changed: @escaping @MainActor () async -> Void) {
        let release = selection?.release ?? release
        self.release = release
        self.manager = manager
        self.changed = changed
        let context = selection ?? manager.source.map {
            FeedarrPosterSelection(release: release, source: $0, configurationRevision: manager.configurationRevision)
        }
        self.selection = context
        revision = context?.configurationRevision ?? manager.configurationRevision
        self.api = api ?? FeedarrAPIClient(sources: manager)
        title = release.title ?? ""
        cleanTitle = release.titleClean
        query = release.titleClean ?? release.title ?? ""
        let raw = release.mediaType?.lowercased() ?? ""
        if !raw.isEmpty && raw != "unknown" { mediaType = raw }
        else {
            switch release.unifiedCategoryKey?.lowercased() {
            case "games", "game": mediaType = "game"
            case "audio": mediaType = "audio"
            case "books", "book": mediaType = "book"
            case "comics", "comic": mediaType = "comic"
            case "anime", "animation": mediaType = "anime"
            case "series", "emissions": mediaType = "series"
            default: mediaType = "movie"
            }
        }
    }

    var isCurrent: Bool {
        selection?.matches(source: manager.source, revision: manager.configurationRevision) == true && manager.loadError == nil
    }
    var canSearch: Bool { isCurrent && !busy && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var canSaveTitle: Bool { isCurrent && !busy && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func search() {
        guard canSearch else { return }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaType = mediaType
        results = []; providersErrored = false; hasSearched = false
        start {
            let response = try await self.api.searchPosters(query: query, mediaType: mediaType)
            guard self.isCurrent, !Task.isCancelled else { throw FeedarrAPIError.obsoleteResponse }
            self.results = response.results
            self.providersErrored = response.providersErrored == true
            self.hasSearched = true
        }
    }

    func saveTitle(rebind: Bool) {
        guard canSaveTitle else { return }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        mutate {
            let value = try await self.api.updatePosterTitle(id: self.release.id, title: title, rebind: rebind)
            guard (rebind ? value.releaseId : value.id) == self.release.id else { throw FeedarrAPIError.invalidJSON }
            self.title = value.title ?? title
            self.cleanTitle = value.titleClean
            self.query = value.titleClean ?? value.title ?? title
            if let mediaType = value.mediaType, !mediaType.isEmpty { self.mediaType = mediaType }
            self.results = []; self.hasSearched = false
            return rebind ? "Titre renommé et entité réassociée." : "Titre corrigé sans réassociation de l’entité."
        }
    }

    func apply(_ candidate: FeedarrPosterCandidate) {
        guard candidate.canApply else { return }
        mutate {
            let value = try await self.api.applyPoster(id: self.release.id, result: candidate)
            guard value.ok == true else { throw FeedarrAPIError.invalidJSON }
            return value.posterFile?.isEmpty == false
                ? "Poster appliqué. La liste a été actualisée et les compteurs redemandés au serveur."
                : "Choix enregistré. Le poster n’est pas encore confirmé disponible ; actualisez la liste."
        }
    }

    func retryAutomatic() {
        mutate {
            let value = try await self.api.retryPoster(id: self.release.id)
            guard value.ok == true, value.enqueued == true || value.coalesced == true else { throw FeedarrAPIError.invalidJSON }
            return "Recherche automatique mise en file. La release reste dans les manquants tant que le poster n’est pas disponible. Tirez la liste pour vérifier."
        }
    }

    private func mutate(_ operation: @escaping @MainActor () async throws -> String) {
        guard isCurrent, !busy else { return }
        isMutating = true
        start {
            defer { self.isMutating = false }
            let message: String
            do { message = try await operation() }
            catch {
                // A lost response may follow a committed write. Refresh authoritative state.
                if self.isCurrent && !Task.isCancelled {
                    self.manager.invalidateCatalogue(expectedConfiguration: self.revision)
                    await self.changed()
                }
                throw error
            }
            guard self.isCurrent, !Task.isCancelled else { throw FeedarrAPIError.obsoleteResponse }
            self.manager.invalidateCatalogue(expectedConfiguration: self.revision)
            await self.changed()
            guard self.isCurrent, !Task.isCancelled else { return }
            self.message = message
        }
    }

    private func start(_ operation: @escaping @MainActor () async throws -> Void) {
        guard isCurrent, !busy else { return }
        busy = true; error = nil; message = nil
        let id = UUID(); token = id
        task = Task {
            defer { if self.token == id { self.busy = false; self.task = nil } }
            do {
                guard self.isCurrent else { throw FeedarrAPIError.obsoleteResponse }
                try await operation()
            } catch {
                guard self.token == id, self.isCurrent, !Task.isCancelled else { return }
                self.error = "L’opération n’a pas pu être confirmée. Vérifiez la connexion et l’authentification, puis actualisez avant de réessayer."
            }
        }
    }

    func cancel() {
        token = UUID(); task?.cancel(); task = nil; busy = false; isMutating = false
    }
}
