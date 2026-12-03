import SwiftUI

// Retained for the existing qBittorrent entry point outside Settings.
struct QBittorrentServersView: View {
    let manager: QBittorrentSourcesManager
    var title = "Serveurs qBittorrent"

    var body: some View {
        FeedarrSourcesView(manager: nil, qbittorrentSources: manager, title: title)
    }
}

struct QBittorrentServerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: QBittorrentServerEditorModel
    @State private var saveTask: Task<Void, Never>?

    init(manager: QBittorrentSourcesManager, source: QBittorrentSource?) {
        _model = State(initialValue: QBittorrentServerEditorModel(
            manager: manager, editingSource: source
        ))
    }

    var body: some View {
        Form {
            Section("Serveur") {
                TextField("Nom", text: $model.name)
                TextField("https://qbittorrent.example.com", text: $model.serverURL)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                TextField("Nom d’utilisateur", text: $model.username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Mot de passe", text: $model.password)
                    .textContentType(.password)
            } header: {
                Text("Authentification")
            } footer: {
                Text("Identifiants de la WebUI qBittorrent. HTTPS recommandé ; HTTP est réservé au réseau local. La connexion doit être testée avant chaque enregistrement.")
            }
            Section("Connexion") {
                status
                Button("Tester la connexion") { model.startVerification() }
                    .disabled(!model.canVerify)
            }
            Section {
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                Button {
                    saveTask = Task {
                        if await model.save() { dismiss() }
                    }
                } label: {
                    HStack {
                        if model.isSaving { ProgressView() }
                        Text("Enregistrer")
                    }
                }
                .disabled(!model.canSave)
            }
        }
        .disabled(model.isSaving || model.isLoadingCredentials)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(model.editingSource == nil ? "Ajouter un serveur" : "Modifier le serveur")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .cancel) {
                    model.cancelValidation()
                    saveTask?.cancel()
                    dismiss()
                } label: {
                    Label("Fermer", systemImage: "xmark").labelStyle(.iconOnly)
                }
            }
        }
        .task { model.loadCredentials() }
        .onDisappear {
            model.cancelValidation()
            saveTask?.cancel()
        }
    }

    private var status: some View { QBittorrentServerConnectionStatus(model: model) }
}

struct QBittorrentServerConnectionStatus: View {
    let model: QBittorrentServerEditorModel
    var readyMessage = "Testez la connexion avant d’enregistrer."
    @ViewBuilder var body: some View {
        switch model.state {
        case .ready:
            Text(model.fieldValidationMessage ?? readyMessage)
                .foregroundStyle(.secondary)
        case .verifying:
            HStack { ProgressView(); Text("Vérification…") }
        case .success:
            Label("Connexion réussie : qBittorrent \(model.versions?.application ?? "—") · API \(model.versions?.api ?? "—").", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failure(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}
