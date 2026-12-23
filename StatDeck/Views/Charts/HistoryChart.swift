import StatDeckCore
import SwiftUI

struct SeriesSpec: Equatable, Identifiable {
    var key: SeriesKey
    var label: String
    var color: Color
    var dashed = false
    var scale: Double = 1
    var showsEnvelope = false
    var filled = true
    var id: String { key.rawValue }
}

/// Loads points from the history store and draws them. The 10-minute range follows every
/// tick from the in-memory buffer; longer ranges reload from SQLite every 15 ticks.
struct HistoryChart: View {
    @Environment(AppModel.self) private var model
    var specs: [SeriesSpec]
    var range: HistoryRange
    var yDomain: ChartYDomain = .fraction
    var height: CGFloat = 140
    var showsAxis = true
    var sharedHover: Binding<Double?>?
    var format: (Double) -> String

    @State private var series: [ChartSeries] = []
    @State private var loadedAt = Date()

    private var reloadKey: String {
        let tick = model.live.tick
        let bucket = range == .tenMinutes ? tick : tick / 15
        return "\(range.rawValue)|\(bucket)|\(specs.map(\.key.rawValue).joined(separator: ","))"
    }

    var body: some View {
        TimeSeriesChart(series: series, range: range, yDomain: yDomain, format: format, height: height, now: loadedAt, showsAxis: showsAxis,
                        sharedHover: sharedHover)
            .equatable()
            .task(id: reloadKey) { await load() }
            .overlay {
                if series.allSatisfy({ $0.points.isEmpty }) {
                    Text(range == .tenMinutes ? String(localized: "Collecting…") : String(localized: "No history recorded for this range yet"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
    }

    private func load() async {
        let history = model.history
        let now = Date()
        var loaded: [ChartSeries] = []
        for spec in specs {
            var points = await history.points(series: spec.key, range: range, now: now)
            if spec.scale != 1 {
                points = points.map { ChartPoint(time: $0.time, value: $0.value * spec.scale, minimum: $0.minimum * spec.scale, maximum: $0.maximum * spec.scale) }
            }
            loaded.append(ChartSeries(id: spec.key.rawValue, label: spec.label, color: spec.color, points: points, dashed: spec.dashed,
                                      showsEnvelope: spec.showsEnvelope || range.tier != nil, filled: spec.filled))
        }
        guard !Task.isCancelled else { return }
        series = loaded
        loadedAt = now
    }
}

/// Segmented history-range picker used in toolbars and section headers.
struct RangePicker: View {
    @Binding var selection: HistoryRange
    var compact = false
    var asMenu = false

    var body: some View {
        if asMenu {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var picker: some View {
        Picker(String(localized: "History range"), selection: $selection) {
            ForEach(compact ? [.tenMinutes, .oneHour, .twelveHours, .oneDay, .sevenDays, .twentyEightDays] : HistoryRange.allCases) { range in
                Text(range.shortLabel).tag(range).accessibilityLabel(range.accessibilityLabel)
            }
        }
        .labelsHidden()
        .fixedSize()
        .help(String(localized: "Choose how much history to show"))
    }
}
