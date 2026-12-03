import SwiftUI

/// XTubee's inset SourcesListView: one scroll surface, grouped source cards.
struct FeedarrSourcesView: View {
    let manager: FeedarrSourcesManager?
    let qbittorrentSources: QBittorrentSourcesManager
    var title = "Sources"
    @State private var showingAddChoice = false
    @State private var sheet: SourceSheet?
    @State private var errorMessage: String?

    private enum SourceSheet: Identifiable {
        case addFeedarr, addQBittorrent, feedarr(UUID), qbittorrent(UUID)
        var id: String {
            switch self {
            case .addFeedarr: "add-feedarr"
            case .addQBittorrent: "add-qbittorrent"
            case .feedarr(let id): "feedarr-\(id)"
            case .qbittorrent(let id): "qbittorrent-\(id)"
            }
        }
    }

    var body: some View {
        Color(uiColor: .systemGroupedBackground)
            .ignoresSafeArea()
            .overlay {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if let manager {
                            sectionHeader("Serveurs Feedarr")
                            sectionCard {
                                if manager.sources.isEmpty {
                                    emptyRow("Aucun serveur Feedarr configuré.")
                                }
                                ForEach(Array(manager.sources.enumerated()), id: \.element.id) { index, source in
                                    SourceListRow(isLast: index == manager.sources.count - 1) {
                                        Button { sheet = .feedarr(source.id) } label: {
                                            SourceRow(name: source.name, host: source.serverURL.host ?? "Feedarr",
                                                      icon: "server.rack", isActive: manager.activeSourceID == source.id,
                                                      needsAuthentication: manager.activeSourceID == source.id && source.usesBasicAuth && manager.loadError != nil)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("sources.row.feedarr.\(source.id.uuidString)")
                                    }
                                }
                            }
                            if let error = manager.loadError {
                                configurationError(error.localizedDescription) { try manager.reload() }
                            }
                        }
                        sectionHeader("Serveurs qBittorrent")
                        sectionCard {
                            if qbittorrentSources.sources.isEmpty {
                                emptyRow("Aucun serveur qBittorrent configuré.")
                            }
                            ForEach(Array(qbittorrentSources.sources.enumerated()), id: \.element.id) { index, source in
                                SourceListRow(isLast: index == qbittorrentSources.sources.count - 1) {
                                    Button { sheet = .qbittorrent(source.id) } label: {
                                        SourceRow(name: source.name, host: source.serverURL.host ?? "qBittorrent",
                                                  icon: "arrow.down.to.line.compact", isActive: qbittorrentSources.activeSourceID == source.id,
                                                  needsAuthentication: qbittorrentSources.activeSourceID == source.id && qbittorrentSources.loadError != nil)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("sources.row.qbittorrent.\(source.id.uuidString)")
                                }
                            }
                        }
                        if let error = qbittorrentSources.loadError {
                            configurationError(error.localizedDescription) { try qbittorrentSources.reload() }
                        }
                    }
                }
            }
            .tint(.blue)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Ajouter", systemImage: "plus") { showingAddChoice = true }
                }
            }
            .confirmationDialog("Ajouter une source", isPresented: $showingAddChoice, titleVisibility: .visible) {
                if manager != nil { Button("Ajouter Feedarr") { sheet = .addFeedarr } }
                Button("Ajouter qBittorrent") { sheet = .addQBittorrent }
                Button("Annuler", role: .cancel) {}
            }
            .sheet(item: $sheet) { selection in
                NavigationStack {
                    switch selection {
                    case .addFeedarr:
                        if let manager { FeedarrServerEditor(manager: manager, source: nil) }
                    case .addQBittorrent:
                        QBittorrentServerEditor(manager: qbittorrentSources, source: nil)
                    case .feedarr(let id):
                        if let manager { FeedarrSourceDetailView(manager: manager, sourceID: id) }
                    case .qbittorrent(let id):
                        QBittorrentSourceDetailView(manager: qbittorrentSources, sourceID: id)
                    }
                }
                .presentationCompactAdaptation(.sheet)
            }
            .alert("Erreur", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(errorMessage ?? "") }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .fontWeight(.semibold)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 16)
            .padding(.bottom, 8)
    }

    private func sectionCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVStack(spacing: 0) { content() }
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
    }

    private func emptyRow(_ message: String) -> some View {
        SourceListRow(isLast: true) {
            Text(message).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func configurationError(_ message: String, retry: @escaping () throws -> Void) -> some View {
        sectionCard {
            SourceListRow(isLast: true) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message).foregroundStyle(.red)
                    Button("Réessayer") {
                        do { try retry() } catch { errorMessage = error.localizedDescription }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct SourceListRow<Content: View>: View {
    let isLast: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        VStack(spacing: 0) {
            content().padding(.horizontal, 16).padding(.vertical, 12)
            if !isLast {
                Rectangle().fill(Color(uiColor: .separator))
                    .frame(height: 1 / displayScale).padding(.leading, 16 + 32 + 12)
            }
        }
    }
}

private struct SourceRow: View {
    let name: String
    let host: String
    let icon: String
    let isActive: Bool
    let needsAuthentication: Bool
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).frame(width: 32).foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(name).font(.headline).foregroundStyle(.primary)
                    if isActive {
                        Text("Active").font(.caption).foregroundStyle(.tint)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.tint.opacity(0.12)).clipShape(Capsule())
                    }
                }
                Text(host).font(.caption).foregroundStyle(.secondary)
                if needsAuthentication {
                    Label("Vérifier l’authentification", systemImage: "key.fill")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer()
            if isActive {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityLabel("Source active")
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}
