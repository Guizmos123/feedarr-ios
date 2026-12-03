import SwiftUI

struct FeedarrTorrentsView: View {
    let manager: QBittorrentSourcesManager
    let isVisible: Bool
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("feedarr.qbittorrent.showsSpeedChart.v1") private var showsChart = true
    @State private var store: QBittorrentMonitorStore?
    @State private var options = QBittorrentListOptions()
    @State private var selectedSection: PageSection = .summary

    private enum PageSection: String, CaseIterable, Identifiable {
        case summary, torrents
        var id: String { rawValue }
        var title: String { self == .summary ? "Résumé" : "Torrents" }
    }
    @State private var projection: QBittorrentListProjection?
    @State private var scrollID: QBittorrentTorrent.ID?
    @State private var hasAppeared = false
    @State private var showingSources = false
    @State private var showingOptions = false
    @State private var openSourcesAfterOptions = false
    @State private var optionsDetent: PresentationDetent = .medium
    @State private var selectionError: String?
    @State private var detailTarget: QBittorrentTorrentTarget?

    private var snapshot: QBittorrentMonitorSnapshot? { store?.snapshot }
    private var torrents: [QBittorrentTorrent] {
        guard let projection, projection.sourceID == manager.activeSourceID,
              projection.revision == manager.configurationRevision else { return [] }
        return projection.torrents
    }
    private var projectionID: ProjectionID {
        ProjectionID(sourceID: manager.activeSourceID, revision: manager.configurationRevision,
                     receivedAt: snapshot?.receivedAt, options: options)
    }
    private var categories: [String] {
        var names = snapshot?.categoryNames ?? []
        if let snapshot {
            for torrent in snapshot.torrents.values {
                if let category = torrent.category { names.insert(category) }
            }
        }
        if let category = options.category { names.insert(category) }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        Group {
            if manager.sources.isEmpty {
                ContentUnavailableView {
                    Label(manager.loadError == nil ? "Aucun serveur qBittorrent" : "Configuration indisponible",
                          systemImage: manager.loadError == nil ? "server.rack" : "exclamationmark.triangle")
                } description: {
                    Text(manager.loadError.map { QBittorrentError.message(for: $0) }
                         ?? "Ajoutez un serveur dans Sources pour suivre vos torrents.")
                } actions: {
                    Button("Configurer les sources") { showingSources = true }
                        .buttonStyle(.borderedProminent)
                }
            } else if let store {
                content(store)
            } else {
                ProgressView("Connexion à qBittorrent…")
            }
        }
        .navigationTitle("Torrents")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(selectedSection == .summary ? "Affichage" : "Filtres et affichage", systemImage: selectedSection == .torrents && options.hasAdditionalFilters ? "slider.horizontal.3.circle.fill" : "slider.horizontal.3") {
                    optionsDetent = .medium
                    showingOptions = true
                }
            }
        }
        .onAppear {
            hasAppeared = true
            if store == nil { store = QBittorrentMonitorStore(sources: manager) }
            updateLifecycle()
        }
        .onDisappear {
            hasAppeared = false
            updateLifecycle()
        }
        .onChange(of: isVisible) { updateLifecycle() }
        .onChange(of: scenePhase) { updateLifecycle() }
        .onChange(of: showingSources) { updateLifecycle() }
        .onChange(of: showingOptions) { updateLifecycle() }
        .onChange(of: detailTarget?.id) { updateLifecycle() }
        .onChange(of: manager.configurationRevision) { detailTarget = nil }
        .onChange(of: manager.activeSourceID) {
            options.category = nil
            options.state = nil
            options.query = ""
            projection = nil
            scrollID = nil
        }
        .task(id: projectionID) {
            guard let snapshot else { projection = nil; return }
            do {
                let result = try await options.project(snapshot)
                try Task.checkCancellation()
                guard result.sourceID == manager.activeSourceID,
                      result.revision == manager.configurationRevision else { return }
                projection = result
            } catch { /* A newer snapshot or filter superseded this local projection. */ }
        }
        .sheet(item: $detailTarget, onDismiss: { updateLifecycle() }) { target in
            if let store {
                QBittorrentTorrentDetailView(target: target, store: store)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showingSources) {
            NavigationStack {
                QBittorrentServersView(manager: manager)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(role: .cancel) { showingSources = false } label: {
                                Label("Fermer", systemImage: "xmark").labelStyle(.iconOnly)
                            }
                        }
                    }
            }
        }
        .sheet(isPresented: $showingOptions, onDismiss: {
            if openSourcesAfterOptions {
                openSourcesAfterOptions = false
                showingSources = true
            }
        }) {
            NavigationStack { optionsForm }
                .presentationDetents([.medium, .large], selection: $optionsDetent)
                .presentationDragIndicator(.visible)
        }
        .alert("Serveur indisponible", isPresented: Binding(
            get: { selectionError != nil }, set: { if !$0 { selectionError = nil } }
        )) {
            Button("OK", role: .cancel) { selectionError = nil }
        } message: { Text(selectionError ?? "") }
    }

    private func content(_ store: QBittorrentMonitorStore) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                serverSelector(store)
                Picker("Page qBittorrent", selection: $selectedSection) {
                    ForEach(PageSection.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            switch selectedSection {
            case .summary:
                ViewThatFits(in: .vertical) {
                    summary(store)
                    ScrollView { summary(store) }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            case .torrents:
                ScrollView {
                    VStack(spacing: 12) {
                        connectionNotice(store)
                        torrentList(store)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .scrollPosition(id: $scrollID)
                .scrollBounceBehavior(.always, axes: .vertical)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .transaction { $0.animation = nil }
    }

    private func summary(_ store: QBittorrentMonitorStore) -> some View {
        QBittorrentSummaryLayout {
            VStack(spacing: 8) {
                connectionNotice(store)
                if snapshot == nil, store.connectionState == .connecting {
                    ProgressView("Chargement des statistiques…")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            QBittorrentDashboardView(snapshot: snapshot)
            if showsChart {
                QBittorrentSpeedChart(samples: store.speedHistory, referenceDate: Date())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private func torrentList(_ store: QBittorrentMonitorStore) -> some View {
        VStack(spacing: 12) {
            Picker("Afficher les torrents", selection: $options.quickFilter) {
                ForEach(QBittorrentListOptions.QuickFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            searchField
            HStack {
                Text("Torrents").font(.headline)
                Spacer()
                Text(snapshot.map { "\(projection == nil ? "—" : torrents.count.formatted()) / \($0.totalTorrentCount.formatted())" } ?? "—")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if snapshot == nil {
                if store.connectionState == .connecting {
                    ProgressView("Chargement des torrents…").padding(.vertical, 24)
                }
            } else if projection == nil {
                ProgressView("Préparation de la liste…").padding(.vertical, 24)
            } else if torrents.isEmpty {
                ContentUnavailableView {
                    Label("Aucun torrent", systemImage: "arrow.down.circle")
                } description: {
                    Text(snapshot?.totalTorrentCount == 0 ? "Ce serveur ne contient aucun torrent."
                         : "Aucun torrent ne correspond à la recherche et aux filtres.")
                }
            }
            LazyVStack(spacing: 0) {
                ForEach(torrents) { torrent in
                    VStack(spacing: 0) {
                        Button {
                            do { detailTarget = try store.target(for: torrent) }
                            catch { selectionError = QBittorrentError.message(for: error) }
                        } label: {
                            QBittorrentTorrentRow(torrent: torrent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Afficher la fiche et les commandes du torrent")
                        if torrent.id != torrents.last?.id { Divider().padding(.horizontal, 16) }
                    }
                }
            }
            .scrollTargetLayout()
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func serverSelector(_ store: QBittorrentMonitorStore) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Menu {
                Picker("Serveur qBittorrent", selection: Binding(
                    get: { manager.activeSourceID },
                    set: { id in
                        guard let id, id != manager.activeSourceID else { return }
                        do { try manager.select(id: id) }
                        catch { selectionError = QBittorrentError.message(for: error) }
                    }
                )) {
                    ForEach(manager.sources) { source in Text(source.name).tag(Optional(source.id)) }
                }
                Divider()
                Button("Gérer les sources", systemImage: "server.rack") { showingSources = true }
            } label: {
                HStack(spacing: 6) {
                    Label(manager.source?.name ?? "Serveur", systemImage: "server.rack").lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.tint)
            }
            Spacer(minLength: 0)
            Label(connectionTitle(store), systemImage: "circle.fill")
                .font(.caption)
                .foregroundStyle(connectionColor(store))
                .lineLimit(2)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Rechercher un torrent", text: $options.query)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityLabel("Rechercher un torrent par nom ou hash")
            if !options.query.isEmpty {
                Button { options.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(10)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func connectionNotice(_ store: QBittorrentMonitorStore) -> some View {
        switch store.connectionState {
        case .failed(let message):
            notice(message, store: store, retry: true)
        case .retrying(let message, let retryAt):
            VStack(alignment: .leading, spacing: 4) {
                notice(message, store: store, retry: false)
                Text("Nouvelle tentative à \(retryAt, format: .dateTime.hour().minute().second())")
                    .font(.caption).foregroundStyle(.secondary)
            }
        default:
            if store.isStale, let snapshot {
                Label {
                    Text("Données obsolètes · \(snapshot.receivedAt, format: .dateTime.hour().minute().second())")
                } icon: { Image(systemName: "clock") }
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func notice(_ message: String, store: QBittorrentMonitorStore, retry: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.secondary)
            if snapshot != nil { Text("Les dernières données reçues sont obsolètes.").font(.caption).foregroundStyle(.secondary) }
            if retry {
                HStack {
                    Button("Réessayer") { store.retry() }
                    Button("Sources") { showingSources = true }
                }
                .font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func connectionTitle(_ store: QBittorrentMonitorStore) -> String {
        switch store.connectionState {
        case .idle: "Non configuré"
        case .paused: "En pause"
        case .connecting: "Connexion…"
        case .live: store.isStale ? "Données obsolètes" : "Connecté"
        case .retrying: "Déconnecté"
        case .failed: "Indisponible"
        }
    }

    private func connectionColor(_ store: QBittorrentMonitorStore) -> Color {
        switch store.connectionState {
        case .live: store.isStale ? .orange : .green
        case .failed: .red
        case .connecting, .retrying: .orange
        case .idle, .paused: .secondary
        }
    }

    private var optionsForm: some View {
        Form {
            if selectedSection == .summary {
                Section("Affichage") { Toggle("Graphique des débits", isOn: $showsChart) }
            }
            if selectedSection == .torrents {
                Section {
                    Picker("État", selection: $options.state) {
                        Text("Tous les états").tag(Optional<QBittorrentTorrentState.Group>.none)
                        ForEach(QBittorrentTorrentState.Group.allCases, id: \.self) { state in
                            Text(state.title).tag(Optional(state))
                        }
                    }
                    Picker("Catégorie", selection: $options.category) {
                        Text("Toutes les catégories").tag(Optional<String>.none)
                        ForEach(categories, id: \.self) { category in
                            Text(category.isEmpty ? "Sans catégorie" : category).tag(Optional(category))
                        }
                    }
                    Button("Réinitialiser les filtres") {
                        options.state = nil
                        options.category = nil
                        options.query = ""
                        options.quickFilter = .all
                    }
                } header: {
                    Text("Filtres")
                } footer: {
                    Text("Actifs : téléchargements et envois en cours, hors arrêt, attente et blocage. Les statistiques restent globales au serveur.")
                }
                Section {
                    Picker("Trier par", selection: $options.sort) {
                        ForEach(QBittorrentListOptions.Sort.allCases) { sort in Text(sort.title).tag(sort) }
                    }
                    Picker("Ordre", selection: $options.ascending) {
                        Text(options.sort.descendingTitle).tag(false)
                        Text(options.sort.ascendingTitle).tag(true)
                    }
                } header: {
                    Text("Tri")
                } footer: {
                    if options.sort == .lastActivity {
                        Text("La dernière activité correspond au dernier transfert de données, pas à une modification du torrent.")
                    }
                }
            }
            Section {
                Button("Gérer les sources qBittorrent") {
                    openSourcesAfterOptions = true
                    showingOptions = false
                }
            }
        }
        .navigationTitle(selectedSection == .summary ? "Affichage" : "Filtres et affichage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fermer", systemImage: "xmark") { showingOptions = false }
                    .labelStyle(.iconOnly)
            }
        }
    }

    private func updateLifecycle() {
        store?.setLifecycle(pageVisible: (hasAppeared || detailTarget != nil) && isVisible && !showingSources && !showingOptions && !openSourcesAfterOptions,
                            scenePhase: scenePhase)
    }

    private struct ProjectionID: Hashable {
        let sourceID: UUID?
        let revision: UUID
        let receivedAt: Date?
        let options: QBittorrentListOptions
    }
}

/// Receives the remaining safe-area proposal below the selector, above the native tab bar.
/// Minimum readable sizes decide whether ViewThatFits must use its scrolling fallback.
nonisolated private struct QBittorrentSummaryLayout: Layout {
    private func minimumSizes(width: CGFloat, subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: 0)) }
    }

    private func spacing(for height: CGFloat?) -> CGFloat {
        min(14, max(8, (height ?? 500) * 0.018))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(0, proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 320)
        let height = proposal.height.flatMap { $0.isFinite ? max(0, $0) : nil }
        let sizes = minimumSizes(width: width, subviews: subviews)
        let visibleCount = sizes.filter { $0.height > 0 }.count
        let minimum = sizes.reduce(CGFloat.zero) { $0 + $1.height } +
            CGFloat(max(0, visibleCount - 1)) * spacing(for: height)
        return CGSize(width: width, height: max(minimum, height ?? minimum))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = minimumSizes(width: bounds.width, subviews: subviews)
        let visible = sizes.indices.filter { sizes[$0].height > 0 }
        let gap = spacing(for: bounds.height)
        let minimum = sizes.reduce(CGFloat.zero) { $0 + $1.height } + CGFloat(max(0, visible.count - 1)) * gap
        let extra = max(0, bounds.height - minimum)
        // Index 0 is the fixed status/loading notice; cards and chart share only the spare height.
        let flexible = visible.filter { $0 > 0 }
        let totalWeight = flexible.reduce(CGFloat.zero) { $0 + ($1 == 1 ? 0.45 : 0.55) }
        var y = bounds.minY
        for index in subviews.indices {
            let weight: CGFloat = index == 1 ? 0.45 : 0.55
            let addition = flexible.contains(index) && totalWeight > 0 ? extra * weight / totalWeight : 0
            let height = sizes[index].height + addition
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                                 proposal: ProposedViewSize(width: bounds.width, height: height))
            if height > 0 {
                y += height
                if index != visible.last { y += gap }
            }
        }
    }
}
