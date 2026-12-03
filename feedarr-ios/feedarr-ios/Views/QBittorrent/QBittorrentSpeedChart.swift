import SwiftUI
import Charts

struct QBittorrentSpeedChart: View {
    let samples: [QBittorrentSpeedSample]
    let referenceDate: Date
    @State private var selectedDate: Date?
    @ScaledMetric(relativeTo: .body) private var minimumChartHeight: CGFloat = 144
    @ScaledMetric(relativeTo: .caption) private var readoutHeight: CGFloat = 56

    private struct Point: Identifiable {
        let id: String
        let date: Date
        let speed: Double
        let direction: String
        let series: String
    }

    private var points: [Point] {
        var result: [Point] = []
        // IDs belong to the recorded samples, never to this view's lifetime or a moving-window counter.
        // Sorting preserves chronology without adding or interpolating measurements.
        for sample in samples.sorted(by: {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date
        }) {
            if let speed = sample.downloadBytesPerSecond {
                result.append(Point(id: sample.id.uuidString + "-down", date: sample.date, speed: Double(speed),
                    direction: "Réception", series: sample.downloadSeriesID.uuidString + "-down"))
            }
            if let speed = sample.uploadBytesPerSecond {
                result.append(Point(id: sample.id.uuidString + "-up", date: sample.date, speed: Double(speed),
                    direction: "Émission", series: sample.uploadSeriesID.uuidString + "-up"))
            }
        }
        return result
    }

    // Stay near a real measurement; never interpolate a value across a disconnection.
    private var selectedSample: QBittorrentSpeedSample? {
        guard let selectedDate else { return nil }
        let start = referenceDate.addingTimeInterval(-60)
        let sample = samples.filter { $0.date >= start && $0.date <= referenceDate }.min {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }
        guard let sample, abs(sample.date.timeIntervalSince(selectedDate)) <= 2 else { return nil }
        return sample
    }

    var body: some View {
        let points = points
        let maximum = max(points.map(\.speed).max() ?? 0, 1024)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Débits").font(.headline)
                Spacer()
                Text("60 dernières secondes").font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            selectionReadout
            Chart {
                ForEach(points) { point in
                    LineMark(x: .value("Heure", point.date), y: .value("Débit", point.speed),
                             series: .value("Segment", point.series))
                        .foregroundStyle(by: .value("Direction", point.direction))
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        .interpolationMethod(.linear)
                        .symbol(.circle)
                        .symbolSize(10)
                        .accessibilityLabel(point.direction)
                        .accessibilityValue(QBittorrentFormatting.axisRate(point.speed))
                }
                if let sample = selectedSample {
                    RuleMark(x: .value("Mesure sélectionnée", sample.date))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
            }
            .chartForegroundStyleScale(["Réception": Color.green, "Émission": Color.blue])
            .chartXScale(domain: referenceDate.addingTimeInterval(-60)...referenceDate)
            .chartYScale(domain: 0...(maximum * 1.1))
            .chartXSelection(value: $selectedDate)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(.quaternary)
                    AxisTick(length: 3)
                    AxisValueLabel(format: .dateTime.minute().second(), verticalSpacing: 8)
                        .font(.caption)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(.quaternary)
                    AxisValueLabel {
                        if let speed = value.as(Double.self) {
                            Text(QBittorrentFormatting.axisRate(speed))
                                .font(.caption).monospacedDigit()
                        }
                    }
                }
            }
            .chartPlotStyle { plot in plot.padding(.horizontal, 6).padding(.vertical, 8) }
            .chartLegend(position: .bottom, alignment: .leading, spacing: 16) {
                HStack(spacing: 24) {
                    legend("Réception", color: .green)
                    legend("Émission", color: .blue)
                }
                .padding(.top, 8)
            }
            .frame(minHeight: minimumChartHeight, idealHeight: minimumChartHeight, maxHeight: .infinity)
            .overlay {
                if points.isEmpty {
                    Text("Historique des débits indisponible")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
            }
        }
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        .transaction { $0.animation = nil }
        .onChange(of: referenceDate) {
            if let selectedDate, selectedDate < referenceDate.addingTimeInterval(-60) {
                self.selectedDate = nil
            }
        }
    }

    private var selectionReadout: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let sample = selectedSample {
                Text(sample.date, format: .dateTime.hour().minute().second())
                    .font(.caption).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 16) {
                    selectedRate("Réception", value: sample.downloadBytesPerSecond, color: .green)
                    selectedRate("Émission", value: sample.uploadBytesPerSecond, color: .blue)
                }
            } else {
                Text(selectedDate == nil ? "Faites glisser sur le graphique pour lire les débits."
                     : "Aucune mesure à cet instant.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: readoutHeight, alignment: .topLeading)
    }

    private func selectedRate(_ title: String, value: Int64?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(QBittorrentFormatting.rate(value))
                .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func legend(_ title: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
