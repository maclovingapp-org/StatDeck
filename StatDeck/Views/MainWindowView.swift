import StatDeckCore
import SwiftUI

/// Drops the whole window content when the window closes. SwiftUI keeps a closed `Window`
/// scene's window and view tree alive, about 45 MB with charts and backing stores, for an
/// app that mostly lives in the menu bar. Selection and settings live in the model, so
/// reopening rebuilds the same page.
struct MainWindowRoot: View {
    @State private var isOpen = true

    var body: some View {
        Group {
            if isOpen { MainWindowView() } else { Color.clear }
        }
        .onAppear { isOpen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let window = note.object as? NSWindow, window.identifier?.rawValue.hasPrefix(WindowID.main) == true else { return }
            isOpen = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window.identifier?.rawValue.hasPrefix(WindowID.main) == true else { return }
            isOpen = true
        }
    }
}

/// The main window: the sidebar on the window's translucent material, beside one rounded
/// container that holds the section and its top bar. Drawn directly (no split view or system
/// toolbar) because both would pin the bar to the window's edge and give the sidebar its own
/// surface and divider.
struct MainWindowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var sensorFilter = ""

    var body: some View {
        @Bindable var model = model
        let shape = RoundedRectangle(cornerRadius: Metrics.containerRadius, style: .continuous)
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: Metrics.sidebarWidth)
            VStack(spacing: 0) {
                DeckTopBar(subtitle: subtitle, sensorFilter: $sensorFilter)
                SectionHost(section: model.selection, sensorFilter: $sensorFilter)
                    .id(model.selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Palette.card, in: shape)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.02), radius: 5, y: 1)
            .padding([.top, .trailing, .bottom], Metrics.containerMargin)
        }
        .ignoresSafeArea()
        // Everything outside the container is translucent.
        .containerBackground(for: .window) { WindowMaterial() }
        .onChange(of: model.selection) { sensorFilter = "" }
        // Reset All Data sends people back through the welcome.
        .onChange(of: model.showOnboarding) { _, show in
            if show { AppDelegate.current?.showOnboarding() }
        }
        .sheet(isPresented: $model.pendingNotificationExplanation) {
            NotificationExplanationSheet()
                .environment(model)
        }
        .onAppear {
            AppDelegate.current?.openWindowAction = openWindow
            model.setWindowVisible(true)
        }
        .onDisappear { model.setWindowVisible(false) }
        // Fast, detailed sampling only while the window can actually be seen: not when it's
        // minimised, fully covered, on another Space or hidden with the app.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window = note.object as? NSWindow, window.identifier?.rawValue.hasPrefix(WindowID.main) == true else { return }
            model.setWindowVisible(window.isVisible && window.occlusionState.contains(.visible))
        }
        .alert(String(localized: "StatDeck couldn't complete that"), isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) {
            Button(String(localized: "OK"), role: .cancel) { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }

    private var subtitle: String {
        if model.isPaused { return String(localized: "Monitoring paused") }
        switch model.selection {
        case .overview: return model.headline
        default: return ""
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            // The main window holds the live monitors; configuration lives in Settings.
            VStack(alignment: .leading, spacing: 2) {
                CompactSidebarHeading(title: DeckSection.Group.monitor.title, isFirst: true)
                ForEach(DeckSection.Group.monitor.sections) { section in
                    CompactSidebarRow(title: section.title, symbol: section.symbolName,
                                      isSelected: model.selection == section) {
                        model.selection = section
                    }
                    .accessibilityIdentifier("sidebar.\(section.rawValue)")
                }
            }
            .padding(.horizontal, SidebarMetrics.outerInset)
            .padding(.top, Metrics.trafficLightsInset)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.never)
        // Rows are buttons, not a list, so the arrow keys are handled here.
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .defaultFocus($focused, true)
        .onMoveCommand(perform: move)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Resume is glass: it materialises in place when monitoring pauses, in step with
            // the top bar's Resume button.
            GlassEffectContainer {
                VStack(spacing: 8) {
                    if model.isPaused {
                        Button {
                            model.setPaused(false)
                        } label: {
                            Label(String(localized: "Resume Monitoring"), systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .accessibilityIdentifier("sidebar.resume")
                        .glassEffectTransition(.materialize)
                    }
                    VStack(spacing: 2) {
                        CompactSidebarRow(title: String(localized: "Rules"), symbol: DeckSection.rules.symbolName,
                                          isSelected: false, badge: rulesBadge) {
                            AppDelegate.current?.showSettings(.rules)
                        }
                        .help(String(localized: "Open Rules in Settings"))
                        .accessibilityIdentifier("sidebar.rules")
                        CompactSidebarRow(title: String(localized: "Settings"), symbol: "gearshape",
                                          isSelected: false, badge: settingsBadge) {
                            AppDelegate.current?.showSettings(nil)
                        }
                        .help(String(localized: "Open Settings (⌘,)"))
                        .accessibilityIdentifier("sidebar.settings")
                    }
                }
            }
            .padding(SidebarMetrics.outerInset)
            .animation(MotionToken.reveal.animation(reduceMotion: reduceMotion), value: model.isPaused)
        }
    }

    private var rulesBadge: CompactSidebarRow.Badge? {
        model.activeRuleCount > 0 ? .count(model.activeRuleCount) : nil
    }

    private var settingsBadge: CompactSidebarRow.Badge? {
        model.permissionStates.values.contains(.denied) ? .attention : nil
    }

    private func move(_ direction: MoveCommandDirection) {
        let sections = DeckSection.Group.monitor.sections
        guard let index = sections.firstIndex(of: model.selection) else { return }
        switch direction {
        case .up where index > 0: model.selection = sections[index - 1]
        case .down where index < sections.count - 1: model.selection = sections[index + 1]
        default: break
        }
    }

}

extension DeckSection {
    var group: Group { Group.allCases.first { $0.sections.contains(self) } ?? .monitor }
}

/// Routes a sidebar selection to its detail view.
struct SectionHost: View {
    var section: DeckSection
    @Binding var sensorFilter: String

    var body: some View {
        switch section {
        case .overview: OverviewView()
        case .compute: ComputeView()
        case .memory: MemoryView()
        case .disks: DisksView()
        case .network: NetworkView()
        case .sensors: SensorsView(search: $sensorFilter)
        case .power: PowerView()
        case .weather: WeatherView()
        case .time: TimeAstronomyView()
        case .rules: RulesView()
        case .menuBar: MenuBarSettingsView()
        case .appearance: AppearanceView()
        case .general: GeneralSettingsView()
        case .privacy: PrivacyView()
        case .updates: UpdatesView()
        case .about: AboutView()
        }
    }
}

/// Where a page is shown: the main window's wide container, or the Settings window's
/// content pane, which keeps a readable form width under its own title.
enum DeckSurface { case main, settings }

extension EnvironmentValues {
    @Entry var deckSurface: DeckSurface = .main
    /// A `DeckPanel` title that Settings search asked to reveal.
    @Entry var deckScrollTarget: String?
}

/// Scroll container shared by detail pages: consistent margins.
struct DetailScroll<Content: View>: View {
    @Environment(\.deckSurface) private var surface
    @Environment(\.deckScrollTarget) private var target
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder var content: () -> Content

    var body: some View {
        let settings = surface == .settings
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: settings ? 18 : 22) {
                    content()
                }
                .padding(.horizontal, settings ? 20 : 24)
                .padding(.top, settings ? 4 : 18)
                .padding(.bottom, 18)
                .frame(maxWidth: settings ? 640 : 1100, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: settings ? .leading : .center)
            }
            .onAppear { reveal(proxy) }
            .onChange(of: target) { reveal(proxy) }
        }
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        guard let target else { return }
        // After layout, so the panel exists.
        // With Reduce Motion the page jumps straight to the panel.
        let animation = MotionToken.scroll.animation(reduceMotion: reduceMotion)
        DispatchQueue.main.async { withAnimation(animation) { proxy.scrollTo(target, anchor: .top) } }
    }
}
