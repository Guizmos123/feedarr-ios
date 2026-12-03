import SwiftUI

struct QBittorrentSourceDetailView: View {
    let manager: QBittorrentSourcesManager
    let sourceID: UUID
    @State private var model: QBittorrentServerEditorModel?
    @State private var showingEditor = false
    private var source: QBittorrentSource? { manager.sources.first { $0.id == sourceID } }

    var body: some View {
        Group {
            if let source {
                ServerSourceDetailForm(
                    name: source.name, serverURL: source.serverURL, icon: "arrow.down.to.line.compact",
                    authentication: "Identifiants WebUI",
                    isActive: manager.activeSourceID == sourceID,
                    isTesting: model?.isVerifying == true, canTest: model?.canVerify == true,
                    credentialError: model?.errorMessage,
                    test: { model?.startVerification() },
                    edit: { model?.cancelValidation(); showingEditor = true },
                    select: { model?.cancelValidation(); try manager.select(id: sourceID) },
                    remove: { model?.cancelValidation(); try manager.remove(id: sourceID) }
                ) {
                    if let model { QBittorrentServerConnectionStatus(model: model, readyMessage: "Connexion non testée dans cette fiche.") }
                }
            } else {
                ContentUnavailableView("Source indisponible", systemImage: "arrow.down.to.line.compact")
            }
        }
        .navigationTitle("Source qBittorrent")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: manager.configurationRevision) {
            model?.cancelValidation()
            guard let source else { model = nil; return }
            let refreshed = QBittorrentServerEditorModel(manager: manager, editingSource: source)
            refreshed.loadCredentials()
            model = refreshed
        }
        .onDisappear { model?.cancelValidation() }
        .sheet(isPresented: $showingEditor) {
            NavigationStack {
                if let source { QBittorrentServerEditor(manager: manager, source: source) }
            }
            .presentationCompactAdaptation(.sheet)
        }
    }
}
