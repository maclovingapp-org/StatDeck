import AppKit
import StatDeckCore
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedID: UUID?

    var body: some View {
        // The list and the inspector share the width; the inspector is the Macloving
        // inset panel, never laid over the list.
        HStack(spacing: InspectorMetrics.gutter) {
            instrumentList
                .frame(width: 260)
            InspectorPanel {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let config = selected {
                            InstrumentInspector(configID: config.id)
                                .id(config.id)
                        } else {
                            DeckStateView(state: .empty(String(localized: "Choose an instrument to configure it.")))
                                .frame(maxWidth: .infinity, minHeight: 240)
                        }
                    }
                    .padding(InspectorMetrics.padding)
                    .frame(maxWidth: 620, alignment: .leading)
                }
            }
            .frame(minWidth: 360, maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .onAppear { if selectedID == nil { selectedID = model.settings.instruments.first?.id } }
    }

    private var selected: InstrumentConfig? {
        model.settings.instruments.first { $0.id == selectedID }
    }

    private var instrumentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: $selectedID) {
                Section {
                    ForEach(model.settings.instruments) { config in
                        HStack(spacing: 10) {
                            Image(systemName: config.kind.symbolName).frame(width: 20).foregroundStyle(config.isEnabled ? Palette.blue : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(title(config)).lineLimit(1)
                                Text(config.isEnabled ? subtitle(config) : String(localized: "Hidden")).font(.subheadline).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.tail)
                            }
                            .layoutPriority(1)
                            Spacer()
                            Toggle(isOn: Binding(get: { config.isEnabled }, set: { value in
                                model.update { s in if let i = s.instruments.firstIndex(where: { $0.id == config.id }) { s.instruments[i].isEnabled = value } }
                            })) { EmptyView() }
                                .toggleStyle(.switch).controlSize(.mini)
                                .accessibilityLabel(String(localized: "Show \(title(config)) in the menu bar"))
                                .accessibilityIdentifier("menubar.toggle.\(config.kind.rawValue)")
                        }
                        .tag(config.id)
                        .accessibilityIdentifier("menubar.item.\(config.kind.rawValue)")
                    }
                    .onMove { from, to in model.update { $0.instruments.move(fromOffsets: from, toOffset: to) } }
                } header: {
                    Text(String(localized: "Drag to reorder (left to right)"))
                }
            }
            .listStyle(.inset)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                // The label sits above the control so neither has to squeeze into the list's width.
                Text(String(localized: "Spacing")).font(.headline)
                Picker(String(localized: "Spacing"), selection: Binding(get: { model.settings.general.menuDensity }, set: { v in model.update { $0.general.menuDensity = v } })) {
                    ForEach(MenuDensity.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(String(localized: "On Macs with a notch, macOS hides items that don't fit. The Combined instrument saves space."))
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
    }

    private func title(_ config: InstrumentConfig) -> String {
        // Name the clock only when there are several Time & Calendar items to tell apart.
        if config.kind == .time, model.settings.instruments.filter({ $0.kind == .time }).count > 1,
           let clock = model.settings.time.clocks.first(where: { $0.id == config.clockID }) {
            return clock.name
        }
        return config.kind.displayName
    }

    private func subtitle(_ config: InstrumentConfig) -> String {
        switch config.kind {
        case .time:
            let icon = (config.calendarStyle ?? .date) == .icon
            let analogue = config.display.mode == .analogue
            switch config.timeContent ?? .both {
            case .time: return analogue ? String(localized: "Analogue clock") : String(localized: "Time")
            case .calendar: return icon ? String(localized: "Calendar icon") : String(localized: "Date")
            case .both:
                if analogue { return icon ? String(localized: "Calendar icon and analogue clock") : String(localized: "Date and analogue clock") }
                return icon ? String(localized: "Calendar icon and time") : String(localized: "Date and time")
            }
        case .cpu where config.display.mode == .bar && config.display.cpuBars == .cores:
            return String(localized: "Bars, every core")
        default:
            return config.display.mode.displayName
        }
    }
}

struct InstrumentInspector: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    var configID: UUID

    private var config: InstrumentConfig? { model.settings.instruments.first { $0.id == configID } }

    private func update(_ change: (inout InstrumentConfig) -> Void) {
        model.update { s in
            if let i = s.instruments.firstIndex(where: { $0.id == configID }) { change(&s.instruments[i]) }
        }
    }

    var body: some View {
        if let config {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Label(config.kind.displayName, systemImage: config.kind.symbolName).font(.title3.weight(.semibold))
                    Spacer()
                    Button(String(localized: "Open Its Page")) { AppDelegate.current?.open(DeckSection.section(for: config.kind)) }
                }
                preview(config)
                if config.kind == .combined {
                    CombinedEditor(configID: configID)
                } else if config.kind == .time {
                    DeckPanel(String(localized: "Menu-bar display")) {
                        TimeDisplayEditor(config: config) { change in update(change) }
                    }
                } else {
                    DeckPanel(config.kind == .power ? String(localized: "On battery") : String(localized: "Menu-bar display")) {
                        DisplayEditor(display: config.display, modes: config.kind.supportedModes, kind: config.kind) { display in update { $0.display = display } }
                    }
                    if config.kind == .power {
                        DeckPanel(String(localized: "While charging")) {
                            Toggle(String(localized: "Use a different layout while charging"), isOn: Binding(get: { config.chargingDisplay != nil },
                                                                                                           set: { on in update { $0.chargingDisplay = on ? StatusDisplay(mode: .icon) : nil } }))
                            if let charging = config.chargingDisplay {
                                DisplayEditor(display: charging, modes: config.kind.supportedModes) { display in update { $0.chargingDisplay = display } }
                            }
                        }
                        DeckPanel(String(localized: "When charged or holding charge")) {
                            Toggle(String(localized: "Use a different layout when charged"), isOn: Binding(get: { config.chargedDisplay != nil },
                                                                                                         set: { on in update { $0.chargedDisplay = on ? StatusDisplay(mode: .icon) : nil } }))
                            if let charged = config.chargedDisplay {
                                DisplayEditor(display: charged, modes: config.kind.supportedModes) { display in update { $0.chargedDisplay = display } }
                            }
                        }
                    }
                }
                DeckPanel(String(localized: "Behaviour")) {
                    VStack(alignment: .leading, spacing: 12) {
                        if config.kind != .time && config.kind != .combined {
                            Picker(String(localized: "Update every"), selection: Binding(get: { config.updateInterval ?? 0 }, set: { v in update { $0.updateInterval = v == 0 ? nil : v } })) {
                                Text(String(localized: "Module default")).tag(0.0)
                                ForEach([1.0, 2, 3, 5, 10, 30, 60], id: \.self) { Text(String(localized: "\(Int($0)) s")).tag($0) }
                            }
                            .fixedSize()
                        }
                        HStack {
                            Text(String(localized: "Keyboard shortcut to open"))
                            Spacer()
                            HotKeyRecorder(hotKey: config.hotKey) { hotKey in update { $0.hotKey = hotKey } }
                        }
                        Text(String(localized: "Shortcuts work in any app. If the instrument is hidden, the shortcut opens its page instead."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if config.kind != .combined {
                    DeckPanel(String(localized: "Expanded menu"), subtitle: String(localized: "Drag to reorder sections; untick to hide them.")) {
                        SectionOrderEditor(configID: configID)
                    }
                }
                if config.kind == .combined || config.kind == .time {
                    DeckPanel(String(localized: "App launcher"), subtitle: String(localized: "Apps you pick appear as buttons at the bottom of the \(config.kind.displayName) menu.")) {
                        LauncherEditor()
                    }
                }
            }
        }
    }

    private func preview(_ config: InstrumentConfig) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "Preview")).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 18) {
                ForEach([NSAppearance.Name.aqua, .darkAqua], id: \.self) { name in
                    let appearance = NSAppearance(named: name)!
                    let _ = model.live.tick
                    if let image = model.statusBar?.previewImage(for: config, appearance: appearance) {
                        Image(nsImage: image)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(name == .aqua ? Color(white: 0.93) : Color(white: 0.16), in: RoundedRectangle(cornerRadius: 6))
                            .environment(\.colorScheme, name == .aqua ? .light : .dark)
                            .accessibilityLabel(String(localized: "Menu-bar preview in \(name == .aqua ? String(localized: "light") : String(localized: "dark")) appearance"))
                    }
                }
            }
            Text(String(localized: "Width is fixed for the widest possible value, so the menu bar doesn't shift as numbers change."))
                .font(.subheadline).foregroundStyle(.tertiary)
        }
    }
}

/// What the Time & Calendar item shows: time, calendar or both, and how the date is drawn.
struct TimeDisplayEditor: View {
    @Environment(AppModel.self) private var model
    var config: InstrumentConfig
    var onChange: ((inout InstrumentConfig) -> Void) -> Void

    private var content: TimeContent { config.timeContent ?? .both }
    private var calendarStyle: CalendarStyle { config.calendarStyle ?? .date }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow {
                Text(String(localized: "Show")).foregroundStyle(.secondary)
                Picker(String(localized: "Show"), selection: Binding(get: { content }, set: { v in onChange { $0.timeContent = v } })) {
                    ForEach(TimeContent.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .accessibilityIdentifier("time.content")
            }
            if content.showsCalendar {
                GridRow {
                    Text(String(localized: "Calendar")).foregroundStyle(.secondary)
                    Picker(String(localized: "Calendar"), selection: Binding(get: { calendarStyle }, set: { v in onChange { $0.calendarStyle = v } })) {
                        ForEach(CalendarStyle.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .accessibilityIdentifier("time.calendarStyle")
                }
            }
            if content.showsTime {
                GridRow {
                    Text(String(localized: "Clock")).foregroundStyle(.secondary)
                    Picker(String(localized: "Clock"), selection: Binding(get: { config.display.mode }, set: { v in onChange { $0.display.mode = v } })) {
                        ForEach(InstrumentKind.time.supportedModes) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .accessibilityIdentifier("display.mode")
                }
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                VStack(alignment: .leading, spacing: 8) {
                    Text(note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(String(localized: "Edit Clock Format…")) { AppDelegate.current?.open(.time) }
                }
            }
        }
    }

    private var note: String {
        switch (content, calendarStyle) {
        case (.both, .date):
            String(localized: "Date and time follow your clock format, set in Time & Astronomy.")
        case (.calendar, .icon):
            String(localized: "A small calendar page with today's date.")
        case (.calendar, .date):
            String(localized: "Today's date, in your region's format.")
        default:
            String(localized: "The time follows your clock's 12- or 24-hour and seconds settings.")
        }
    }
}

struct DisplayEditor: View {
    var display: StatusDisplay
    var modes: [StatusDisplayMode]
    var kind: InstrumentKind? = nil
    var onChange: (StatusDisplay) -> Void

    private func set(_ change: (inout StatusDisplay) -> Void) {
        var copy = display
        change(&copy)
        onChange(copy)
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            GridRow {
                Text(String(localized: "Mode")).foregroundStyle(.secondary)
                Picker(String(localized: "Mode"), selection: Binding(get: { display.mode }, set: { v in set { $0.mode = v } })) {
                    ForEach(modes) { Text($0.displayName).tag($0) }
                }
                .labelsHidden().fixedSize()
                .accessibilityIdentifier("display.mode")
            }
            GridRow {
                Text(String(localized: "Label")).foregroundStyle(.secondary)
                Toggle(String(localized: "Show a short label"), isOn: Binding(get: { display.showLabel }, set: { v in set { $0.showLabel = v } }))
            }
            if kind == .cpu && display.mode == .bar {
                GridRow {
                    Text(String(localized: "Bars")).foregroundStyle(.secondary)
                    Picker(String(localized: "Bars"), selection: Binding(get: { display.cpuBars ?? .clusters }, set: { v in set { $0.cpuBars = v } })) {
                        ForEach(CPUBarGrouping.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help(String(localized: "Core clusters draws one bar per cluster; every core draws one narrow bar per core."))
                    .accessibilityIdentifier("display.cpuBars")
                }
            }
            if [.percentage, .stacked, .dot].contains(display.mode) {
                GridRow {
                    Text(String(localized: "Decimals")).foregroundStyle(.secondary)
                    Picker(String(localized: "Decimals"), selection: Binding(get: { display.decimals }, set: { v in set { $0.decimals = v } })) {
                        Text("0").tag(0); Text("1").tag(1); Text("2").tag(2)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help(String(localized: "Applies to percentage values; rates and temperatures follow Appearance › Units."))
                }
            }
            if [.sparkline, .history].contains(display.mode) {
                GridRow {
                    Text(String(localized: "Graph width")).foregroundStyle(.secondary)
                    Picker(String(localized: "Width"), selection: Binding(get: { display.width }, set: { v in set { $0.width = v } })) {
                        ForEach(StatusWidth.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                GridRow {
                    Text(String(localized: "Scale")).foregroundStyle(.secondary)
                    Picker(String(localized: "Scale"), selection: Binding(get: { display.graphScale }, set: { v in set { $0.graphScale = v } })) {
                        ForEach(GraphScale.allCases) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }
}

struct SectionOrderEditor: View {
    @Environment(AppModel.self) private var model
    var configID: UUID

    var body: some View {
        let sections = model.settings.instruments.first { $0.id == configID }?.sections ?? []
        List {
            ForEach(sections) { section in
                Toggle(MenuSectionCatalog.title(for: section.id), isOn: Binding(get: { section.isVisible }, set: { value in
                    model.update { s in
                        guard let i = s.instruments.firstIndex(where: { $0.id == configID }),
                              let j = s.instruments[i].sections.firstIndex(where: { $0.id == section.id }) else { return }
                        s.instruments[i].sections[j].isVisible = value
                    }
                }))
                .toggleStyle(.checkbox)
            }
            .onMove { from, to in
                model.update { s in
                    if let i = s.instruments.firstIndex(where: { $0.id == configID }) { s.instruments[i].sections.move(fromOffsets: from, toOffset: to) }
                }
            }
        }
        .listStyle(.plain)
        .frame(height: CGFloat(max(1, sections.count)) * 26 + 8)
        .scrollDisabled(true)
    }
}

/// Edits the Combined instrument: which measurements, in what order, and whether each
/// appears in the menu bar, the expanded menu, or both.
struct CombinedEditor: View {
    @Environment(AppModel.self) private var model
    var configID: UUID
    @State private var selectedElement: UUID?

    private var elements: [CombinedElement] { model.settings.instruments.first { $0.id == configID }?.elements ?? [] }

    private func update(_ change: (inout [CombinedElement]) -> Void) {
        model.update { s in if let i = s.instruments.firstIndex(where: { $0.id == configID }) { change(&s.instruments[i].elements) } }
    }

    var body: some View {
        DeckPanel(String(localized: "Combined elements"), subtitle: String(localized: "Drag to reorder. Each element can appear in the menu bar, in the menu, or both."), accessory: {
            Menu {
                ForEach(CombinedMetric.allCases) { metric in
                    Button(metric.displayName) {
                        update { $0.append(CombinedElement(metric: metric, display: StatusDisplay(mode: metric.supportedModes.first ?? .text, showLabel: true))) }
                    }
                }
            } label: { Label(String(localized: "Add Element"), systemImage: "plus") }
                .fixedSize()
                .disabled(elements.count >= 12)
                .accessibilityIdentifier("combined.add")
        }) {
            VStack(alignment: .leading, spacing: 12) {
                if elements.isEmpty {
                    Text(String(localized: "Add measurements to build one compact instrument.")).foregroundStyle(.secondary)
                }
                List(selection: $selectedElement) {
                    ForEach(elements) { element in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                            Text(element.metric.displayName)
                            Spacer()
                            Toggle(String(localized: "Menu bar"), isOn: binding(element.id, \.showInMenuBar)).toggleStyle(.checkbox)
                            Toggle(String(localized: "Menu"), isOn: binding(element.id, \.showInMenu)).toggleStyle(.checkbox)
                            Button(role: .destructive) { update { $0.removeAll { $0.id == element.id } } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(String(localized: "Remove \(element.metric.displayName)"))
                        }
                        .tag(element.id)
                        .accessibilityIdentifier("combined.element.\(element.metric.rawValue)")
                    }
                    .onMove { from, to in update { $0.move(fromOffsets: from, toOffset: to) } }
                }
                .listStyle(.bordered)
                .frame(height: CGFloat(max(2, elements.count)) * 30 + 12)
                if let id = selectedElement, let element = elements.first(where: { $0.id == id }) {
                    Text(String(localized: "“\(element.metric.displayName)” display")).font(.body.weight(.semibold))
                    DisplayEditor(display: element.display, modes: element.metric.supportedModes) { display in
                        update { list in if let i = list.firstIndex(where: { $0.id == id }) { list[i].display = display } }
                    }
                } else {
                    Text(String(localized: "Select an element to change how it's drawn.")).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func binding(_ id: UUID, _ keyPath: WritableKeyPath<CombinedElement, Bool>) -> Binding<Bool> {
        Binding(get: { elements.first { $0.id == id }?[keyPath: keyPath] ?? false },
                set: { value in update { list in if let i = list.firstIndex(where: { $0.id == id }) { list[i][keyPath: keyPath] = value } } })
    }
}

/// Records a global shortcut. Requires ⌘, ⌥ or ⌃ so plain typing is never captured.
struct HotKeyRecorder: View {
    var hotKey: HotKey?
    var onChange: (HotKey?) -> Void
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? String(localized: "Type shortcut…") : (hotKey?.display ?? String(localized: "Record Shortcut")))
                    .font(.body)
                    .frame(minWidth: 110)
            }
            .buttonStyle(.bordered)
            .tint(recording ? Palette.accent : nil)
            .accessibilityHint(String(localized: "Press, then type a key combination that includes Command, Option or Control."))
            if hotKey != nil {
                Button { onChange(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(localized: "Clear shortcut"))
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }   // Escape cancels
            if let key = HotKeyCenter.hotKey(from: event) {
                onChange(key)
                stop()
                return nil
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

struct LauncherEditor: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.settings.launchers) { launcher in
                HStack {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: launcher.bundleIdentifier) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
                    }
                    Text(launcher.name)
                    Spacer()
                    Button { model.update { $0.launchers.removeAll { $0.id == launcher.id } } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(String(localized: "Remove \(launcher.name)"))
                }
            }
            Button(String(localized: "Add App…")) { choose() }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        model.update { settings in
            for url in panel.urls {
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !settings.launchers.contains(where: { $0.bundleIdentifier == id }) else { continue }
                let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
                settings.launchers.append(AppLauncher(name: name, bundleIdentifier: id))
            }
        }
    }
}
