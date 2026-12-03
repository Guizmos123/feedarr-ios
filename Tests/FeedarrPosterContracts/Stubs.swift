// Host-only session boundary; transport, API, DTOs and view models are production sources.
import Foundation
import Observation

nonisolated enum FeedarrSourcesManagerError: Error { case missingCredentials, unavailable }
@MainActor @Observable final class FeedarrSourcesManager {
    var source: FeedarrSource?
    var loadError: FeedarrSourcesManagerError?
    var configurationRevision = UUID()
    var catalogueRevision = UUID()
    func invalidateCatalogue(expectedConfiguration: UUID) {
        if expectedConfiguration == configurationRevision { catalogueRevision = UUID() }
    }
}
nonisolated enum FeedarrTorrentService { static let maximumBytes = 8 * 1_024 * 1_024 }
