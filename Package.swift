// swift-tools-version: 6.2
import PackageDescription

// Host-side regression tests compile the actual network sources without the iOS UI or a simulator.
let package = Package(
    name: "FeedarrQBittorrentNetworking",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "QBittorrentNetworking",
            path: "feedarr-ios/feedarr-ios",
            exclude: [
                "Assets.xcassets", "ContentView.swift", "MyApp.swift", "Views/Navigation", "Views/Feedarr", "Models/Feedarr", "Services/Feedarr",
                "Views/QBittorrent/QBittorrentDashboardView.swift",
                "Views/QBittorrent/QBittorrentMonitorStore.swift",
                "Views/QBittorrent/QBittorrentServerEditorModel.swift",
                "Views/QBittorrent/QBittorrentServersView.swift",
                "Views/QBittorrent/QBittorrentSpeedChart.swift",
                "Views/QBittorrent/QBittorrentTorrentRow.swift",
                "Views/QBittorrent/QBittorrentTorrentDetailView.swift",
                "Services/QBittorrent/QBittorrentAPIClient.swift",
                "Services/QBittorrent/QBittorrentSourcesManager.swift"
            ],
            sources: [
                "Services/QBittorrent/QBittorrentSession.swift",
                "Services/QBittorrent/QBittorrentConnectionValidator.swift",
                "Services/QBittorrent/QBittorrentCredentialsStore.swift",
                "Services/QBittorrent/QBittorrentServerURL.swift",
                "Services/QBittorrent/QBittorrentError.swift",
                "Services/QBittorrent/QBittorrentSyncEngine.swift",
                "Views/QBittorrent/QBittorrentListOptions.swift",
                "Views/QBittorrent/QBittorrentPresentation.swift",
                "Models/QBittorrent/QBittorrentSource.swift",
                "Models/QBittorrent/QBittorrentTorrent.swift",
                "Models/QBittorrent/QBittorrentTorrentAction.swift",
                "Models/QBittorrent/QBittorrentMonitorSnapshot.swift"
            ],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "QBittorrentNetworkingTests", dependencies: ["QBittorrentNetworking"],
                    path: "Tests/QBittorrentNetworkingTests")
    ],
    swiftLanguageModes: [.v5]
)
