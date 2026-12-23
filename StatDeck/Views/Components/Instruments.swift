import StatDeckCore
import SwiftUI

/// A large live readout: SF Mono tabular number with a quieter unit.
struct MetricReadout: View {
    var title: String
    var value: FormattedValue
    var tint: Color = .primary
    var detail: String?
    var symbol: String?
    var size: Font.TextStyle = .title3

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).foregroundStyle(tint).imageScale(.small) }
                Text(title).font(.subheadline).foregroundStyle(.secondary).textCase(.uppercase)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.number)
                    .font(value.number.contains(where: \.isNumber) ? .metric(size) : .system(size).weight(.medium))
                    .foregroundStyle(tint == .primary ? Color.primary : tint)
                    .contentTransition(.numericText())
                Text(value.unit).font(.body).foregroundStyle(.secondary)
            }
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value.text, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Circular gauge. Shape plus numeric label, so it never depends on colour alone.
struct RingGauge: View {
    var fraction: Double
    var tint: Color
    var lineWidth: CGFloat = 7
    var label: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.09), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // Animate visible moves only (5% steps): animating every 1 s sample kept an open
                // menu's gauges redrawing at display rate half the time. A spring retargets from
                // where the ring is when the next reading lands, instead of restarting.
                .animation(MotionToken.gauge.animation(reduceMotion: reduceMotion), value: (fraction * 20).rounded())
            if let label {
                Text(label)
                    .font(label.contains(where: \.isNumber) ? .metric(.body, weight: .semibold) : .body.weight(.semibold))
                    .minimumScaleFactor(0.6).lineLimit(1).padding(lineWidth)
            }
        }
        .accessibilityHidden(label == nil)
    }
}

struct BarSegment: Identifiable {
    var id: String
    var label: String
    var value: Double
    var color: Color
    var pattern: Bool = false
}

/// A stacked horizontal bar with a legend (memory breakdown, disk space).
struct SegmentedBar: View {
    var segments: [BarSegment]
    var total: Double
    var format: (Double) -> String
    var height: CGFloat = 12
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                HStack(spacing: 1.5) {
                    ForEach(segments) { segment in
                        let width = total > 0 ? geometry.size.width * CGFloat(segment.value / total) : 0
                        ZStack {
                            Rectangle().fill(segment.color)
                            if differentiate || segment.pattern {
                                HatchPattern().stroke(Color.primary.opacity(0.25), lineWidth: 1)
                            }
                        }
                        .frame(width: max(0, width - 1.5))
                    }
                    Spacer(minLength: 0)
                }
                .background(Color.primary.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: height / 3, style: .continuous))
            }
            .frame(height: height)
            FlowLegend(items: segments.map { ($0.label, $0.color, format($0.value)) })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(segments.map { "\($0.label) \(format($0.value))" }.joined(separator: ", "))
    }
}

nonisolated struct HatchPattern: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        stride(from: -rect.height, to: rect.width, by: 5).forEach { x in
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
        }
        return path
    }
}

struct FlowLegend: View {
    var items: [(String, Color, String)]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { content }
            VStack(alignment: .leading, spacing: 4) { content }
        }
    }
    @ViewBuilder private var content: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(item.1).frame(width: 9, height: 9)
                Text(item.0).font(.subheadline).foregroundStyle(.secondary)
                Text(item.2).font(.subheadline.monospacedDigit())
            }
        }
    }
}

/// Thin horizontal usage bar with semantic colour and a numeric label.
struct UsageBar: View {
    var fraction: Double
    var tint: Color
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(tint).frame(width: max(height, geometry.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A calm key/value row for technical details. Measurements use tabular figures/// or addresses, and can be copied.
struct DetailRow: View {
    var label: String
    var value: String
    var monospaced = true
    var copyable = false
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? .body.monospacedDigit() : .body)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .lineLimit(2)
            if copyable {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Copy \(label)"))
                .accessibilityLabel(String(localized: "Copy \(label)"))
            }
        }
        .font(.body)
        .help(note ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// Explains why a value is not a plain reading. Never shows a number for unavailable data.
struct AvailabilityNote: View {
    var availability: Availability
    var compact = false

    var body: some View {
        if let explanation = availability.explanation {
            Label {
                Text(compact ? availability.label : "\(availability.label). \(explanation)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            .help(explanation)
            .accessibilityElement(children: .combine)
        }
    }

    private var symbol: String {
        switch availability {
        case .available: "checkmark.circle"
        case .estimated: "function"
        case .unavailable: "clock.badge.questionmark"
        case .restricted: "lock"
        case .unsupported: "nosign"
        }
    }

    private var color: Color {
        switch availability {
        case .restricted: Palette.orange
        default: .secondary
        }
    }
}

/// Measured value text: the number when usable, otherwise the availability label.
struct MeasuredText: View {
    var measured: Measured<Double>
    var format: (Double) -> String
    var body: some View {
        if let value = measured.value {
            HStack(spacing: 4) {
                Text(format(value)).font(.body.monospacedDigit())
                if case .estimated(let note) = measured.availability {
                    Image(systemName: "function").font(.subheadline).foregroundStyle(.secondary).help(note)
                        .accessibilityLabel(String(localized: "Estimated"))
                }
            }
        } else {
            Text(measured.availability.label)
                .foregroundStyle(.secondary)
                .help(measured.availability.explanation ?? "")
        }
    }
}

/// Section framing for detail pages: a titled band with an optional trailing control and a
/// stable surface for content. Used as a vertical sequence, not a card grid.
struct DeckPanel<Content: View, Accessory: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() },
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.subtitle = subtitle; self.accessory = accessory; self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                accessory()
            }
            content()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentSurface()
        }
        // Settings search scrolls to a panel by its title.
        .id(title)
    }
}

/// Polished empty / loading / denied / unsupported / disconnected / stale / error states.
enum DeckState {
    case loading, empty(String), denied(String), unsupported(String), disconnected(String), stale(Date), error(String), paused
}

struct DeckStateView: View {
    var state: DeckState
    var action: (title: String, run: () -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            if case .loading = state {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(tint)
            }
            Text(title).font(.headline)
            Text(message).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            if let action {
                Button(action.title, action: action.run).buttonStyle(.glass)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch state {
        case .loading: "hourglass"
        case .empty: "tray"
        case .denied: "lock.shield"
        case .unsupported: "nosign"
        case .disconnected: "cable.connector.slash"
        case .stale: "clock.arrow.circlepath"
        case .error: "exclamationmark.triangle"
        case .paused: "pause.circle"
        }
    }

    private var tint: Color {
        switch state {
        case .denied, .stale: Palette.orange
        case .error: Palette.red
        default: .secondary
        }
    }

    private var title: String {
        switch state {
        case .loading: String(localized: "Collecting the first sample")
        case .empty: String(localized: "Nothing to show yet")
        case .denied: String(localized: "Access not granted")
        case .unsupported: String(localized: "Not available on this Mac")
        case .disconnected: String(localized: "Disconnected")
        case .stale: String(localized: "Data is out of date")
        case .error: String(localized: "Something went wrong")
        case .paused: String(localized: "Monitoring is paused")
        }
    }

    private var message: String {
        switch state {
        case .loading: String(localized: "Rates need two samples, so values appear after a second or two.")
        case .empty(let m), .denied(let m), .unsupported(let m), .disconnected(let m), .error(let m): m
        case .stale(let date): String(localized: "Last updated \(date.relativeDescription). StatDeck will retry automatically.")
        case .paused: String(localized: "Resume monitoring to see live values. History has a gap for the paused period.")
        }
    }
}

/// App icon + name for a process row.
struct ProcessIcon: View {
    var path: String?
    var body: some View {
        Image(nsImage: ProcessIconCache.icon(for: path))
            .resizable()
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

@MainActor
enum ProcessIconCache {
    private static var cache: [String: NSImage] = [:]
    private static let generic = NSWorkspace.shared.icon(for: .unixExecutable)

    static func icon(for path: String?) -> NSImage {
        guard let path else { return generic }
        let bundlePath = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } ?? path
        if let cached = cache[bundlePath] { return cached }
        if cache.count > 400 { cache.removeAll() }
        let icon = bundlePath.hasSuffix(".app") ? NSWorkspace.shared.icon(forFile: bundlePath) : generic
        icon.size = NSSize(width: 16, height: 16)
        cache[bundlePath] = icon
        return icon
    }
}
