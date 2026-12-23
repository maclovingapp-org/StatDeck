import AppKit
import StatDeckCore
import SwiftUI

enum Metrics {
    static let barControlHeight: CGFloat = 36
    /// The translucent margin around the container card.
    static let containerMargin: CGFloat = 12
    static let containerRadius: CGFloat = 12
    static let sidebarWidth: CGFloat = 228
    /// Sidebar content starts below the window's traffic lights.
    static let trafficLightsInset: CGFloat = 46
}

/// The translucent material behind the whole window: the sidebar and the margins around the
/// container are this one surface.
struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The bar across the top of a section, inside the window's container card. The system
/// toolbar can only sit against the window's top edge, so the bar is drawn here, with real
/// Liquid Glass controls.
struct DeckTopBar: View {
    @Environment(AppModel.self) private var model
    var subtitle: String
    @Binding var sensorFilter: String
    @FocusState private var filterFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One namespace for every glass control in the bar, so a control that enters or leaves
    /// grows out of, and back into, its neighbour instead of popping.
    @Namespace private var glass

    /// What decides which glass controls the bar shows.
    private struct Layout: Equatable {
        var range: Bool
        var filter: Bool
        var paused: Bool
    }

    private var showsRange: Bool {
        model.selection.group == .monitor && model.selection != .time && model.selection != .weather
    }

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                title
                    // The title changes with the page; it cuts like the page below it.
                    .animation(nil, value: model.selection)
                Spacer(minLength: 8)
                if showsRange { range.barGlass("range", in: glass, reduceMotion: reduceMotion) }
                if model.selection == .sensors { filter.barGlass("filter", in: glass, reduceMotion: reduceMotion) }
                pauseButton
                BarGroup {
                    BarIconButton(title: String(localized: "Menu Bar"), symbol: "menubar.rectangle",
                                  help: String(localized: "Configure menu-bar instruments")) {
                        AppDelegate.current?.showSettings(.menuBar)
                    }
                }
                .barGlass("menuBar", in: glass, reduceMotion: reduceMotion)
            }
        }
        // The context lives on the container, which survives every change, so removals animate
        // too; it is keyed to the controls only, not to every model change.
        .animation(MotionToken.reveal.animation(reduceMotion: reduceMotion),
                   value: Layout(range: showsRange, filter: model.selection == .sensors, paused: model.isPaused))
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .onChange(of: model.findRequest) { filterFocused = true }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.selection.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .padding(.leading, 6)
    }

    private var range: some View {
        let selection = Binding(get: { model.settings.general.chartRange },
                                set: { value in model.update { $0.general.chartRange = value } })
        // Segments when they fit, a menu when the window is narrow.
        return ViewThatFits(in: .horizontal) {
            RangePicker(selection: selection, compact: true)
            RangePicker(selection: selection, compact: true, asMenu: true)
        }
        .padding(.horizontal, 5)
        .frame(height: Metrics.barControlHeight)
        .glassEffect(.regular, in: .capsule)
    }

    private var filter: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "Filter sensors"), text: $sensorFilter)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($filterFocused)
                .accessibilityIdentifier("sensors.filter")
            if !sensorFilter.isEmpty {
                Button { sensorFilter = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear filter"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Metrics.barControlHeight)
        .frame(minWidth: 130, idealWidth: 200, maxWidth: 240)
        .glassEffect(.regular, in: .capsule)
    }

    /// Resuming is the bar's one main action, so it stands out only while paused.
    @ViewBuilder
    private var pauseButton: some View {
        if model.isPaused {
            Button { model.setPaused(false) } label: {
                Label(String(localized: "Resume"), systemImage: "play.fill")
                    .frame(height: Metrics.barControlHeight - 12)
            }
            .buttonStyle(.glassProminent)
            .help(String(localized: "Resume monitoring"))
            .accessibilityIdentifier("toolbar.pause")
            .barGlass("resume", in: glass, reduceMotion: reduceMotion)
        } else {
            BarGroup {
                BarIconButton(title: String(localized: "Pause"), symbol: "pause.fill",
                              help: String(localized: "Pause all monitoring")) {
                    model.setPaused(true)
                }
                .accessibilityIdentifier("toolbar.pause")
            }
            .barGlass("pause", in: glass, reduceMotion: reduceMotion)
        }
    }
}

private extension View {
    /// Tags a bar control for the container's morph. With Reduce Motion the glass materialises
    /// in place instead of travelling from its neighbour.
    func barGlass(_ id: String, in namespace: Namespace.ID, reduceMotion: Bool) -> some View {
        glassEffectID(id, in: namespace)
            .glassEffectTransition(reduceMotion ? .materialize : .matchedGeometry)
    }
}

/// A Liquid Glass capsule that holds one or more bar buttons.
private struct BarGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 3)
            .frame(height: Metrics.barControlHeight)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// A button inside a `BarGroup`: label color on the glass, a soft wash on hover.
private struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BarButtonBody(label: configuration.label, isPressed: configuration.isPressed)
    }
}

/// Hover state lives in a view, one per button; a `ButtonStyle` has no storage of its own.
private struct BarButtonBody<Label: View>: View {
    var label: Label
    var isPressed: Bool
    @State private var isHovered = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .font(.body.weight(.medium))
            .padding(.horizontal, 8)
            .frame(minWidth: 32, minHeight: Metrics.barControlHeight - 6)
            .foregroundStyle(.primary)
            .background(Color.primary.opacity(isPressed ? InteractionWash.press(contrast) : (isHovered ? InteractionWash.hover(contrast) : 0)), in: Capsule())
            // The hover wash fades; the press wash lands on pointer-down with no delay.
            .animation(MotionToken.hover.animation(reduceMotion: reduceMotion), value: isHovered)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }
}

private struct BarIconButton: View {
    var title: String
    var symbol: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .accessibilityLabel(title)
        }
        .buttonStyle(BarButtonStyle())
        .help(help)
    }
}
