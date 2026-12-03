import Foundation
import Observation
import SwiftUI

/// One future screen owns one store. Hidden / inactive by default: construction never starts networking.
@MainActor
@Observable
final class QBittorrentMonitorStore {
    enum ConnectionState: Equatable {
        case idle, paused, connecting, live
        case retrying(message: String, retryAt: Date)
        case failed(message: String)
    }

    private(set) var connectionState: ConnectionState = .idle
    private(set) var isPolling = false
    private(set) var operationTarget: QBittorrentTorrent.ID?
    private var retainedSnapshot: QBittorrentMonitorSnapshot?

    /// A source switch hides the previous server synchronously, even before Observation's callback runs.
    var snapshot: QBittorrentMonitorSnapshot? {
        guard let value = retainedSnapshot, value.sourceID == sources.source?.id,
              value.configurationRevision == sources.configurationRevision else { return nil }
        return value
    }

    var isStale: Bool {
        guard let snapshot, eligible, connectionState == .live else { return true }
        return Date().timeIntervalSince(snapshot.receivedAt) > 6
    }

    /// Clip against now too: reopening an old snapshot never displays expired chart points.
    var speedHistory: [QBittorrentSpeedSample] {
        let now = Date()
        return (snapshot?.speedHistory ?? []).filter { $0.date >= now.addingTimeInterval(-60) && $0.date <= now }
    }

    @ObservationIgnored private let sources: QBittorrentSourcesManager
    @ObservationIgnored private let security: FeedarrAppSecurity
    @ObservationIgnored private let api: QBittorrentAPIClient
    @ObservationIgnored private let engine = QBittorrentSyncEngine()
    @ObservationIgnored private var pageVisible = false
    @ObservationIgnored private var scenePhase: ScenePhase = .inactive
    @ObservationIgnored private var context: Context?
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var failureCount = 0
    @ObservationIgnored private var terminalMessage: String?
    @ObservationIgnored private var forceFullUpdate = true
    @ObservationIgnored private var historyInterrupted = true
    @ObservationIgnored private var nextPollDelay: Duration = .zero

    private struct Context: Equatable {
        let source: QBittorrentSource
        let revision: UUID
    }

    private struct Work {
        let context: Context
        let previous: QBittorrentMonitorSnapshot?
        let rid: Int
        let historyInterrupted: Bool
    }

    init(sources: QBittorrentSourcesManager, security: FeedarrAppSecurity? = nil) {
        self.sources = sources
        self.security = security ?? .shared
        api = QBittorrentAPIClient(sources: sources)
        observeEnvironment()
        reconcile()
    }

    deinit { pollingTask?.cancel() }

    /// Future UI calls on appearance, tab selection, scene-phase changes and disappearance.
    /// Keep these inputs per scene; another foreground window must not activate this page.
    func setLifecycle(pageVisible: Bool, scenePhase: ScenePhase) {
        if !eligible { nextPollDelay = .zero }
        self.pageVisible = pageVisible
        self.scenePhase = scenePhase
        reconcile()
    }

    /// Explicit retry only; rejected credentials remain blocked by the lot-1 session until reconfigured.
    func retry() {
        cancelPolling()
        terminalMessage = nil
        failureCount = 0
        nextPollDelay = .zero
        reconcile()
    }

    func target(for torrent: QBittorrentTorrent) throws -> QBittorrentTorrentTarget {
        guard let source = sources.source, source.id == torrent.sourceID,
              snapshot?.torrents[torrent.hash] != nil else { throw QBittorrentError.torrentUnavailable }
        try QBittorrentTorrentTarget.validateHash(torrent.hash)
        return QBittorrentTorrentTarget(source: source, revision: sources.configurationRevision, hash: torrent.hash)
    }

    func isCurrent(_ target: QBittorrentTorrentTarget) -> Bool {
        target.isCurrent(source: sources.source, revision: sources.configurationRevision) && sources.loadError == nil
    }

    func canAct(on target: QBittorrentTorrentTarget) -> Bool {
        isCurrent(target) && eligible && !isStale && snapshot?.torrents[target.hash] != nil
    }

    /// Exclusively borrows the existing session, then refreshes the same snapshot before resuming its one loop.
    /// Returns a refresh warning separately: a successful mutation must never be presented as safe to replay.
    func perform(_ action: QBittorrentTorrentAction, target: QBittorrentTorrentTarget) async throws -> String? {
        guard operationTarget == nil else { throw QBittorrentError.operationInProgress }
        guard isCurrent(target) else { throw QBittorrentError.obsoleteResponse }
        guard canAct(on: target) else { throw QBittorrentError.staleTorrentData }
        operationTarget = target.id
        cancelPolling()
        let previous = pollingTask
        defer {
            operationTarget = nil
            reconcile()
        }
        await previous?.value
        try Task.checkCancellation()
        guard isCurrent(target), eligible else { throw QBittorrentError.obsoleteResponse }
        guard canAct(on: target) else { throw QBittorrentError.staleTorrentData }
        try await api.perform(action, target: target)
        // No second timer: a single immediate read updates the list and the presented detail together.
        let token = generation
        do {
            guard isCurrent(target), eligible else { throw QBittorrentError.obsoleteResponse }
            let previousSnapshot = snapshot
            let payload = try await api.mainData(rid: previousSnapshot?.rid ?? 0,
                                               source: target.source, revision: target.revision)
            let refreshed = try await engine.merge(payload, previous: previousSnapshot,
                sourceID: target.source.id, revision: target.revision, receivedAt: Date(), historyInterrupted: true)
            try Task.checkCancellation()
            guard publish(refreshed, token: token) else { throw QBittorrentError.obsoleteResponse }
            nextPollDelay = .seconds(2)
            return nil
        } catch {
            guard isCurrent(target) else { throw QBittorrentError.obsoleteResponse }
            if let delay = recordFailure(error, token: token) { nextPollDelay = .seconds(delay) }
            return "Commande envoyée. Actualisation en attente : \(QBittorrentError.message(for: error))"
        }
    }

    private var currentContext: Context? {
        sources.source.map { Context(source: $0, revision: sources.configurationRevision) }
    }

    private var eligible: Bool {
        pageVisible && scenePhase == .active && security.isForegroundActive && !security.isLocked &&
            sources.source != nil && sources.loadError == nil
    }

    private func reconcile() {
        let next = currentContext
        if context != next {
            cancelPolling()
            context = next
            // Never reuse a cursor or history across sources, URLs, credentials or configuration revisions.
            retainedSnapshot = nil
            forceFullUpdate = true
            terminalMessage = nil
            failureCount = 0
            nextPollDelay = .zero
        }
        guard eligible else {
            cancelPolling()
            if let error = sources.loadError { connectionState = .failed(message: QBittorrentError.message(for: error)) }
            else { connectionState = next == nil ? .idle : .paused }
            return
        }
        guard operationTarget == nil else { return }
        if let terminalMessage { connectionState = .failed(message: terminalMessage); return }
        guard !isPolling else { return }
        startPolling()
    }

    private func cancelPolling() {
        generation = UUID()
        pollingTask?.cancel()
        isPolling = false
        historyInterrupted = true
    }

    private func startPolling() {
        let previousTask = pollingTask
        let token = UUID()
        generation = token
        isPolling = true
        let initialDelay = nextPollDelay
        nextPollDelay = .zero
        if initialDelay == .zero { connectionState = .connecting }
        failureCount = 0
        let api = api
        let engine = engine
        // The closure never retains the store across an await, allowing deinit to cancel this task.
        pollingTask = Task { [weak self] in
            // Cancellation is cooperative: drain the previous flight before starting the next one.
            await previousTask?.value
            if initialDelay > .zero {
                do { try await Task.sleep(for: initialDelay) }
                catch { self?.finished(token: token); return }
            }
            let clock = ContinuousClock()
            while !Task.isCancelled, let work = self?.work(for: token) {
                let started = clock.now
                let delay: Duration
                do {
                    let payload = try await api.mainData(rid: work.rid, source: work.context.source,
                                                         revision: work.context.revision)
                    let receivedAt = Date()
                    let snapshot = try await engine.merge(payload, previous: work.previous,
                        sourceID: work.context.source.id, revision: work.context.revision,
                        receivedAt: receivedAt, historyInterrupted: work.historyInterrupted)
                    try Task.checkCancellation()
                    guard self?.publish(snapshot, token: token) == true else { break }
                    let elapsed = started.duration(to: clock.now)
                    // 2s between normal starts, with no catch-up bursts after a slow request.
                    delay = elapsed < .seconds(2) ? .seconds(2) - elapsed : .seconds(2)
                } catch {
                    if Task.isCancelled { break }
                    guard let retryDelay = self?.recordFailure(error, token: token) else { break }
                    delay = .seconds(retryDelay)
                }
                do { try await Task.sleep(for: delay) } catch { break }
            }
            self?.finished(token: token)
        }
    }

    private func accepts(_ token: UUID) -> Bool {
        generation == token && eligible && context == currentContext
    }

    private func work(for token: UUID) -> Work? {
        guard accepts(token), let context else { return nil }
        let previous = snapshot
        return Work(context: context, previous: previous,
                    rid: forceFullUpdate ? 0 : (previous?.rid ?? 0), historyInterrupted: historyInterrupted)
    }

    private func publish(_ snapshot: QBittorrentMonitorSnapshot, token: UUID) -> Bool {
        guard accepts(token), snapshot.sourceID == context?.source.id,
              snapshot.configurationRevision == context?.revision else { return false }
        retainedSnapshot = snapshot
        forceFullUpdate = false
        historyInterrupted = false
        failureCount = 0
        connectionState = .live
        return true
    }

    private func recordFailure(_ error: any Error, token: UUID) -> Double? {
        guard accepts(token) else { return nil }
        historyInterrupted = true
        let message = QBittorrentError.message(for: error)
        if Self.requiresIntervention(error) {
            terminalMessage = message
            connectionState = .failed(message: message)
            return nil
        }
        if (error as? QBittorrentError) == .invalidResponse { forceFullUpdate = true }
        failureCount = min(failureCount + 1, 6)
        var delay = min(60, pow(2, Double(failureCount)))
        if let error = error as? QBittorrentError, case .rateLimited(let seconds) = error {
            delay = max(delay, Double(min(86_400, max(0, seconds ?? 60))))
        }
        if (error as? QBittorrentError) == .loginThrottled { delay = max(delay, 60) }
        connectionState = .retrying(message: message, retryAt: Date().addingTimeInterval(delay))
        return delay
    }

    private func finished(token: UUID) {
        guard generation == token else { return }
        isPolling = false
        pollingTask = nil
    }

    private static func requiresIntervention(_ error: any Error) -> Bool {
        if let error = error as? QBittorrentError {
            switch error {
            case .authenticationFailed, .accessDenied, .incompatibleServer, .redirectForbidden,
                 .sourceNotFound, .configurationUnavailable, .credentialsUnavailable, .responseTooLarge,
                 .invalidURL, .insecureRemoteHTTP, .incompleteCredentials, .obsoleteResponse:
                return true
            case .httpStatus(let code): return (400..<500).contains(code) && code != 408
            default: return false
            }
        }
        if let error = error as? URLError {
            switch error.code {
            case .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .secureConnectionFailed, .clientCertificateRejected,
                 .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
                return true
            default: break
            }
        }
        return false
    }

    private func observeEnvironment() {
        withObservationTracking {
            _ = sources.configurationRevision
            _ = sources.loadError
            _ = security.isLocked
            _ = security.isForegroundActive
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.reconcile()
                self.observeEnvironment()
            }
        }
    }
}
