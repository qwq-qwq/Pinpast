import Charts
import SwiftUI

/// Шкала времени: дни со снимками по неделям (на узком окне по месяцам), стопкой по расстоянию от дома.
/// Протягивание выбирает период и прилипает к столбцам, щелчок выбирает один столбец.
struct TimelineView: View {
    @Environment(LibraryStore.self) private var store
    let playback: Playback
    let showsPlayhead: Bool
    let onSelect: (ClosedRange<Int>?) -> Void

    @State private var drag: ClosedRange<Int>?
    @State private var hoverBin: TimelineBin?

    /// Единицы в легенде полос расстояния: при смене в Settings шкала перерисовывается
    @AppStorage(DistanceUnit.key) private var distanceUnit = DistanceUnit.automatic

    private static let minWeekWidth = 5.0

    var body: some View {
        let _ = distanceUnit
        GeometryReader { geometry in
            if let ds = store.dataset {
                let weeks = Double(ds.lastDay - ds.firstDay) / 7 + 1
                let unit: TimelineUnit = geometry.size.width / weeks >= Self.minWeekWidth ? .week : .month
                let bins = Summary.timeline(ds, days: store.days, unit: unit)
                VStack(alignment: .leading, spacing: 6) {
                    header
                    if !bins.isEmpty { chart(bins: bins, unit: unit) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ForEach(Geo.bands.indices, id: \.self) { band in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.band(band)).frame(width: 12, height: 9)
                    Text(Geo.bands[band].label)
                    Text(Geo.bands[band].range).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Text(hoverText).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.caption)
    }

    private var hoverText: String {
        guard let bin = hoverBin else { return "Drag across the timeline to select a period" }
        let total = bin.days.reduce(0, +)
        let parts = Geo.bands.indices.filter { bin.days[$0] > 0 }.map { "\(Geo.bands[$0].label) \(bin.days[$0])" }
        return "\(Format.range(bin.startDay, bin.endDay)): \(Format.days(total)) with photos"
            + (parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))") + ", \(Format.photos(bin.photos))"
    }

    private struct Segment {
        let band: Int
        let from: Double
        let to: Double
    }

    private func chart(bins: [TimelineBin], unit: TimelineUnit) -> some View {
        let yMax = unit == .week ? 7.0 : 31.0
        let gap = yMax * 0.02 // зазор между сегментами стопки, около 2 pt
        let selection = drag ?? store.range
        let domain = Double(bins[0].startDay)...Double(bins[bins.count - 1].endDay + 1)
        return Chart {
            if let selection {
                RectangleMark(xStart: .value("Start", Double(selection.lowerBound)), xEnd: .value("End", Double(selection.upperBound + 1)),
                              yStart: .value("Bottom", 0.0), yEnd: .value("Top", yMax))
                    .foregroundStyle(Color.primary.opacity(0.06))
            }
            ForEach(bins) { bin in
                let inSelection = selection.map { bin.endDay >= $0.lowerBound && bin.startDay <= $0.upperBound } ?? true
                let inset = Double(bin.endDay - bin.startDay + 1) * 0.15
                ForEach(stack(bin, gap: gap), id: \.band) { segment in
                    RectangleMark(xStart: .value("Start", Double(bin.startDay) + inset), xEnd: .value("End", Double(bin.endDay + 1) - inset),
                                  yStart: .value("From", segment.from), yEnd: .value("To", segment.to))
                        .foregroundStyle(Theme.band(segment.band))
                        .opacity(inSelection ? 1 : 0.3)
                }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...yMax)
        .chartYAxis { AxisMarks(position: .leading, values: [0.0, yMax]) }
        .chartXAxis {
            AxisMarks(values: yearStarts(domain)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let day = value.as(Double.self) { Text(String(Format.year(Int(day)))) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard let a = binIndex(atX: value.startLocation.x - plot.minX, proxy: proxy, bins: bins),
                                      let b = binIndex(atX: value.location.x - plot.minX, proxy: proxy, bins: bins) else { return }
                                drag = bins[min(a, b)].startDay...bins[max(a, b)].endDay
                            }
                            .onEnded { _ in
                                if let drag { onSelect(drag) }
                                drag = nil
                            }
                    )
                    .onContinuousHover { phase in
                        switch phase {
                        case let .active(location):
                            hoverBin = binIndex(atX: location.x - plot.minX, proxy: proxy, bins: bins).map { bins[$0] }
                        case .ended:
                            hoverBin = nil
                        }
                    }
                if showsPlayhead {
                    PlayheadView(playback: playback, proxy: proxy, plot: plot)
                }
            }
        }
    }

    private func stack(_ bin: TimelineBin, gap: Double) -> [Segment] {
        var segments: [Segment] = [], base = 0.0
        for band in bin.days.indices where bin.days[band] > 0 {
            let from = base + (segments.isEmpty ? 0 : gap)
            let to = base + Double(bin.days[band])
            segments.append(Segment(band: band, from: from, to: max(from, to)))
            base = to
        }
        return segments
    }

    private func yearStarts(_ domain: ClosedRange<Double>) -> [Double] {
        let first = Format.year(Int(domain.lowerBound)), last = Format.year(Int(domain.upperBound))
        return (first...last).map { Double(Format.yearStart($0)) }.filter { domain.contains($0) }
    }

    private func binIndex(atX x: CGFloat, proxy: ChartProxy, bins: [TimelineBin]) -> Int? {
        guard let value = proxy.value(atX: x, as: Double.self), !bins.isEmpty else { return nil }
        let day = Int(value.rounded(.down))
        if day <= bins[0].startDay { return 0 }
        var low = 0, high = bins.count - 1
        if day >= bins[high].startDay { return high }
        while low < high { // последний столбец, который начинается не позже дня
            let mid = (low + high + 1) / 2
            if bins[mid].startDay <= day { low = mid } else { high = mid - 1 }
        }
        return low
    }
}

/// Отметка текущего снимка хронологии. Отдельный вид: при смене дня перерисовывается он, а не весь график
private struct PlayheadView: View {
    let playback: Playback
    let proxy: ChartProxy
    let plot: CGRect

    var body: some View {
        if let day = playback.headDay, let x = proxy.position(forX: Double(day) + 0.5) {
            Rectangle()
                .fill(Color.primary)
                .frame(width: 1.5, height: plot.height)
                .position(x: plot.minX + x, y: plot.midY)
                .allowsHitTesting(false)
        }
    }
}
