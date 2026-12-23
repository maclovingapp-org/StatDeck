import AppKit
import MaclovingKit
import StatDeckCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Appearance

struct AppearanceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        DetailScroll {
            DeckPanel(String(localized: "Theme")) {
                VStack(alignment: .leading, spacing: 14) {
                    Picker(String(localized: "Appearance"), selection: Binding(get: { model.settings.general.appearance }, set: { v in model.update { $0.general.appearance = v } })) {
                        ForEach(AppearanceMode.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented).fixedSize()
                    .accessibilityIdentifier("appearance.mode")
                    Text(String(localized: "Menu-bar instruments are always monochrome so they sit quietly alongside the system's own items. Colour is used inside menus and this window, where it carries meaning."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            DeckPanel(String(localized: "Semantic palette"), subtitle: String(localized: "Colour is always paired with a label, symbol or line style.")) {
                VStack(alignment: .leading, spacing: 8) {
                    swatch(Palette.accent, String(localized: "Accent colour"), String(localized: "Normal activity, in the colour you chose in System Settings"))
                    swatch(Palette.blue, String(localized: "Blue"), String(localized: "Download and read"))
                    swatch(Palette.orange, String(localized: "Orange"), String(localized: "Upload and write (dashed lines), and elevated states worth attention"))
                    swatch(Palette.green, String(localized: "Green"), String(localized: "Healthy and efficient states"))
                    swatch(Palette.red, String(localized: "Red"), String(localized: "Genuine warnings only"))
                    swatch(Palette.purple, String(localized: "Purple"), String(localized: "GPU and combined compute"))
                }
            }
            DeckPanel(String(localized: "Units and precision")) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text(String(localized: "Temperature")).foregroundStyle(.secondary)
                        Picker(String(localized: "Temperature"), selection: Binding(get: { model.settings.units.temperature }, set: { v in model.update { $0.units.temperature = v } })) {
                            ForEach(TemperatureUnit.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    GridRow {
                        Text(String(localized: "Storage sizes")).foregroundStyle(.secondary)
                        Picker(String(localized: "Storage"), selection: Binding(get: { model.settings.units.storage }, set: { v in model.update { $0.units.storage = v } })) {
                            ForEach(StorageStandard.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    GridRow {
                        Text(String(localized: "Network rates")).foregroundStyle(.secondary)
                        Picker(String(localized: "Network"), selection: Binding(get: { model.settings.units.networkRate }, set: { v in model.update { $0.units.networkRate = v } })) {
                            ForEach(NetworkRateUnit.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    GridRow {
                        Text(String(localized: "Percentage decimals")).foregroundStyle(.secondary)
                        Picker(String(localized: "Percent"), selection: Binding(get: { model.settings.units.percentDecimals }, set: { v in model.update { $0.units.percentDecimals = v } })) {
                            Text("0").tag(0); Text("1").tag(1); Text("2").tag(2)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    GridRow {
                        Text(String(localized: "Rate decimals")).foregroundStyle(.secondary)
                        Picker(String(localized: "Rate"), selection: Binding(get: { model.settings.units.rateDecimals }, set: { v in model.update { $0.units.rateDecimals = v } })) {
                            Text("0").tag(0); Text("1").tag(1); Text("2").tag(2)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
            }
            DeckPanel(String(localized: "Charts")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(String(localized: "Default range")).foregroundStyle(.secondary)
                        RangePicker(selection: Binding(get: { model.settings.general.chartRange }, set: { v in model.update { $0.general.chartRange = v } }))
                    }
                    Text(String(localized: "Hover a chart, or focus it and use the arrow keys, to read exact values."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            DeckPanel(String(localized: "Accessibility"), subtitle: String(localized: "StatDeck follows these System Settings › Accessibility › Display options automatically.")) {
                VStack(alignment: .leading, spacing: 6) {
                    status(String(localized: "Increase contrast"), contrast == .increased, String(localized: "Stronger chart lines, borders and high-contrast colours."))
                    status(String(localized: "Reduce transparency"), reduceTransparency, String(localized: "Glass controls become solid."))
                    status(String(localized: "Reduce motion"), reduceMotion, String(localized: "Gauges and popovers stop animating."))
                    status(String(localized: "Differentiate without colour"), differentiate, String(localized: "Patterns and shapes mark warnings and categories."))
                    Button(String(localized: "Open Accessibility Settings…")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Display")!)
                    }
                    .buttonStyle(.link)
                }
            }
        }
    }

    private func swatch(_ color: Color, _ name: String, _ meaning: String) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 26, height: 14)
            Text(name).frame(width: 110, alignment: .leading)
            Text(meaning).foregroundStyle(.secondary)
        }
        .font(.body)
        .accessibilityElement(children: .combine)
    }

    private func status(_ title: String, _ on: Bool, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Palette.green : .secondary)
            Text(title).frame(width: 220, alignment: .leading)
            Text(on ? detail : String(localized: "Off")).foregroundStyle(.secondary).font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var importPreview: SettingsImportPreview?
    @State private var importError: String?
    @State private var confirmReset = false
    @State private var confirmClearHistory = false
    @State private var confirmDefaults = false

    var body: some View {
        DetailScroll {
            DeckPanel(String(localized: "Startup and presence")) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(String(localized: "Open StatDeck at login"), isOn: Binding(get: { model.settings.general.launchAtLogin }, set: { v in model.update { $0.general.launchAtLogin = v } }))
                        .accessibilityIdentifier("general.launchAtLogin")
                    if model.permissionStates[.loginItem] == .denied {
                        AvailabilityNote(availability: .restricted(String(localized: "macOS is waiting for you to approve StatDeck in System Settings › General › Login Items & Extensions.")))
                    }
                    Toggle(String(localized: "Show StatDeck in the Dock"), isOn: Binding(get: { model.settings.general.showInDock }, set: { v in model.update { $0.general.showInDock = v } }))
                    Text(String(localized: "When off, StatDeck appears in the Dock only while this window is open. Reopen it from any instrument's menu."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            DeckPanel(String(localized: "Monitoring")) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(String(localized: "Pause all monitoring"), isOn: Binding(get: { model.isPaused }, set: { model.setPaused($0) }))
                    Toggle(String(localized: "Sample less often in Low Power Mode"), isOn: Binding(get: { model.settings.general.reduceSamplingInLowPowerMode },
                                                                                               set: { v in model.update { $0.general.reduceSamplingInLowPowerMode = v } }))
                    Divider()
                    Text(String(localized: "Modules")).font(.body.weight(.semibold))
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                        GridRow {
                            Text(String(localized: "Module")).font(.subheadline).foregroundStyle(.secondary)
                            Text(String(localized: "On")).font(.subheadline).foregroundStyle(.secondary)
                            Text(String(localized: "Background interval")).font(.subheadline).foregroundStyle(.secondary)
                            Text(String(localized: "While visible")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(MetricDomain.allCases) { domain in
                            GridRow {
                                Text(domain.displayName)
                                Toggle(domain.displayName, isOn: Binding(get: { model.settings.modules[domain]?.enabled ?? false },
                                                                         set: { v in model.update { $0.modules[domain, default: ModuleSettings(enabled: v, interval: domain.defaultInterval)].enabled = v } }))
                                    .labelsHidden()
                                    .disabled(domain.isOptIn)
                                    .help(domain.isOptIn ? String(localized: "Turned on from its own section, where StatDeck explains what it sends or accesses.") : "")
                                ModuleIntervalMenu(domain: domain)
                                Text(interval(domain.visibleInterval)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            DeckPanel(String(localized: "History and data"), subtitle: String(localized: "Recent history is kept at 10-second resolution for 12 hours, 2-minute resolution for 3 days and 15-minute resolution for 28 days, then deleted.")) {
                VStack(alignment: .leading, spacing: 10) {
                    if let stats = model.historyStatistics {
                        HStack(spacing: 20) {
                            DetailRow(label: String(localized: "Database size"), value: DeckFormat.bytes(stats.fileSizeBytes))
                            DetailRow(label: String(localized: "Series"), value: "\(stats.seriesCount)")
                            DetailRow(label: String(localized: "Rows"), value: stats.rowCount.formatted())
                        }
                        if let oldest = stats.oldestSample {
                            Text(String(localized: "Oldest sample: \(oldest.formatted(date: .abbreviated, time: .shortened))")).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Text(String(localized: "History is stored only on this Mac, excluded from Time Machine, and never includes per-process records."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    HStack {
                        Button(String(localized: "Clear Metric History…")) { confirmClearHistory = true }
                        Button(String(localized: "Clear Cached Weather")) { Task { await model.clearWeatherCache() } }
                        Button(String(localized: "Clear Rule History")) { Task { await model.clearRuleHistory() } }
                    }
                    HStack {
                        Button(String(localized: "Reset All StatDeck Data…"), role: .destructive) { confirmReset = true }
                            .accessibilityIdentifier("general.resetAll")
                    }
                }
            }
            .task { await model.refreshHistoryStatistics() }
            DeckPanel(String(localized: "Settings file")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button(String(localized: "Export Settings…")) { exportSettings() }
                            .accessibilityIdentifier("general.export")
                        Button(String(localized: "Import Settings…")) { importSettings() }
                            .accessibilityIdentifier("general.import")
                        Button(String(localized: "Restore Defaults…")) { confirmDefaults = true }
                    }
                    Text(String(localized: "Exports contain your preferences, rules, places and world clocks. Imports are checked and previewed before anything changes."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let importError { Text(importError).font(.subheadline).foregroundStyle(Palette.red) }
                    if model.settingsRecoveredFromBackup {
                        AvailabilityNote(availability: .unavailable(String(localized: "Your settings file was damaged, so StatDeck restored the previous good copy.")))
                    }
                }
            }
        }
        .sheet(item: Binding(get: { importPreview.map { PreviewBox(preview: $0) } }, set: { importPreview = $0?.preview })) { box in
            ImportPreviewSheet(preview: box.preview) { apply in
                if apply { model.applyImport(box.preview) }
                importPreview = nil
            }
        }
        .confirmationDialog(String(localized: "Reset all StatDeck data?"), isPresented: $confirmReset) {
            Button(String(localized: "Reset Everything"), role: .destructive) { Task { await model.resetAllData() } }
        } message: {
            Text(String(localized: "This deletes metric history, rule history, cached weather and all settings, then shows the welcome guide. It can't be undone."))
        }
        .confirmationDialog(String(localized: "Clear metric history?"), isPresented: $confirmClearHistory) {
            Button(String(localized: "Clear History"), role: .destructive) { Task { await model.clearHistory() } }
        } message: {
            Text(String(localized: "Charts will start empty. Settings and rules are kept."))
        }
        .confirmationDialog(String(localized: "Restore default settings?"), isPresented: $confirmDefaults) {
            Button(String(localized: "Restore Defaults, Keep Rules")) { model.restoreDefaults(keepingRules: true) }
            Button(String(localized: "Restore Everything to Defaults"), role: .destructive) { model.restoreDefaults(keepingRules: false) }
        } message: {
            Text(String(localized: "Menu-bar instruments, units and sampling go back to the \(model.settings.startingLayout.displayName) layout. Weather places are kept."))
        }
    }

    struct PreviewBox: Identifiable { let id = UUID(); let preview: SettingsImportPreview }

    private func interval(_ seconds: Double) -> String {
        seconds < 60 ? String(localized: "\(Int(seconds)) s") : String(localized: "\(Int(seconds / 60)) min")
    }

    /// UI tests pass -StatDeckUITestSettingsFile because system save/open panels run in a
    /// separate process that XCUITest cannot drive reliably.
    private var testFileURL: URL? {
        LaunchOptions.uiTestSettingsFile.map { URL(fileURLWithPath: $0) }
    }

    private func exportSettings() {
        if let url = testFileURL {
            do { try model.exportSettings().write(to: url, options: .atomic) } catch { model.lastError = error.localizedDescription }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "StatDeck Settings \(Date().formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.exportSettings().write(to: url, options: .atomic)
        } catch {
            model.lastError = error.localizedDescription
        }
    }

    private func importSettings() {
        let url: URL
        if let testURL = testFileURL {
            url = testURL
        } else {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.json]
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            url = chosen
        }
        do {
            let data = try Data(contentsOf: url)
            importPreview = try SettingsCodec.preview(data, comparedTo: model.settings)
            importError = nil
        } catch let error as SettingsImportError {
            importError = error.message
        } catch {
            importError = error.localizedDescription
        }
    }
}

struct ImportPreviewSheet: View {
    var preview: SettingsImportPreview
    var completion: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "Import these settings?")).font(.title3.weight(.semibold))
            Text(String(localized: "Exported by StatDeck \(preview.appVersion). These changes will be applied:")).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(preview.changes, id: \.self) { Label($0, systemImage: "arrow.right.circle") }
            }
            if !preview.repairs.isEmpty {
                Text(String(localized: "Some values were out of range and were corrected:")).font(.body.weight(.semibold))
                ForEach(preview.repairs, id: \.self) { Text("• \($0)").font(.subheadline).foregroundStyle(.secondary) }
            }
            HStack {
                Spacer()
                Button(String(localized: "Cancel")) { completion(false) }.keyboardShortcut(.cancelAction)
                Button(String(localized: "Import")) { completion(true) }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                    .accessibilityIdentifier("import.confirm")
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}

// MARK: - Permissions & Privacy

struct PrivacyView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        DetailScroll {
            Text(String(localized: "StatDeck asks for nothing at launch. Each permission below is requested only when you turn on the feature that needs it, and every feature keeps working as far as it can without it."))
                .foregroundStyle(.secondary)
            ForEach(PermissionKind.allCases) { kind in
                PermissionRow(kind: kind, state: model.permissionStates[kind] ?? .notRequested)
            }
            DeckPanel(String(localized: "Your privacy")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "StatDeck has no accounts, advertising, analytics, telemetry or cloud sync. Measurements, history, settings and rule history stay on this Mac."))
                    Text(String(localized: "Network requests StatDeck can make — only after you turn the feature on:")).fontWeight(.semibold)
                    bullet(String(localized: "Weather: api.open-meteo.com receives the latitude and longitude of places you add."))
                    bullet(String(localized: "Place search: geocoding-api.open-meteo.com receives the text you type."))
                    bullet(String(localized: "U.S. weather alerts: api.weather.gov receives the coordinates of U.S. places."))
                    bullet(String(localized: "Public IP: api.ipify.org and api6.ipify.org receive a plain HTTPS request."))
                    bullet(String(localized: "Latency: hosts you add receive ICMP echo packets."))
                    Text(String(localized: "Addresses, Wi-Fi names, process names, places and calendar titles are treated as private and are redacted from diagnostics exports by default. Diagnostics are never sent automatically."))
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            DeckPanel(String(localized: "Access StatDeck never requests")) {
                Text(String(localized: "Accessibility, Screen Recording, Microphone, Camera, Contacts, Automation, Input Monitoring and Full Disk Access. Global shortcuts use the Carbon hotkey API, which needs none of these."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) { Text("•"); Text(text) }.font(.body)
    }
}

struct PermissionRow: View {
    @Environment(AppModel.self) private var model
    var kind: PermissionKind
    var state: PermissionState
    @State private var showSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: kind.symbolName).frame(width: 22).foregroundStyle(Palette.blue)
                Text(kind.displayName).font(.headline)
                Spacer()
                Label(state.displayName, systemImage: symbol).foregroundStyle(color).font(.body)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.displayName)
                    .accessibilityIdentifier("permission.\(kind.rawValue).state")
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                row(String(localized: "Enables"), kind.feature)
                row(String(localized: "Why"), kind.reason)
                row(String(localized: "Data accessed"), kind.dataAccessed)
                row(String(localized: "Leaves your Mac"), kind.leavesMac)
                row(String(localized: "Without it"), kind.worksWithout)
            }
            .font(.body)
            HStack {
                actions
                Spacer()
                if state == .denied || state == .restricted || kind == .privilegedHelper {
                    Button(showSteps ? String(localized: "Hide Steps") : String(localized: "How to Fix")) { showSteps.toggle() }.buttonStyle(.link)
                }
            }
            if showSteps {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(kind.recoverySteps.enumerated()), id: \.offset) { index, step in
                        Text("\(index + 1). \(step)").font(.body)
                    }
                    Button(String(localized: "Copy Instructions")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("\(kind.displayName) — \(kind.reason)\n" + kind.recoverySteps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"), forType: .string)
                    }
                    .buttonStyle(.link)
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
        .instrumentSurface()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var actions: some View {
        switch kind {
        case .privilegedHelper:
            Text(String(localized: "Not available in this build — fan control is disabled and nothing is installed."))
                .font(.subheadline).foregroundStyle(.secondary)
        case .systemProcesses:
            if state == .granted {
                Button(String(localized: "Stop Including System Processes")) { model.update { $0.general.includeSystemProcesses = false } }
                    .accessibilityIdentifier("permission.systemProcesses.request")
            } else {
                Button(String(localized: "Include System Processes")) { model.update { $0.general.includeSystemProcesses = true } }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("permission.systemProcesses.request")
            }
        case .loginItem:
            if state == .granted {
                Button(String(localized: "Remove Login Item")) { model.update { $0.general.launchAtLogin = false } }
            } else if state == .denied {
                Button(String(localized: "Open System Settings")) { model.openSettings(for: kind) }
            } else {
                Button(String(localized: "Open at Login")) { model.update { $0.general.launchAtLogin = true } }
            }
        default:
            switch state {
            case .notRequested:
                Button(String(localized: "Request Access")) { Task { await request() } }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("permission.\(kind.rawValue).request")
            case .denied, .restricted, .limited:
                Button(String(localized: "Open System Settings")) { model.openSettings(for: kind) }
                Button(String(localized: "Try Again")) { model.refreshPermissions() }
            case .granted:
                Button(String(localized: "Manage in System Settings")) { model.openSettings(for: kind) }
            case .unavailable:
                EmptyView()
            }
        }
    }

    private func request() async {
        switch kind {
        case .notifications: await model.enableNotifications()
        default: await model.request(kind)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var symbol: String {
        switch state {
        case .granted: "checkmark.circle.fill"
        case .denied: "xmark.circle.fill"
        case .restricted: "lock.fill"
        case .limited: "circle.lefthalf.filled"
        case .notRequested: "circle.dashed"
        case .unavailable: "nosign"
        }
    }

    private var color: Color {
        switch state {
        case .granted: Palette.green
        case .denied, .restricted: Palette.orange
        default: .secondary
        }
    }
}

// MARK: - Updates

struct UpdatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        DetailScroll {
            HStack(spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("StatDeck").font(.title.weight(.semibold))
                    Text(String(localized: "Version \(model.version.marketing)")).font(.body.monospacedDigit())
                        .accessibilityIdentifier("updates.version")
                    Text(String(localized: "From macloving.app")).foregroundStyle(.secondary)
                }
            }
            DeckPanel(String(localized: "Automatic updates")) {
                if let macloving = model.macloving {
                    UpdateControls(macloving: macloving)
                } else {
                    Text(String(localized: "Updates are off in this test run."))
                        .foregroundStyle(.secondary)
                }
            }
            DeckPanel(String(localized: "What's new")) {
                ScrollView {
                    Text(changelog).font(.body).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .frame(height: 220)
            }
        }
    }

    private var changelog: String {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return String(localized: "Release notes are not bundled with this build.")
        }
        return text
    }
}

/// Check for Updates, the beta channel and Report a Problem, from MaclovingKit. Sparkle checks
/// macloving.app's signed feed; the app sends nothing else there.
private struct UpdateControls: View {
    let macloving: Macloving
    @ObservedObject private var updates: MaclovingUpdates

    init(macloving: Macloving) {
        self.macloving = macloving
        updates = macloving.updates
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(String(localized: "Get Beta Updates"), isOn: $updates.betaUpdates)
            Text(String(localized: "StatDeck checks macloving.app for signed updates. Beta updates arrive before everyone else gets them."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(String(localized: "Check for Updates…")) { updates.checkForUpdates() }
                Button(String(localized: "Report a Problem…")) { NSWorkspace.shared.open(macloving.baseURL.appendingPathComponent("support")) }
            }
        }
    }
}

// MARK: - About & Diagnostics

struct AboutView: View {
    @Environment(AppModel.self) private var model
    @State private var redact = true
    @State private var diagnostics = ""

    var body: some View {
        DetailScroll {
            // The About window itself is the shared Macloving one; this row only opens it.
            DeckPanel(String(localized: "StatDeck")) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Version \(model.version.marketing)"))
                            .font(.body.monospacedDigit())
                            .accessibilityIdentifier("about.version")
                        Text(String(localized: "A living instrument deck for your Mac."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Button(String(localized: "About StatDeck")) { MaclovingAbout.show() }
                        .accessibilityIdentifier("about.open")
                }
            }
            DeckPanel(String(localized: "StatDeck's own footprint"), subtitle: String(localized: "Measured live. Efficiency is a feature.")) {
                TimelineView(.periodic(from: .now, by: 3)) { context in
                    VStack(alignment: .leading, spacing: 6) {
                        if let usage = model.selfUsage {
                            DetailRow(label: String(localized: "CPU"), value: String(localized: "\(DeckFormat.percent(usage.cpuFraction, decimals: 2)) of one core"))
                            DetailRow(label: String(localized: "Memory footprint"), value: DeckFormat.bytes(usage.footprintBytes))
                            DetailRow(label: String(localized: "Resident memory"), value: DeckFormat.bytes(usage.residentBytes))
                            DetailRow(label: String(localized: "Wake-ups"), value: String(localized: "\(usage.wakeupsPerSecond.formatted(.number.precision(.fractionLength(1))))/s"))
                        } else {
                            Text(String(localized: "Measuring…")).foregroundStyle(.secondary)
                        }
                        DetailRow(label: String(localized: "Running for"), value: DeckFormat.duration(model.uptimeOfApp))
                    }
                    .task(id: context.date) { await model.sampleSelfUsage() }
                }
            }
            DeckPanel(String(localized: "This Mac")) {
                VStack(alignment: .leading, spacing: 6) {
                    DetailRow(label: String(localized: "Model"), value: Sysctl.string("hw.model") ?? "–")
                    DetailRow(label: String(localized: "Chip"), value: model.topology.brandString, monospaced: false)
                    DetailRow(label: String(localized: "Cores"), value: model.topology.clusters.map { "\($0.coreIDs.count) \($0.name)" }.joined(separator: " + "), monospaced: false)
                    DetailRow(label: String(localized: "macOS"), value: ProcessInfo.processInfo.operatingSystemVersionString, monospaced: false)
                }
            }
            DeckPanel(String(localized: "Diagnostics"), subtitle: String(localized: "A plain-text report you can save and share yourself. Nothing is sent.")) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(String(localized: "Redact private details (addresses, network and device names, places, process names)"), isOn: $redact)
                        .accessibilityIdentifier("about.redact")
                    HStack {
                        Button(String(localized: "Generate Report")) { Task { diagnostics = await model.diagnostics(redact: redact) } }
                            .accessibilityIdentifier("about.generate")
                        Button(String(localized: "Save Report…")) { save() }.disabled(diagnostics.isEmpty)
                        Button(String(localized: "Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(diagnostics, forType: .string)
                        }.disabled(diagnostics.isEmpty)
                    }
                    if !diagnostics.isEmpty {
                        ScrollView {
                            Text(diagnostics).font(.subheadline.monospaced()).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                        .frame(height: 260)
                        .padding(8)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                    Text(String(localized: "Logs: open Console and filter by subsystem app.statdeck.StatDeck. Private values are marked private in the log."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            DeckPanel(String(localized: "Acknowledgements")) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "Weather data by Open-Meteo.com, licensed CC BY 4.0. Place search uses GeoNames data (CC BY 4.0) via Open-Meteo."))
                    Text(String(localized: "U.S. weather alerts from the National Weather Service (public domain)."))
                    Text(String(localized: "Astronomical algorithms after Jean Meeus and NOAA, implemented locally."))
                }
                .font(.body).foregroundStyle(.secondary)
            }
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "StatDeck Diagnostics.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try diagnostics.write(to: url, atomically: true, encoding: .utf8) } catch { model.lastError = error.localizedDescription }
    }
}
