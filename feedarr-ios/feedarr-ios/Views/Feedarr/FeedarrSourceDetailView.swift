import SwiftUI

/// Mirrors XTubee IPTVSourceDetailView: identity, connection state, actions, separate editor sheet.
struct FeedarrSourceDetailView: View {
    let manager: FeedarrSourcesManager
    let sourceID: UUID
    @State private var model: FeedarrServerEditorModel?
    @State private var showingEditor = false
    private var source: FeedarrSource? { manager.sources.first { $0.id == sourceID } }

    var body: some View {
        Group {
            if let source {
                ServerSourceDetailForm(
                    name: source.name, serverURL: source.serverURL, icon: "server.rack",
                    authentication: source.usesBasicAuth ? "Basic Auth" : "Sans authentification",
                    isActive: manager.activeSourceID == sourceID,
                    isTesting: model?.isVerifying == true, canTest: model?.canVerify == true,
                    credentialError: model?.errorMessage,
                    test: { model?.startVerification() },
                    edit: { model?.cancelValidation(); showingEditor = true },
                    select: { model?.cancelValidation(); try manager.select(id: sourceID) },
                    remove: { model?.cancelValidation(); try manager.remove(id: sourceID) }
                ) {
                    if let model { FeedarrServerConnectionStatus(model: model, readyMessage: "Connexion non testée dans cette fiche.") }
                }
            } else {
                ContentUnavailableView("Source indisponible", systemImage: "server.rack")
            }
        }
        .navigationTitle("Source Feedarr")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: manager.configurationRevision) {
            model?.cancelValidation()
            guard let source else { model = nil; return }
            let refreshed = FeedarrServerEditorModel(manager: manager, validator: FeedarrConnectionValidator(),
                                                     credentialsStore: FeedarrCredentialsStore(), editingSource: source)
            refreshed.loadCredentials()
            model = refreshed
        }
        .onDisappear { model?.cancelValidation() }
        .sheet(isPresented: $showingEditor) {
            NavigationStack {
                if let source { FeedarrServerEditor(manager: manager, source: source) }
            }
            .presentationCompactAdaptation(.sheet)
        }
    }
}

/// Shared native presentation only. Selection, validation and credential handling stay in existing managers/models.
struct ServerSourceDetailForm<Status: View>: View {
    let name: String
    let serverURL: URL
    let icon: String
    let authentication: String
    let isActive: Bool
    let isTesting: Bool
    let canTest: Bool
    let credentialError: String?
    let test: () -> Void
    let edit: () -> Void
    let select: () throws -> Void
    let remove: () throws -> Void
    @ViewBuilder let status: () -> Status
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDeletion = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                detailRow("Nom", icon: "textformat", value: name)
                detailRow("Hôte", icon: "network", value: serverURL.host ?? "Indisponible")
                detailRow("Protocole", icon: "network.badge.shield.half.filled", value: serverURL.scheme?.uppercased() ?? "Indisponible")
                if let port = serverURL.port { detailRow("Port", icon: "number", value: String(port)) }
                detailRow("Authentification", icon: "lock.shield", value: authentication)
            } header: {
                Label("Source", systemImage: icon)
            }
            Section {
                HStack(spacing: 12) {
                    Label("État", systemImage: "checkmark.circle")
                    Spacer(minLength: 12)
                    Text(isActive ? "Active" : "Inactive")
                        .foregroundStyle(isActive ? Color.blue : Color.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background((isActive ? Color.blue : Color.secondary).opacity(0.12))
                        .clipShape(Capsule())
                }
                status()
                if let credentialError {
                    Label(credentialError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            } header: {
                Label("Connexion", systemImage: "person.badge.key")
            }
            Section {
                Button("Tester / Rafraîchir", systemImage: "arrow.clockwise", action: test).disabled(!canTest)
                Button("Modifier", systemImage: "pencil", action: edit).disabled(isTesting)
                Button("Définir comme source active", systemImage: "checkmark.circle") {
                    perform(select)
                }
                .disabled(isActive || isTesting)
                Button("Supprimer", systemImage: "trash", role: .destructive) { confirmingDeletion = true }
                    .disabled(isTesting)
            }
        }
        .tint(.blue)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .cancel) { dismiss() } label: {
                    Label("Fermer", systemImage: "xmark").labelStyle(.iconOnly)
                }
            }
        }
        .confirmationDialog("Supprimer le serveur « \(name) » ?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) {
                do { try remove(); dismiss() } catch { errorMessage = error.localizedDescription }
            }
            Button("Annuler", role: .cancel) {}
        }
    }

    private func detailRow(_ title: String, icon: String, value: String) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: icon)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(2)
        }
    }

    private func perform(_ action: () throws -> Void) {
        errorMessage = nil
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}
