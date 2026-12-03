import Foundation
import Observation

@MainActor
@Observable
final class FeedarrStatsModel {
    private(set) var revision: UUID
    private(set) var posters: FeedarrPosterStats?
    private(set) var status: FeedarrSystemStatus?
    private(set) var summary: FeedarrStatsSummary?
    private(set) var releases: FeedarrStatsReleases?
    private(set) var overviews: [Int: FeedarrStatsOverview] = [:]
    private(set) var missingPosterIncreases: [Int: Bool] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var isLoading = false
    @ObservationIgnored private var catalogueRevision: UUID
    @ObservationIgnored private let manager: FeedarrSourcesManager
    @ObservationIgnored private let api: FeedarrAPIClient
    @ObservationIgnored private var expirations: [String: Date] = [:]
    @ObservationIgnored private var retryAfter: [String: Date] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var token = UUID()

    init(manager: FeedarrSourcesManager) {
        self.manager = manager
        api = FeedarrAPIClient(sources: manager)
        revision = manager.configurationRevision
        catalogueRevision = manager.catalogueRevision
    }

    func load(days: Int, force: Bool = false, includePosters: Bool = false) async {
        cancel()
        if revision != manager.configurationRevision {
            revision = manager.configurationRevision
            posters = nil; status = nil; summary = nil; releases = nil; overviews = [:]
            missingPosterIncreases = [:]
            errors = [:]; expirations = [:]; retryAfter = [:]
        }
        // Library mutations must bypass the metrics cache on the next Stats load.
        if catalogueRevision != manager.catalogueRevision {
            catalogueRevision = manager.catalogueRevision
            invalidatePosterMetrics()
        }
        guard manager.source != nil, manager.loadError == nil else { return }
        let id = token
        let periodKey = "feedarr-\(days)"
        isLoading = true
        let flight = Task { [weak self] in
            guard let self else { return }
            defer { if self.token == id { self.isLoading = false; self.task = nil } }
            // Only the Posters detail requests this complementary snapshot.
            if includePosters && self.shouldFetch("posters", force: force) {
                do {
                    let value = try await self.api.posterStats()
                    guard self.accepts(id) else { return }
                    self.posters = value
                    self.succeeded("posters")
                } catch { if self.accepts(id) { self.failed("posters", error) } }
            }
            guard self.accepts(id) else { return }
            // Sequential requests limit bursts against the stats-heavy rate limiter.
            if self.shouldFetch("summary", force: force) {
                do {
                    let value = try await self.api.statsSummary()
                    guard self.accepts(id) else { return }
                    self.summary = value
                    self.succeeded("summary")
                } catch { if self.accepts(id) { self.failed("summary", error) } }
            }
            guard self.accepts(id) else { return }
            if self.shouldFetch("status", force: force) {
                do {
                    let value = try await self.api.systemStatus()
                    guard self.accepts(id) else { return }
                    self.status = value
                    self.succeeded("status")
                } catch { if self.accepts(id) { self.failed("status", error) } }
            }
            guard self.accepts(id) else { return }
            if self.shouldFetch(periodKey, force: force) {
                do {
                    let value = try await self.api.statsFeedarr(days: days)
                    guard self.accepts(id) else { return }
                    self.recordMissingPosters(value, days: days)
                    self.overviews[days] = value
                    self.succeeded(periodKey)
                } catch { if self.accepts(id) { self.failed(periodKey, error) } }
            }
            guard self.accepts(id) else { return }
            if self.shouldFetch("releases", force: force) {
                do {
                    let value = try await self.api.statsReleases()
                    guard self.accepts(id) else { return }
                    self.releases = value
                    self.succeeded("releases")
                } catch { if self.accepts(id) { self.failed("releases", error) } }
            }
        }
        task = flight
        await withTaskCancellationHandler { await flight.value } onCancel: { flight.cancel() }
    }

    func invalidatePosterMetrics() {
        for key in Array(expirations.keys) where key == "posters" || key == "summary" || key == "releases" || key.hasPrefix("feedarr-") {
            expirations[key] = nil
        }
    }

    func cancel() {
        token = UUID()
        task?.cancel()
        task = nil
        isLoading = false
    }

    private func recordMissingPosters(_ overview: FeedarrStatsOverview, days: Int) {
        missingPosterIncreases[days] = nil
        guard let source = manager.source,
              let total = overview.releasesCount, let withPoster = overview.releasesWithPoster,
              total >= 0, withPoster >= 0, withPoster <= total else { return }
        // Global counts, independent of the chart period. Keep the last real sample
        // across view/app lifetimes, isolated by server identity and normalized URL.
        let key = "feedarr.stats.missingPosters.\(source.id.uuidString).\(source.serverURL.absoluteString)"
        let count = total - withPoster
        if let previous = UserDefaults.standard.object(forKey: key) as? Int, previous != count {
            missingPosterIncreases[days] = count > previous
        }
        UserDefaults.standard.set(count, forKey: key)
    }

    private func accepts(_ id: UUID) -> Bool {
        !Task.isCancelled && token == id && revision == manager.configurationRevision && manager.loadError == nil
    }
    private func shouldFetch(_ key: String, force: Bool) -> Bool {
        if let retry = retryAfter[key], retry > Date() { return false }
        return force || (expirations[key] ?? .distantPast) <= Date()
    }
    private func succeeded(_ key: String) {
        expirations[key] = Date().addingTimeInterval(300)
        retryAfter[key] = nil
        errors[key] = nil
    }
    private func failed(_ key: String, _ error: Error) {
        var delay: TimeInterval = 30
        let message: String
        switch error {
        case FeedarrAPIError.http(.rateLimited(let seconds), _), FeedarrAPIError.transport(.rateLimited(let seconds)):
            delay = max(30, Double(seconds ?? 60))
            message = "Serveur sollicité : réessayez dans quelques instants."
        case FeedarrAPIError.http(.notFound, _):
            message = "Statistiques indisponibles sur cette version du serveur."
        case FeedarrAPIError.http(.unauthorized, _), FeedarrAPIError.http(.forbidden, _),
             FeedarrAPIError.credentialsMissing, FeedarrAPIError.credentialsUnavailable:
            message = "Vérifiez l’authentification du serveur dans Réglages."
        default:
            message = "Impossible de charger ces statistiques. Vérifiez le serveur puis réessayez."
        }
        errors[key] = message
        retryAfter[key] = Date().addingTimeInterval(delay)
    }
}
