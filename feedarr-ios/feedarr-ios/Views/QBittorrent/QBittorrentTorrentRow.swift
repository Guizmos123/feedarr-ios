import SwiftUI

struct QBittorrentTorrentRow: View {
    let torrent: QBittorrentTorrent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(torrent.displayName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(QBittorrentFormatting.bytes(torrent.sizeBytes ?? torrent.totalSizeBytes))
                Text(torrent.state.title)
                    .foregroundStyle(torrent.state.group == .error ? Color.red : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(torrent.progress.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                    .monospacedDigit()
                    .layoutPriority(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let progress = torrent.progress {
                ProgressView(value: progress, total: 1)
                    .tint(torrent.progressColor)
                    .accessibilityLabel("Progression du téléchargement")
            } else {
                Capsule().fill(.quaternary).frame(height: 4)
                    .accessibilityLabel("Progression inconnue")
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    speeds
                    Spacer(minLength: 4)
                    remainingOrRatio
                }
                VStack(alignment: .leading, spacing: 4) {
                    speeds
                    remainingOrRatio
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var speeds: some View {
        HStack(spacing: 12) {
            Label(QBittorrentFormatting.rate(torrent.downloadBytesPerSecond), systemImage: "arrow.down")
                .accessibilityLabel("Réception : \(QBittorrentFormatting.rate(torrent.downloadBytesPerSecond))")
            Label(QBittorrentFormatting.rate(torrent.uploadBytesPerSecond), systemImage: "arrow.up")
                .accessibilityLabel("Envoi : \(QBittorrentFormatting.rate(torrent.uploadBytesPerSecond))")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var remainingOrRatio: some View {
        if torrent.isComplete {
            Text("Ratio \(torrent.ratio.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "—")")
        } else {
            Text(QBittorrentFormatting.eta(torrent.etaSeconds))
        }
    }
}
