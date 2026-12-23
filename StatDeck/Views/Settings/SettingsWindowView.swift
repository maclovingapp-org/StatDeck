import AppKit
import StatDeckCore
import SwiftUI

/// The Settings window: a persistent category list with search on the window's sidebar
/// material, and the selected page under a compact leading title. It is not wrapped in the
/// main window's container card; Settings keeps its own native window.
struct SettingsWindowView: View {
    @Environment(AppModel.self) private var model
    @State private var query: String
    @State private var scrollTarget: String?
    @FocusState private var searchFocused: Bool

    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
    }

    static let categories: [(group: String, sections: [DeckSection])] = [
        (String(localized: "Configure"), [.general, .appearance, .menuBar, .rules]),
        (String(localized: "StatDeck"), [.privacy, .updates, .about]),
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: SettingsMetrics.sidebarWidth)
                .background(WindowMaterial())
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()
        // The widest page (Menu Bar: list 260 + gutter 12 + inspector 360 + margins 40) plus the
        // 214 pt sidebar sets the minimum width.
        .frame(minWidth: SettingsMetrics.minimumWidth, minHeight: 540)
        .onChange(of: model.settingsSelection) { scrollTarget = model.settingsScrollTarget }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSearchField(text: $query, focus: $searchFocused) { choose(results.first) }
                .padding(.horizontal, SidebarMetrics.outerInset)
                .padding(.top, SettingsMetrics.trafficLightsClearance)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty {
                        ForEach(Array(Self.categories.enumerated()), id: \.offset) { index, group in
                            CompactSidebarHeading(title: group.group, isFirst: index == 0)
                            ForEach(group.sections) { section in
                                CompactSidebarRow(title: section.settingsTitle, symbol: section.symbolName,
                                                  isSelected: model.settingsSelection == section,
                                                  badge: badge(for: section)) {
                                    select(section, target: nil)
                                }
                                .accessibilityIdentifier("settings.category.\(section.rawValue)")
                            }
                        }
                    } else if results.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "No Results"))
                                .font(.headline)
                            Text(String(localized: "No setting matches “\(query)”. Try a shorter word."))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, SidebarMetrics.rowInnerInset)
                        .padding(.top, 6)
                        .accessibilityIdentifier("settings.search.empty")
                    } else {
                        CompactSidebarHeading(title: String(localized: "Results"), isFirst: true)
                        ForEach(results) { result in
                            CompactSidebarRow(title: result.label, symbol: result.section.symbolName,
                                              isSelected: false, detail: result.section.settingsTitle) {
                                choose(result)
                            }
                        }
                    }
                }
                .padding(.horizontal, SidebarMetrics.outerInset)
                .padding(.bottom, SidebarMetrics.outerInset)
            }
            .scrollIndicators(.automatic)
        }
        .onMoveCommand(perform: move)
    }

    private var results: [SettingsSearchEntry] { SettingsSearchEntry.matches(query) }

    private func badge(for section: DeckSection) -> CompactSidebarRow.Badge? {
        switch section {
        case .rules: model.activeRuleCount > 0 ? .count(model.activeRuleCount) : nil
        case .privacy: model.permissionStates.values.contains(.denied) ? .attention : nil
        default: nil
        }
    }

    private func choose(_ result: SettingsSearchEntry?) {
        guard let result else { return }
        select(result.section, target: result.panel)
    }

    private func select(_ section: DeckSection, target: String?) {
        model.settingsScrollTarget = target
        if model.settingsSelection == section { scrollTarget = target } else { model.settingsSelection = section }
    }

    private func move(_ direction: MoveCommandDirection) {
        guard query.isEmpty, !searchFocused else { return }
        let sections = Self.categories.flatMap(\.sections)
        guard let index = sections.firstIndex(of: model.settingsSelection) else { return }
        switch direction {
        case .up where index > 0: select(sections[index - 1], target: nil)
        case .down where index < sections.count - 1: select(sections[index + 1], target: nil)
        default: break
        }
    }

    // MARK: Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.settingsSelection.settingsTitle)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("settings.title")
                .padding(.horizontal, 20)
                .padding(.top, SettingsMetrics.titleTop)
                .padding(.bottom, 10)
            SectionHost(section: model.settingsSelection, sensorFilter: .constant(""))
                .id(model.settingsSelection)
                .environment(\.deckSurface, .settings)
                .environment(\.deckScrollTarget, scrollTarget)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { scrollTarget = model.settingsScrollTarget }
    }
}

enum SettingsMetrics {
    static let sidebarWidth: CGFloat = 214
    /// Search starts below the traffic lights.
    static let trafficLightsClearance: CGFloat = 44
    /// The page title sits on the traffic lights' line, so there is no blank band above it.
    static let titleTop: CGFloat = 12
    static let searchHeight: CGFloat = 28
    static let minimumWidth: CGFloat = 900
}

extension DeckSection {
    static let settingsSections: Set<DeckSection> = [.rules, .menuBar, .appearance, .general, .privacy, .updates, .about]
    var isSettings: Bool { Self.settingsSections.contains(self) }

    /// The category name in Settings; the main window's names stay as they are.
    var settingsTitle: String {
        switch self {
        case .privacy: String(localized: "Privacy")
        case .about: String(localized: "About")
        default: title
        }
    }
}

/// The search field above the category list: a rounded field in the sidebar's quiet fill,
/// with a clear button, Return to open the first result and Escape to clear.
private struct SettingsSearchField: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "Search"), text: $text)
                .textFieldStyle(.plain)
                .focused(focus)
                .onSubmit(onSubmit)
                .onExitCommand { text = "" }
                .accessibilityLabel(String(localized: "Search settings"))
                .accessibilityIdentifier("settings.search")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Clear search"))
                .accessibilityLabel(String(localized: "Clear search"))
            }
        }
        .font(.body)
        .padding(.horizontal, 8)
        .frame(height: SettingsMetrics.searchHeight)
        .background(Color(nsColor: .quaternaryLabelColor).opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// One searchable setting: where it lives and the words people might type for it.
struct SettingsSearchEntry: Identifiable {
    let section: DeckSection
    /// The `DeckPanel` to scroll to, if the setting has one.
    let panel: String?
    let label: String
    let keywords: [String]
    var id: String { "\(section.rawValue).\(label)" }

    static func matches(_ query: String) -> [SettingsSearchEntry] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return all.filter { entry in
            let haystack = ([entry.label, entry.section.settingsTitle] + entry.keywords).joined(separator: " ").lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    private static func e(_ section: DeckSection, _ panel: String?, _ label: String, _ keywords: [String] = []) -> SettingsSearchEntry {
        SettingsSearchEntry(section: section, panel: panel, label: label, keywords: keywords)
    }

    /// Panel titles must match the `DeckPanel` titles on each page.
    static let all: [SettingsSearchEntry] = [
        e(.general, String(localized: "Startup and presence"), String(localized: "Open at login"), ["launch", "startup", "login item"]),
        e(.general, String(localized: "Startup and presence"), String(localized: "Show in the Dock"), ["dock", "icon", "menu bar only"]),
        e(.general, String(localized: "Monitoring"), String(localized: "Pause monitoring"), ["pause", "resume", "stop"]),
        e(.general, String(localized: "Monitoring"), String(localized: "Low Power Mode sampling"), ["battery", "energy", "interval"]),
        e(.general, String(localized: "Monitoring"), String(localized: "Monitored areas"), ["cpu", "gpu", "network", "sensors", "modules", "turn off"]),
        e(.general, String(localized: "History and data"), String(localized: "History and data"), ["clear", "history", "reset", "delete", "cache"]),
        e(.general, String(localized: "Settings file"), String(localized: "Export or import settings"), ["export", "import", "backup", "restore defaults"]),
        e(.appearance, String(localized: "Theme"), String(localized: "Light or dark appearance"), ["theme", "dark", "light", "mode"]),
        e(.appearance, String(localized: "Units and precision"), String(localized: "Units and precision"), ["temperature", "celsius", "fahrenheit", "bytes", "bits", "decimals"]),
        e(.appearance, String(localized: "Charts"), String(localized: "Chart range"), ["chart", "range", "timeline", "graph"]),
        e(.appearance, String(localized: "Accessibility"), String(localized: "Accessibility"), ["contrast", "motion", "transparency"]),
        e(.menuBar, nil, String(localized: "Menu-bar instruments"), ["status", "instrument", "show", "hide", "reorder"]),
        e(.menuBar, nil, String(localized: "Display style"), ["ring", "bars", "sparkline", "graph", "text", "icon", "width"]),
        e(.menuBar, nil, String(localized: "Menu-bar spacing"), ["density", "compact", "notch"]),
        e(.rules, String(localized: "Rules"), String(localized: "Rules and alerts"), ["alert", "notification", "threshold", "rule"]),
        e(.rules, String(localized: "Rule history"), String(localized: "Rule history"), ["fired", "log"]),
        e(.privacy, String(localized: "Your privacy"), String(localized: "Permissions"), ["location", "calendar", "bluetooth", "notifications", "access"]),
        e(.privacy, String(localized: "Access StatDeck never requests"), String(localized: "Access StatDeck never requests"), ["accessibility", "screen recording", "full disk"]),
        e(.updates, String(localized: "Automatic updates"), String(localized: "Automatic updates"), ["update", "beta", "sparkle", "check"]),
        e(.updates, String(localized: "What's new"), String(localized: "What's new"), ["changelog", "release notes", "version"]),
        e(.about, String(localized: "Diagnostics"), String(localized: "Diagnostics report"), ["report", "debug", "copy", "redact"]),
        e(.about, String(localized: "StatDeck's own footprint"), String(localized: "StatDeck's own footprint"), ["memory", "energy", "cpu", "efficiency"]),
        e(.about, String(localized: "Acknowledgements"), String(localized: "Acknowledgements"), ["licenses", "open source", "credits"]),
    ]
}
