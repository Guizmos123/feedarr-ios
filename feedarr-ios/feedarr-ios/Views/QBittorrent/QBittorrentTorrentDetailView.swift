import SwiftUI

struct QBittorrentTorrentDetailView: View {
    let target: QBittorrentTorrentTarget
    let store: QBittorrentMonitorStore
    @Environment(\.dismiss) private var dismiss
    @State private var currentAction: QBittorrentTorrentAction?
    @State private var actionTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var confirmingDeletion = false
    @State private var showingPath = false

    private var torrent: QBittorrentTorrent? {
        guard store.isCurrent(target) else { return nil }
        return store.snapshot?.torrents[target.hash]
    }
    private var busy: Bool { currentAction != nil || store.operationTarget != nil }
    private var canAct: Bool { !busy && store.canAct(on: target) }

    var body: some View {
        NavigationStack {
            Group {
                if let torrent {
                    ViewThatFits(in: .vertical) {
                        detail(torrent).fixedSize(horizontal: false, vertical: true)
                        ScrollView { detail(torrent) }
                            .scrollBounceBehavior(.basedOnSize)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 620, maxHeight: .infinity, alignment: .top)
                    .frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView("Torrent indisponible", systemImage: "arrow.down.circle",
                        description: Text("Ce torrent n’est plus disponible sur le serveur d’origine."))
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let torrent { bottomButtons(torrent) }
            }
            .navigationTitle("Torrent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .disabled(busy)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Réannoncer", systemImage: "antenna.radiowaves.left.and.right") { run(.reannounce) }
                        Button("Revérifier", systemImage: "arrow.triangle.2.circlepath") { run(.recheck) }
                    } label: {
                        Label("Autres actions", systemImage: "ellipsis").labelStyle(.iconOnly)
                    }
                    .disabled(!canAct)
                }
            }
            .confirmationDialog("Supprimer ce torrent ?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
                Button("Retirer le torrent", role: .destructive) { run(.delete(deleteFiles: false)) }
                    .disabled(!canAct)
                Button("Retirer le torrent et ses fichiers", role: .destructive) { run(.delete(deleteFiles: true)) }
                    .disabled(!canAct)
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("« \(torrent?.displayName ?? "Torrent") » sur « \(target.source.name) ». La suppression des fichiers est définitive.")
            }
        }
        .interactiveDismissDisabled(busy)
        .onDisappear { actionTask?.cancel() }
        .transaction { $0.animation = nil }
    }

    private func detail(_ torrent: QBittorrentTorrent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                Text(torrent.displayName)
                    .font(.title3.weight(.semibold)).lineLimit(3)
                    .accessibilityLabel(torrent.displayName)
                    .textSelection(.enabled)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { headerMetadata(torrent) }
                    VStack(alignment: .leading, spacing: 10) { headerMetadata(torrent) }
                }
                Label(target.source.name, systemImage: "server.rack")
                    .font(.caption).foregroundStyle(.secondary)
            }

            progress(torrent)
            statistics(torrent)
            information(torrent)

            if let currentAction {
                HStack(spacing: 8) { ProgressView(); Text("\(currentAction.title)…") }
                    .font(.subheadline)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if let notice {
                Text(notice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if store.isStale {
                Label("Données obsolètes · commandes indisponibles", systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func headerMetadata(_ torrent: QBittorrentTorrent) -> some View {
        Text(torrent.state.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(statusColor(torrent.state))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(statusColor(torrent.state).opacity(0.12), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("État : \(torrent.state.title)")
        Text(torrent.category.map { $0.isEmpty ? "Sans catégorie" : $0 } ?? "Catégorie inconnue")
            .font(.subheadline).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func statusColor(_ state: QBittorrentTorrentState) -> Color {
        switch state {
        case .downloading, .forcedDL, .metaDL, .forcedMetaDL, .uploading, .forcedUP: .green
        case .pausedDL, .pausedUP, .stoppedDL, .stoppedUP, .queuedDL, .queuedUP, .stalledDL, .stalledUP: .orange
        case .checkingDL, .checkingUP, .checkingResumeData: .blue
        case .error, .missingFiles: .red
        case .moving, .allocating, .unknown: .secondary
        }
    }

    private func progress(_ torrent: QBittorrentTorrent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(torrent.progress.map { $0.formatted(.percent.precision(.fractionLength(1))) } ?? "—")
                    .font(.title2.weight(.semibold)).monospacedDigit()
                Spacer()
                Text("Progression").font(.caption).foregroundStyle(.secondary)
            }
            if let progress = torrent.progress {
                ProgressView(value: progress).tint(torrent.progressColor).accessibilityLabel("Progression")
            } else {
                Capsule().fill(.quaternary).frame(height: 4).accessibilityLabel("Progression inconnue")
            }
            Text("\(QBittorrentFormatting.bytes(torrent.completedBytes)) / \(QBittorrentFormatting.bytes(torrent.sizeBytes ?? torrent.totalSizeBytes))")
                .font(.subheadline).monospacedDigit()
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Restant : \(QBittorrentFormatting.bytes(torrent.remainingBytes))")
                    Spacer(minLength: 8)
                    if let eta = torrent.etaSeconds { Text(QBittorrentFormatting.eta(eta)) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Restant : \(QBittorrentFormatting.bytes(torrent.remainingBytes))")
                    if let eta = torrent.etaSeconds { Text(QBittorrentFormatting.eta(eta)) }
                }
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private func statistics(_ torrent: QBittorrentTorrent) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            GridRow {
                statistic("Réception", value: QBittorrentFormatting.rate(torrent.downloadBytesPerSecond), color: .green)
                statistic("Envoi", value: QBittorrentFormatting.rate(torrent.uploadBytesPerSecond), color: .blue)
            }
            GridRow {
                statistic("Ratio", value: torrent.ratio.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "—")
                statistic("Seeders / peers", value: "\(torrent.connectedSeeders.map { $0.formatted() } ?? "—") / \(torrent.connectedPeerCount.map { $0.formatted() } ?? "—")")
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private func statistic(_ title: String, value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.medium)).foregroundStyle(color).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func information(_ torrent: QBittorrentTorrent) -> some View {
        VStack(spacing: 8) {
            LabeledContent("Ajout", value: QBittorrentFormatting.timestamp(torrent.addedOn))
            LabeledContent("Dernière activité", value: QBittorrentFormatting.timestamp(torrent.lastActivity))
            LabeledContent("Tracker", value: torrent.trackerHost ?? "Indisponible")
            if let path = torrent.savePath, !path.isEmpty {
                DisclosureGroup("Emplacement", isExpanded: $showingPath) {
                    Text(path).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.caption)
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private func bottomButtons(_ torrent: QBittorrentTorrent) -> some View {
        HStack(spacing: 12) {
            Button(role: .destructive) { confirmingDeletion = true } label: {
                Text("Supprimer")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(!canAct)
            Button {
                if let action = torrent.pauseResumeAction { run(action) }
            } label: {
                Text(torrent.pauseResumeAction == .resume ? "Reprendre" : "Pause")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canAct || torrent.pauseResumeAction == nil)
        }
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func run(_ action: QBittorrentTorrentAction) {
        guard canAct else { return }
        currentAction = action
        errorMessage = nil
        notice = nil
        actionTask = Task {
            defer { currentAction = nil; actionTask = nil }
            do {
                let warning = try await store.perform(action, target: target)
                if action.isDeletion { dismiss() }
                else { notice = warning ?? "Commande envoyée." }
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = QBittorrentError.message(for: error)
                if let network = error as? URLError, [.timedOut, .networkConnectionLost].contains(network.code) {
                    errorMessage = "Résultat de la commande inconnu. Elle n’a pas été renvoyée automatiquement. Vérifiez l’état après synchronisation."
                }
            }
        }
    }
}
