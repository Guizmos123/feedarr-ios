import SwiftUI
import UIKit

struct FeedarrMissingPostersView: View {
    let manager: FeedarrSourcesManager
    let stats: FeedarrStatsModel
    let days: Int
    @State private var model: FeedarrReleasesModel
    @State private var search = ""
    @State private var selection: FeedarrPosterSelection?

    init(manager: FeedarrSourcesManager, stats: FeedarrStatsModel, days: Int) {
        self.manager = manager; self.stats = stats; self.days = days
        let api = FeedarrAPIClient(sources: manager)
        _model = State(initialValue: FeedarrReleasesModel(sources: manager) { query, cursor, sort, category in
            try await api.releases(sort: sort, q: query, unifiedCategory: category?.rawValue,
                                   cursor: cursor, missingPoster: true)
        })
    }

    var body: some View {
        List {
            if let error = manager.loadError {
                Text(error.localizedDescription).foregroundStyle(.secondary)
            } else if manager.source == nil {
                Text("Sélectionnez un serveur Feedarr dans Réglages.")
            } else {
                Section {
                    Picker("Catégorie", selection: Binding(
                        get: { model.selectedCategory }, set: { model.selectCategory($0) }
                    )) {
                        Text("Toutes").tag(FeedarrTopCategory?.none)
                        ForEach(FeedarrTopCategory.allCases) { category in
                            Text(category.localizedTitle).tag(Optional(category))
                        }
                    }
                } footer: {
                    Text("Recherche sur le serveur parmi les releases sans poster. Les actions en file ne retirent pas les releases avant confirmation du serveur. Les compteurs peuvent refléter le cache du serveur ; tirez pour actualiser.")
                }
                if model.isCurrentConfiguration {
                    ForEach(model.items) { release in
                        Button {
                            guard model.isCurrentConfiguration, manager.loadError == nil,
                                  let source = manager.source else { return }
                            selection = FeedarrPosterSelection(release: release, source: source,
                                                               configurationRevision: manager.configurationRevision)
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(.quaternary)
                                    .frame(width: 40, height: 60)
                                    .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(release.titleClean ?? release.title ?? "Sans titre")
                                        .font(.subheadline.weight(.semibold)).lineLimit(2)
                                    Text(release.unifiedCategoryLabel ?? release.categoryName ?? "Sans catégorie")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if let date = release.publishedAt, date > 0 {
                                        Text(Date(timeIntervalSince1970: Double(date)), format: .dateTime.day().month().year())
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                if model.isLoading || model.isDebouncing { ProgressView("Chargement…") }
                if let failure = model.failure {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Impossible de charger les releases sans poster").font(.headline)
                        Text(model.failureDetail ?? failure.message).foregroundStyle(.secondary)
                    }
                    Button("Réessayer") { model.retry() }.disabled(model.isLoading)
                } else if model.isEmpty {
                    ContentUnavailableView("Aucune release", systemImage: "photo",
                                           description: Text("Aucune release sans poster ne correspond à ces critères."))
                } else if model.hasMore {
                    Button("Charger la suite") { model.loadNextPage() }.disabled(model.isLoading)
                }
            }
        }
        .navigationTitle("Releases sans poster")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Rechercher une release")
        .onChange(of: search) { model.updateSearchText(search) }
        .onAppear { model.setVisible(true) }
        .onDisappear { model.setVisible(false) }
        .refreshable {
            await model.refresh()
            await stats.load(days: days, force: true, includePosters: true)
        }
        .sheet(item: $selection) { selection in
            NavigationStack {
                if selection.matches(source: manager.source, revision: manager.configurationRevision) {
                    FeedarrManualPosterView(selection: selection, manager: manager) {
                        stats.invalidatePosterMetrics()
                        await model.refresh()
                        await stats.load(days: days, force: true, includePosters: true)
                    }
                } else {
                    ContentUnavailableView("Serveur modifié", systemImage: "server.rack",
                                           description: Text("Fermez cette fiche et sélectionnez une release du serveur actif."))
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { self.selection = nil } } }
                }
            }
        }
    }
}

struct FeedarrManualPosterView: View {
    enum EntryPoint { case rename, search }

    private let entryPoint: EntryPoint?
    let manager: FeedarrSourcesManager
    @Environment(\.dismiss) private var dismiss
    @State private var model: FeedarrManualPosterModel
    @State private var posters: FeedarrPosterService
    @State private var candidate: FeedarrPosterCandidate?
    @State private var confirmingRename = false
    @State private var confirmingRetry = false

    init(selection: FeedarrPosterSelection, manager: FeedarrSourcesManager, entryPoint: EntryPoint? = nil, changed: @escaping @MainActor () async -> Void) {
        self.manager = manager
        self.entryPoint = entryPoint
        _model = State(initialValue: FeedarrManualPosterModel(release: selection.release, manager: manager,
                                                            selection: selection, changed: changed))
        _posters = State(initialValue: FeedarrPosterService(sources: manager))
    }

    var body: some View {
        Form {
            if entryPoint != .search {
                Section {
                    Text(model.release.title ?? "Sans titre").font(.subheadline).foregroundStyle(.secondary)
                    TextField("Titre", text: $model.title, axis: .vertical)
                    Button("Corriger le titre uniquement") { model.saveTitle(rebind: false) }
                        .disabled(!model.canSaveTitle)
                    Button("Renommer et réassocier l’entité…") { confirmingRename = true }
                        .disabled(!model.canSaveTitle)
                } header: {
                    Text("Titre de la release")
                } footer: {
                    Text("Corriger met à jour le titre et ses métadonnées parsées. Renommer réassocie aussi la release à l’entité correspondant au nouveau titre, comme sur desktop.")
                }
            }
            if entryPoint != .rename {
                Section("Recherche manuelle") {
                    TextField("Titre à rechercher", text: $model.query)
                    Picker("Type", selection: $model.mediaType) {
                        Text("Film").tag("movie")
                        Text("Série").tag("series")
                        Text("Anime").tag("anime")
                        Text("Jeu").tag("game")
                        Text("Audio").tag("audio")
                        Text("Livre").tag("book")
                        Text("Bande dessinée").tag("comic")
                        if !["movie", "series", "anime", "game", "audio", "book", "comic"].contains(model.mediaType) {
                            Text(model.mediaType).tag(model.mediaType)
                        }
                    }
                    Button("Rechercher une affiche") { model.search() }.disabled(!model.canSearch)
                    if model.providersErrored {
                        Text("Certains fournisseurs sont indisponibles ; les résultats peuvent être incomplets.")
                            .foregroundStyle(.orange)
                    }
                    if model.hasSearched && model.results.isEmpty {
                        Text("Aucun résultat.").foregroundStyle(.secondary)
                    }
                    if !model.results.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 115), spacing: 12)], spacing: 16) {
                            ForEach(Array(model.results.enumerated()), id: \.offset) { _, result in
                                Button { candidate = result } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        FeedarrCandidatePoster(result: result, manager: manager, service: posters)
                                        Text(result.title ?? "Sans titre").font(.subheadline.weight(.semibold)).lineLimit(2)
                                        Text(result.year.map(String.init) ?? "Année inconnue").font(.caption)
                                        Text(result.providerKey.uppercased()).font(.caption2).foregroundStyle(.secondary)
                                        if !result.canApply { Text("Affiche indisponible").font(.caption2) }
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(!result.canApply || model.busy)
                                .accessibilityLabel("\(result.title ?? "Sans titre"), \(result.year.map(String.init) ?? "année inconnue"), \(result.providerKey)")
                            }
                        }
                    }
                }
                Section {
                    Button("Relancer la recherche automatique…") { confirmingRetry = true }
                } footer: {
                    Text("Le serveur effectue la recherche en arrière-plan. Une mise en file ne confirme pas la disponibilité d’un poster.")
                }
            }
            if model.busy { Section { ProgressView("Opération en cours…") } }
            if let message = model.message { Section { Text(message).foregroundStyle(.secondary) } }
            if let error = model.error { Section { Text(error).foregroundStyle(.red) } }
        }
        .disabled(model.busy || !model.isCurrent)
        .navigationTitle(entryPoint == .rename ? "Renommer" : "Poster manuel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Fermer") { model.cancel(); dismiss() }.disabled(model.isMutating)
            }
        }
        .interactiveDismissDisabled(model.busy)
        .confirmationDialog("Appliquer cette affiche ?", isPresented: Binding(
            get: { candidate != nil }, set: { if !$0 { candidate = nil } }
        ), titleVisibility: .visible) {
            if let candidate {
                Button("Appliquer « \(candidate.title ?? "Sans titre") »") { model.apply(candidate); self.candidate = nil }
            }
            Button("Annuler", role: .cancel) { candidate = nil }
        } message: {
            Text("Le choix remplace l’association du poster pour cette release et peut concerner les releases partageant son entité.")
        }
        .confirmationDialog("Renommer et réassocier l’entité ?", isPresented: $confirmingRename, titleVisibility: .visible) {
            Button("Renommer et réassocier") { model.saveTitle(rebind: true) }
            Button("Annuler", role: .cancel) {}
        }
        .confirmationDialog("Relancer la recherche automatique ?", isPresented: $confirmingRetry, titleVisibility: .visible) {
            Button("Relancer") { model.retryAutomatic() }
            Button("Annuler", role: .cancel) {}
        }
        .onChange(of: manager.configurationRevision) { model.cancel(); candidate = nil }
        .onDisappear { model.cancel() }
    }
}

private struct FeedarrCandidatePoster: View {
    let result: FeedarrPosterCandidate
    let manager: FeedarrSourcesManager
    let service: FeedarrPosterService
    @State private var image: UIImage?

    private var raw: String? { result.posterUrl }
    private var localURL: URL? {
        guard let source = manager.source else { return nil }
        return try? FeedarrPosterService.resolvePosterURL(raw, source: source)
    }
    private var remoteURL: URL? {
        guard localURL == nil, let raw, let url = URL(string: raw), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.host != nil,
              url.host?.lowercased() != manager.source?.serverURL.host?.lowercased() else { return nil }
        return url
    }
    var body: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
                else if let remoteURL {
                    // Provider previews never receive Feedarr credentials.
                    AsyncImage(url: remoteURL) { image in image.resizable().scaledToFit() } placeholder: { Image(systemName: "photo") }
                } else { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: (raw ?? "") + service.generation.uuidString) {
                image = nil
                guard localURL != nil else { return }
                if let value = try? await service.image(posterURL: raw, maximumPixelSize: 500), !Task.isCancelled {
                    image = value
                }
            }
    }
}
