import SwiftUI

struct QBittorrentDashboardView: View {
    let snapshot: QBittorrentMonitorSnapshot?
    @ScaledMetric(relativeTo: .title2) private var minimumCardHeight: CGFloat = 128
    @ScaledMetric(relativeTo: .subheadline) private var labelHeight: CGFloat = 34
    @ScaledMetric(relativeTo: .title2) private var valueHeight: CGFloat = 46

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    metric("Réception", symbol: "arrow.down", value: QBittorrentFormatting.rate(snapshot?.server.downloadBytesPerSecond), color: .green)
                    metric("Envoi", symbol: "arrow.up", value: QBittorrentFormatting.rate(snapshot?.server.uploadBytesPerSecond), color: .blue)
                }
                .frame(maxHeight: .infinity)
                HStack(spacing: 10) {
                    metric("Téléchargements actifs", symbol: "arrow.down.circle", value: snapshot.map { $0.activeDownloadCount.formatted() } ?? "—", color: .blue)
                    metric("Espace libre du serveur", symbol: "externaldrive", value: QBittorrentFormatting.bytes(snapshot?.server.freeSpaceBytes), color: .primary)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(minHeight: minimumCardHeight * 2 + 10, idealHeight: minimumCardHeight * 2 + 10, maxHeight: .infinity)
        }
    }

    private func metric(_ title: String, symbol: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: labelHeight, alignment: .topLeading)
            Spacer(minLength: 4)
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: valueHeight, alignment: .bottomLeading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: minimumCardHeight, maxHeight: .infinity, alignment: .topLeading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}
