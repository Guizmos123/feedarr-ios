//
//  FeedarrTorrentExportSheet.swift
//  Yattee
//
//  Share a validated local torrent using the native iOS activity sheet.
//

import Foundation
#if os(iOS)
import SwiftUI
import UIKit
#endif

nonisolated enum FeedarrTorrentExportOutcome: Equatable, Sendable {
    case shared
    case unconfirmed
    case cancelled
    case failed(FeedarrTorrentError)

    init(activitySelected: Bool, completed: Bool, error: NSError?) {
        if let error {
            self = error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError
                ? .cancelled : .failed(.exportInterrupted)
        } else if completed {
            self = .shared
        } else {
            self = activitySelected ? .unconfirmed : .cancelled
        }
    }
}

@MainActor
final class FeedarrTorrentExport: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    private(set) var outcome: FeedarrTorrentExportOutcome?
    private let onOutcome: @MainActor (FeedarrTorrentExportOutcome) -> Void

    init(url: URL, onOutcome: @escaping @MainActor (FeedarrTorrentExportOutcome) -> Void = { _ in }) throws {
        do {
            _ = try FeedarrTorrentService.validateLocalFile(url)
        } catch {
            FeedarrTorrentService.cleanUp(url)
            throw error
        }
        self.url = url
        self.onOutcome = onOutcome
    }

    deinit { FeedarrTorrentService.cleanUp(url) }

    func complete(_ result: FeedarrTorrentExportOutcome) -> Bool {
        guard outcome == nil else { return false }
        outcome = result
        onOutcome(result)
        return true
    }

    // UIKit's handler retains this export and its file independently of the SwiftUI sheet.
    func dismissed() {
        if outcome == nil { onOutcome(.unconfirmed) }
    }
}

#if os(iOS)
/// Pass only the actual file URL to UIKit; no text, HTTP URL or custom item provider.
struct FeedarrTorrentActivitySheet: UIViewControllerRepresentable {
    let export: FeedarrTorrentExport
    let onComplete: @MainActor @Sendable (UUID) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [export.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [export, onComplete] activity, completed, _, error in
            let result = FeedarrTorrentExportOutcome(activitySelected: activity != nil, completed: completed,
                                                     error: error.map { $0 as NSError })
            Task { @MainActor in
                if export.complete(result) { onComplete(export.id) }
            }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = controller.view
            popover.permittedArrowDirections = []
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
