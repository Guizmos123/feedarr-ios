//
//  FeedarrReleasesModel.swift
//  Yattee
//
//  Sequential, in-memory cursor pagination for the active Feedarr source.
//

import Foundation
import Observation

nonisolated enum FeedarrReleasesFailure: Equatable, Sendable {
    case offline, authentication, invalidResponse, server, other

    var message: String {
        switch self {
        case .offline: "Le serveur Feedarr est injoignable. Vérifiez votre connexion."
        case .authentication: "Vérifiez les identifiants du serveur dans Réglages."
        case .invalidResponse: "La réponse du serveur est invalide ou incompatible."
        case .server: "Le serveur Feedarr a refusé la requête. Réessayez ultérieurement."
        case .other: "La librairie n’a pas pu être chargée."
        }
    }

    init(_ error: Error) {
        switch error {
        case FeedarrAPIError.transport(.networkUnavailable), FeedarrAPIError.transport(.timeout): self = .offline
        case FeedarrAPIError.credentialsMissing, FeedarrAPIError.credentialsUnavailable,
             FeedarrAPIError.http(.unauthorized, _), FeedarrAPIError.http(.forbidden, _): self = .authentication
        case FeedarrAPIError.invalidJSON: self = .invalidResponse
        case FeedarrAPIError.http: self = .server
        default: self = .other
        }
    }
}

@MainActor
@Observable
final class FeedarrReleasesModel {
    typealias LoadPage = @MainActor @Sendable (_ query: String?, _ cursor: String?, _ sort: FeedarrReleasesSort, _ category: FeedarrTopCategory?) async throws -> FeedarrReleasesResponse
    typealias Debounce = @Sendable () async throws -> Void

    private(set) var items: [FeedarrRelease] = []
    private(set) var hasLoadedInitial = false
    private(set) var isLoadingInitial = false
    private(set) var isLoadingNextPage = false
    private(set) var hasMore = false
    private(set) var nextCursor: String?
    /// Insertion boundary only; metrics and categories can still change between pages.
    private(set) var snapshotMaxId: Int64?
    private(set) var failure: FeedarrReleasesFailure?
    /// Safe typed diagnostics for the missing-posters screen; never expose a server body or URL.
    private(set) var failureDetail: String?
    /// Changes only when replacing the catalogue, never when changing segments or appending.
    private(set) var catalogGeneration = UUID()
    private(set) var searchText = ""
    private(set) var query: String?
    private(set) var isDebouncing = false
    private(set) var selectedSort: FeedarrReleasesSort = .date
    private(set) var selectedCategory: FeedarrTopCategory?

    @ObservationIgnored private let sources: FeedarrSourcesManager
    @ObservationIgnored private let loadPage: LoadPage
    @ObservationIgnored private var catalogueRevision: UUID
    @ObservationIgnored private var revision: UUID
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var identifiers: Set<Int64> = []
    @ObservationIgnored private var consumedCursors: Set<String> = []
    @ObservationIgnored private var failedRequest: Request?
    @ObservationIgnored private let debounce: Debounce
    @ObservationIgnored private var debounceTask: Task<Void, Never>?

    init(sources: FeedarrSourcesManager,
         debounce: @escaping Debounce = { try await Task.sleep(for: .milliseconds(300)) },
         loadPage: @escaping LoadPage) {
        self.sources = sources
        self.loadPage = loadPage
        self.debounce = debounce
        revision = sources.configurationRevision
        catalogueRevision = sources.catalogueRevision
        observeConfiguration()
    }

    /// Hide old-server data immediately, before the observation callback reloads.
    var isCurrentConfiguration: Bool { revision == sources.configurationRevision && catalogueRevision == sources.catalogueRevision }

    var isLoading: Bool { isLoadingInitial || isLoadingNextPage }
    var isEmpty: Bool { hasLoadedInitial && items.isEmpty }
    var isAtEnd: Bool { hasLoadedInitial && !hasMore }
    var hasActiveFilters: Bool { selectedSort != .date || selectedCategory != nil }

    func selectSort(_ sort: FeedarrReleasesSort) {
        guard sort != selectedSort else { return }
        selectedSort = sort
        reloadForFilterChange()
    }

    func selectCategory(_ category: FeedarrTopCategory?) {
        guard category != selectedCategory else { return }
        selectedCategory = category
        reloadForFilterChange()
    }

    private func reloadForFilterChange() {
        debounceTask?.cancel()
        debounceTask = nil
        isDebouncing = false
        cancelRequest()
        resetCatalogue()
        synchronizeConfiguration(reload: false)
        loadIfNeeded()
    }

    func updateSearchText(_ text: String) {
        searchText = text
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextQuery = normalized.isEmpty ? nil : normalized
        guard query != nextQuery else { return }
        query = nextQuery
        debounceTask?.cancel()
        cancelRequest()
        resetCatalogue()
        isDebouncing = true
        let wait = debounce
        debounceTask = Task { [weak self] in
            try? await wait()
            guard !Task.isCancelled, let self else { return }
            self.isDebouncing = false
            self.debounceTask = nil
            self.synchronizeConfiguration(reload: false)
            self.loadIfNeeded()
        }
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        synchronizeConfiguration(reload: false)
        if visible { loadIfNeeded() } else { cancelRequest() }
    }

    func loadNextPage() {
        synchronizeConfiguration()
        guard hasLoadedInitial, hasMore, let nextCursor, failure == nil else { return }
        _ = start(.next(nextCursor))
    }

    func itemAppeared(_ id: Int64) {
        guard items.suffix(10).contains(where: { $0.id == id }) else { return }
        loadNextPage()
    }

    func retry() {
        synchronizeConfiguration()
        guard let failedRequest else { return }
        _ = start(failedRequest)
    }

    func refresh() async {
        synchronizeConfiguration(reload: false)
        guard visible, configured else { return }
        debounceTask?.cancel()
        debounceTask = nil
        isDebouncing = false
        cancelRequest()
        guard let task = start(.first) else { return }
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private enum Request: Sendable {
        case first
        case next(String)
        var cursor: String? { if case .next(let cursor) = self { cursor } else { nil } }
    }

    private var configured: Bool { sources.source != nil && sources.loadError == nil }

    private func loadIfNeeded() {
        guard !hasLoadedInitial, failure == nil else { return }
        _ = start(.first)
    }

    @discardableResult
    private func start(_ request: Request) -> Task<Void, Never>? {
        guard visible, configured, !isLoading, !isDebouncing else { return nil }
        let token = UUID()
        requestID = token
        let configuration = revision
        let loader = loadPage
        let query = self.query
        let sort = selectedSort
        let category = selectedCategory
        failure = nil
        failureDetail = nil
        failedRequest = nil
        isLoadingInitial = request.cursor == nil
        isLoadingNextPage = request.cursor != nil
        let task = Task { [weak self] in
            do {
                let response = try await loader(query, request.cursor, sort, category)
                guard let self, self.accepts(token, configuration: configuration) else { return }
                self.finishLoading()
                guard !Task.isCancelled else { return }
                let next = response.pagination.nextCursor
                if response.pagination.hasMore {
                    guard let next, !next.isEmpty,
                          request.cursor == nil || (next != request.cursor && !self.consumedCursors.contains(next)) else {
                        self.failure = .invalidResponse
                        self.failureDetail = "Pagination invalide : le serveur annonce une suite sans nouveau curseur utilisable."
                        self.failedRequest = request
                        return
                    }
                }
                if request.cursor == nil {
                    self.items = []
                    self.identifiers = []
                    self.consumedCursors = []
                    self.catalogGeneration = UUID()
                }
                for release in response.items where self.identifiers.insert(release.id).inserted {
                    self.items.append(release)
                }
                if let cursor = request.cursor { self.consumedCursors.insert(cursor) }
                self.hasLoadedInitial = true
                self.hasMore = response.pagination.hasMore
                self.nextCursor = response.pagination.hasMore ? next : nil
                self.snapshotMaxId = response.pagination.snapshotMaxId
            } catch {
                guard let self, self.accepts(token, configuration: configuration) else { return }
                self.finishLoading()
                if !Task.isCancelled && !(error is CancellationError) && (error as? FeedarrAPIError) != .cancelled {
                    self.failure = FeedarrReleasesFailure(error)
                    self.failureDetail = Self.detail(for: error)
                    self.failedRequest = request
                }
            }
        }
        requestTask = task
        return task
    }

    private static func detail(for error: Error) -> String {
        switch error {
        case FeedarrAPIError.transport(let cause):
            switch cause {
            case .responseTooLarge(let maximumBytes):
                return "Réponse trop volumineuse : limite de \(maximumBytes.formatted()) octets dépassée."
            case .redirectForbidden:
                return "Redirection refusée : vérifiez le proxy et l’adresse du serveur Feedarr."
            case .invalidTLS:
                return "Certificat TLS refusé : vérifiez le certificat du serveur Feedarr."
            case .invalidURL:
                return "Adresse du serveur invalide."
            case .incompleteCredentials, .insecureBasicAuth, .unauthorized, .forbidden:
                return "Authentification invalide ; Basic Auth nécessite HTTPS."
            case .invalidHTTPResponse:
                return "La réponse reçue n’est pas une réponse HTTP valide."
            default:
                return cause.localizedDescription
            }
        case FeedarrAPIError.http(let cause, _):
            // Error descriptions are generated locally; ProblemDetails can contain sensitive diagnostics.
            return cause.localizedDescription
        case FeedarrAPIError.obsoleteResponse:
            return "Réponse obsolète : la configuration ou les identifiants ont changé pendant la requête."
        case FeedarrAPIError.invalidJSON:
            return "Le JSON reçu ne correspond pas au contrat releases (items, pagination et query)."
        case FeedarrAPIError.credentialsMissing, FeedarrAPIError.credentialsUnavailable:
            return "Les identifiants Keychain du serveur sont absents ou inaccessibles."
        case FeedarrAPIError.configurationUnavailable, FeedarrAPIError.sourceNotConfigured:
            return "La configuration du serveur sélectionné est indisponible."
        case FeedarrAPIError.cancelled, is CancellationError:
            return "Chargement annulé."
        default:
            return "Erreur de chargement non reconnue ; aucune réponse valide n’a été confirmée."
        }
    }

    private func accepts(_ token: UUID, configuration: UUID) -> Bool {
        synchronizeConfiguration()
        return requestID == token && revision == configuration && visible && configured
    }

    private func finishLoading() {
        isLoadingInitial = false
        isLoadingNextPage = false
        requestTask = nil
    }

    private func cancelRequest() {
        requestID = UUID()
        requestTask?.cancel()
        finishLoading()
    }

    private func synchronizeConfiguration(reload: Bool = true) {
        guard revision != sources.configurationRevision || catalogueRevision != sources.catalogueRevision else { return }
        revision = sources.configurationRevision
        catalogueRevision = sources.catalogueRevision
        cancelRequest()
        resetCatalogue()
        if reload { loadIfNeeded() }
    }

    private func resetCatalogue() {
        items = []
        identifiers = []
        consumedCursors = []
        hasLoadedInitial = false
        hasMore = false
        nextCursor = nil
        snapshotMaxId = nil
        failure = nil
        failureDetail = nil
        failedRequest = nil
        catalogGeneration = UUID()
    }

    private func observeConfiguration() {
        withObservationTracking {
            _ = sources.configurationRevision
            _ = sources.catalogueRevision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.synchronizeConfiguration()
                self.observeConfiguration()
            }
        }
    }
}
