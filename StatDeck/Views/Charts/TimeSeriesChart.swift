import Accessibility
import StatDeckCore
import SwiftUI

struct ChartSeries: Identifiable, Equatable {
    var id: String
    var label: String
    var color: Color
    var points: [ChartPoint]
    var dashed = false
    var showsEnvelope = false
    var filled = true
}

enum ChartYDomain: Equatable {
    case fraction              // 0...1
    case fixed(Double)         // 0...max
    case automatic(minimumMax: Double)
    case range(Double, Double)
}

/// A calm, legible time-series chart drawn with Canvas. Lines break across gaps (sleep,
/// pauses), peaks survive downsampling as a min/max envelope, hover and arrow keys inspect
/// values, and VoiceOver gets an audio-graph descriptor plus a text summary.
struct TimeSeriesChart: View, Equatable {
    /// Charts are redrawn only when what they show changes, not on every sample tick of
    /// their parent. `format` is a closure and deliberately not compared.
    nonisolated static func == (a: Self, b: Self) -> Bool {
        MainActor.assumeIsolated {
            a.series == b.series && a.range == b.range && a.yDomain == b.yDomain && a.height == b.height
                && a.now == b.now && a.showsAxis == b.showsAxis && a.sharedHover?.wrappedValue == b.sharedHover?.wrappedValue
        }
    }

    var series: [ChartSeries]
    var range: HistoryRange
    var yDomain: ChartYDomain = .fraction
    var format: (Double) -> String
    var height: CGFloat = 140
    var now: Date = Date()
    var showsAxis = true
    /// When set, hover/keyboard inspection is shared with other charts (synchronised timeline).
    var sharedHover: Binding<Double?>?
    /// The y-axis bounds, computed once per value: drawing calls `point()` for every plotted
    /// point, and an automatic domain otherwise rescans all series each time.
    private let yMax: Double
    private let yMin: Double

    init(series: [ChartSeries], range: HistoryRange, yDomain: ChartYDomain = .fraction, format: @escaping (Double) -> String,
         height: CGFloat = 140, now: Date = Date(), showsAxis: Bool = true, sharedHover: Binding<Double?>? = nil) {
        self.series = series; self.range = range; self.yDomain = yDomain; self.format = format
        self.height = height; self.now = now; self.showsAxis = showsAxis; self.sharedHover = sharedHover
        self.yMax = Self.upperBound(yDomain, series: series)
        if case .range(let lo, _) = yDomain { self.yMin = lo } else { self.yMin = 0 }
    }

    @State private var localHover: Double?
    private var hoverTime: Double? {
        get { sharedHover?.wrappedValue ?? localHover }
        nonmutating set { if let sharedHover { sharedHover.wrappedValue = newValue } else { localHover = newValue } }
    }
    @FocusState private var focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private var xDomain: ClosedRange<Double> {
        let end = now.timeIntervalSince1970
        return (end - range.duration)...end
    }

    private static func upperBound(_ domain: ChartYDomain, series: [ChartSeries]) -> Double {
        switch domain {
        case .fraction: return 1
        case .fixed(let max): return max
        case .range(_, let hi): return hi
        case .automatic(let minimumMax):
            var peak = 0.0
            for s in series {
                for p in s.points { peak = Swift.max(peak, s.showsEnvelope ? p.maximum : p.value) }
            }
            return Swift.max(minimumMax, niceCeiling(peak * 1.1))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geometry in
                let plot = CGRect(x: 0, y: 6, width: geometry.size.width - (showsAxis ? 70 : 0), height: geometry.size.height - 12)
                ZStack(alignment: .topLeading) {
                    // The series layer redraws only when the data, range or size changes; moving
                    // the pointer redraws just the cursor layer above it.
                    PlotLayer(chart: self, plot: plot, increasedContrast: contrast == .increased)
                        .equatable()
                    if let hoverTime {
                        Canvas(rendersAsynchronously: false) { context, _ in
                            drawCursor(context, plot: plot, time: hoverTime)
                        }
                        .allowsHitTesting(false)
                    }
                    if showsAxis { axisLabels(plot: plot) }
                    // The inspector is glass, so it materialises rather than fading.
                    GlassEffectContainer {
                        if let hoverTime { inspector(time: hoverTime, plot: plot) }
                    }
                    .allowsHitTesting(false)
                }
                // Only appearing and disappearing animate; while visible, the inspector tracks
                // the pointer 1:1 with no animation.
                .animation(MotionToken.reveal.animation(reduceMotion: reduceMotion), value: hoverTime != nil)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard plot.width > 0, location.x >= plot.minX, location.x <= plot.maxX,
                              location.y >= 0, location.y <= geometry.size.height else {
                            if !focused { hoverTime = nil }
                            return
                        }
                        let t = xDomain.lowerBound + Double((location.x - plot.minX) / plot.width) * (xDomain.upperBound - xDomain.lowerBound)
                        hoverTime = min(xDomain.upperBound, max(xDomain.lowerBound, t))
                    case .ended:
                        if !focused { hoverTime = nil }
                    }
                }
            }
            .frame(height: height)
            if series.count > 1 { legend }
        }
        // Charts join the key-view loop only with Full Keyboard Access, so they never steal
        // initial focus from the sidebar or a menu; VoiceOver users get the audio graph.
        .focusable(NSApp.isFullKeyboardAccessEnabled)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.escape) { hoverTime = nil; return .handled }
        .onChange(of: focused) { _, isFocused in if !isFocused { hoverTime = nil } }
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5).padding(-3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint(String(localized: "Use the left and right arrow keys to inspect values."))
        .accessibilityChartDescriptor(ChartDescriptor(series: series, format: format, yMax: yMax, range: range))
    }

    // MARK: Data preparation

    private struct Prepared {
        var series: ChartSeries
        var segments: [ChartSegment]
    }

    private func prepared(width: CGFloat) -> [Prepared] {
        let buckets = Swift.max(20, Int(width / 2))
        return series.map { s in
            let visible = s.points.filter { $0.time >= xDomain.lowerBound - range.maximumGap && $0.time <= xDomain.upperBound + 1 }
            let reduced = Downsampler.bucketed(visible, bucketCount: buckets, range: xDomain)
            return Prepared(series: s, segments: Downsampler.segments(reduced, maximumGap: Swift.max(range.maximumGap, range.duration / Double(buckets) * 2.5)))
        }
    }

    private func point(_ p: ChartPoint, value: Double, plot: CGRect) -> CGPoint {
        let x = plot.minX + CGFloat((p.time - xDomain.lowerBound) / (xDomain.upperBound - xDomain.lowerBound)) * plot.width
        let span = Swift.max(0.000001, yMax - yMin)
        let y = plot.maxY - CGFloat((Swift.min(yMax, Swift.max(yMin, value)) - yMin) / span) * plot.height
        return CGPoint(x: x, y: y)
    }

    // MARK: Drawing

    private func drawGrid(_ context: GraphicsContext, plot: CGRect, increasedContrast: Bool) {
        let lineColor = increasedContrast ? Color.primary.opacity(0.25) : Palette.gridLine
        for fraction in [0.0, 0.5, 1.0] {
            let y = plot.maxY - CGFloat(fraction) * plot.height
            var path = Path()
            path.move(to: CGPoint(x: plot.minX, y: y))
            path.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(path, with: .color(fraction == 0 ? Palette.baseline : lineColor),
                           style: StrokeStyle(lineWidth: 0.5, dash: fraction == 0 ? [] : [2, 3]))
        }
    }

    private func draw(_ item: Prepared, context: GraphicsContext, plot: CGRect, increasedContrast: Bool) {
        let lineWidth: CGFloat = increasedContrast ? 2 : 1.4
        let dash: [CGFloat] = item.series.dashed ? [4, 3] : []
        for segment in item.segments where !segment.points.isEmpty {
            if item.series.showsEnvelope, segment.points.count > 1 {
                var band = Path()
                band.move(to: point(segment.points[0], value: segment.points[0].maximum, plot: plot))
                for p in segment.points.dropFirst() { band.addLine(to: point(p, value: p.maximum, plot: plot)) }
                for p in segment.points.reversed() { band.addLine(to: point(p, value: p.minimum, plot: plot)) }
                band.closeSubpath()
                context.fill(band, with: .color(item.series.color.opacity(0.12)))
            }
            var line = Path()
            line.move(to: point(segment.points[0], value: segment.points[0].value, plot: plot))
            for p in segment.points.dropFirst() { line.addLine(to: point(p, value: p.value, plot: plot)) }
            if segment.points.count == 1 {
                let c = point(segment.points[0], value: segment.points[0].value, plot: plot)
                context.fill(Path(ellipseIn: CGRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3)), with: .color(item.series.color))
                continue
            }
            if item.series.filled && !item.series.dashed {
                var area = line
                area.addLine(to: CGPoint(x: point(segment.points.last!, value: 0, plot: plot).x, y: plot.maxY))
                area.addLine(to: CGPoint(x: point(segment.points[0], value: 0, plot: plot).x, y: plot.maxY))
                area.closeSubpath()
                context.fill(area, with: .color(item.series.color.opacity(0.12)))
            }
            context.stroke(line, with: .color(item.series.color),
                           style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dash))
        }
    }

    private func drawCursor(_ context: GraphicsContext, plot: CGRect, time: Double) {
        let x = plot.minX + CGFloat((time - xDomain.lowerBound) / (xDomain.upperBound - xDomain.lowerBound)) * plot.width
        var path = Path()
        path.move(to: CGPoint(x: x, y: plot.minY))
        path.addLine(to: CGPoint(x: x, y: plot.maxY))
        context.stroke(path, with: .color(.primary.opacity(0.35)), lineWidth: 1)
        for s in series {
            guard let nearest = nearest(in: s.points, to: time) else { continue }
            let c = point(nearest, value: nearest.value, plot: plot)
            context.fill(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)), with: .color(s.color))
        }
    }

    private func axisLabels(plot: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach([1.0, 0.5, 0.0], id: \.self) { fraction in
                Text(format(yMin + (yMax - yMin) * fraction))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: 64, alignment: .leading)
                    .position(x: plot.maxX + 38, y: plot.maxY - CGFloat(fraction) * plot.height)
            }
        }
        .accessibilityHidden(true)
    }

    private func inspector(time: Double, plot: CGRect) -> some View {
        let date = Date(timeIntervalSince1970: time)
        let x = plot.minX + CGFloat((time - xDomain.lowerBound) / (xDomain.upperBound - xDomain.lowerBound)) * plot.width
        return VStack(alignment: .leading, spacing: 3) {
            Text(date, format: range.duration > 86_400 ? .dateTime.weekday().hour().minute() : .dateTime.hour().minute().second())
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(series) { s in
                HStack(spacing: 5) {
                    SeriesKeyShape(color: s.color, dashed: s.dashed).frame(width: 12, height: 6)
                    Text(s.label).font(.subheadline)
                    Spacer(minLength: 6)
                    Text(nearest(in: s.points, to: time).map { format($0.value) } ?? "–")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                }
            }
        }
        .padding(8)
        .frame(width: 168)
        .glassEffect(.regular, in: .rect(cornerRadius: 10))
        .glassEffectTransition(.materialize)
        .offset(x: x > plot.width - 180 ? x - 176 : x + 8, y: 4)
        .allowsHitTesting(false)
    }

    /// The grid and series, drawn in one `Canvas`. Equatable on what it shows, so hovering
    /// and keyboard inspection don't re-run the downsampling and path building every frame.
    private struct PlotLayer: View, Equatable {
        let chart: TimeSeriesChart
        let plot: CGRect
        let increasedContrast: Bool

        nonisolated static func == (a: Self, b: Self) -> Bool {
            MainActor.assumeIsolated {
                a.plot == b.plot && a.increasedContrast == b.increasedContrast
                    && a.chart.series == b.chart.series && a.chart.range == b.chart.range
                    && a.chart.yDomain == b.chart.yDomain && a.chart.now == b.chart.now
            }
        }

        var body: some View {
            Canvas(rendersAsynchronously: false) { context, _ in
                chart.drawGrid(context, plot: plot, increasedContrast: increasedContrast)
                for item in chart.prepared(width: plot.width) {
                    chart.draw(item, context: context, plot: plot, increasedContrast: increasedContrast)
                }
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(series) { s in
                HStack(spacing: 5) {
                    SeriesKeyShape(color: s.color, dashed: s.dashed).frame(width: 14, height: 6)
                    Text(s.label).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Helpers

    private func nearest(in points: [ChartPoint], to time: Double) -> ChartPoint? {
        guard !points.isEmpty else { return nil }
        var low = 0, high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].time < time { low = mid + 1 } else { high = mid }
        }
        let candidate = points[low]
        let previous = low > 0 ? points[low - 1] : candidate
        let best = abs(previous.time - time) < abs(candidate.time - time) ? previous : candidate
        return abs(best.time - time) <= range.maximumGap ? best : nil
    }

    private func step(_ direction: Int) {
        let span = xDomain.upperBound - xDomain.lowerBound
        let current = hoverTime ?? xDomain.upperBound
        hoverTime = min(xDomain.upperBound, max(xDomain.lowerBound, current + Double(direction) * span / 40))
    }

    private var accessibilitySummary: String {
        let parts = series.map { s -> String in
            let values = s.points.map(\.value)
            guard let lo = values.min(), let hi = values.max(), let last = values.last else {
                return String(localized: "\(s.label): no data in this range")
            }
            let average = values.reduce(0, +) / Double(values.count)
            return String(localized: "\(s.label): now \(format(last)), average \(format(average)), low \(format(lo)), high \(format(hi))")
        }
        return range.accessibilityLabel + ". " + parts.joined(separator: ". ")
    }

    static func niceCeiling(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let exponent = pow(10, floor(log10(value)))
        let fraction = value / exponent
        let nice: Double = fraction <= 1 ? 1 : fraction <= 2 ? 2 : fraction <= 2.5 ? 2.5 : fraction <= 5 ? 5 : 10
        return nice * exponent
    }
}

struct SeriesKeyShape: View {
    var color: Color
    var dashed: Bool
    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height / 2))
            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dashed ? [3, 2] : []))
        }
        .accessibilityHidden(true)
    }
}

/// VoiceOver audio-graph support.
struct ChartDescriptor: AXChartDescriptorRepresentable {
    var series: [ChartSeries]
    var format: (Double) -> String
    var yMax: Double
    var range: HistoryRange

    func makeChartDescriptor() -> AXChartDescriptor {
        let start = Date().addingTimeInterval(-range.duration).timeIntervalSince1970
        let xAxis = AXNumericDataAxisDescriptor(title: String(localized: "Time"), range: start...Date().timeIntervalSince1970, gridlinePositions: []) { value in
            Date(timeIntervalSince1970: value).formatted(date: .omitted, time: .shortened)
        }
        let yAxis = AXNumericDataAxisDescriptor(title: String(localized: "Value"), range: 0...Swift.max(yMax, 0.0001), gridlinePositions: []) { value in
            format(value)
        }
        let data = series.map { s in
            AXDataSeriesDescriptor(name: s.label, isContinuous: true,
                                   dataPoints: Downsampler.bucketed(s.points, bucketCount: 60).map { AXDataPoint(x: $0.time, y: $0.value) })
        }
        return AXChartDescriptor(title: range.accessibilityLabel, summary: nil, xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: data)
    }
}
