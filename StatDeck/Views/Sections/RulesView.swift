import StatDeckCore
import SwiftUI

struct RulesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: EditingRule?

    struct EditingRule: Identifiable {
        var rule: Rule
        var isNew: Bool
        var id: UUID { rule.id }
    }

    var body: some View {
        DetailScroll {
            notificationBanner
            DeckPanel(String(localized: "Rules"), subtitle: String(localized: "Each rule watches one measurement and notifies you once when its condition holds, then again only after it recovers and the cooldown passes."), accessory: {
                HStack {
                    Menu {
                        ForEach(RuleTemplates.all(model: model), id: \.name) { template in
                            Button(template.name) { edit(template, new: true) }
                        }
                    } label: { Label(String(localized: "From Template"), systemImage: "wand.and.stars") }
                        .fixedSize()
                    Button {
                        edit(Rule(name: String(localized: "New rule"), metric: .cpuUsage, comparison: .above, threshold: 80, duration: 60, hysteresis: 5), new: true)
                    } label: { Label(String(localized: "New Rule"), systemImage: "plus") }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("rules.new")
                }
            }) {
                if model.settings.rules.isEmpty {
                    DeckStateView(state: .empty(String(localized: "No rules yet. Start from a template such as “Startup disk almost full” or create your own.")))
                } else {
                    VStack(spacing: 0) {
                        ForEach(model.settings.rules) { rule in
                            RuleRow(rule: rule, onEdit: { edit(rule, new: false) })
                            if rule.id != model.settings.rules.last?.id { Divider().padding(.vertical, 8) }
                        }
                    }
                }
            }
            history
        }
        .sheet(item: $editing) { item in
            RuleEditor(rule: item.rule, isNew: item.isNew)
                .environment(model)
        }
    }

    private func edit(_ rule: Rule, new: Bool) {
        editing = EditingRule(rule: rule, isNew: new)
    }

    @ViewBuilder
    private var notificationBanner: some View {
        let state = model.permissionStates[.notifications] ?? .notRequested
        if !model.settings.general.notificationsEnabled || state == .denied {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bell.slash").font(.title3).foregroundStyle(Palette.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(state == .denied ? String(localized: "Notifications are turned off for StatDeck in System Settings")
                                          : String(localized: "Notifications are off"))
                        .fontWeight(.semibold)
                    Text(String(localized: "Rules still run and their events are recorded in Rule history below. Turn on notifications to also see banners."))
                        .font(.body).foregroundStyle(.secondary)
                }
                Spacer()
                if state == .denied {
                    Button(String(localized: "Open System Settings")) { model.openSettings(for: .notifications) }
                } else {
                    Button(String(localized: "Turn On Notifications…")) { Task { await model.enableNotifications() } }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("rules.enableNotifications")
                }
            }
            .padding(14)
            .instrumentSurface()
        }
    }

    private var history: some View {
        DeckPanel(String(localized: "Rule history"), subtitle: String(localized: "The last 500 events are kept on this Mac."), accessory: {
            Button(String(localized: "Clear History")) { Task { await model.clearRuleHistory() } }.disabled(model.ruleHistory.isEmpty)
        }) {
            if model.ruleHistory.isEmpty {
                Text(String(localized: "No rule has fired yet.")).font(.body).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.ruleHistory.prefix(40)) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: event.kind == "recovered" ? "checkmark.circle" : (event.kind == "test" ? "testtube.2" : "bell"))
                                .foregroundStyle(event.kind == "recovered" ? Palette.green : Palette.blue)
                            Text(event.ruleName).fontWeight(.medium)
                            Text(event.message).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Text(event.date.formatted(date: .abbreviated, time: .standard)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .font(.body)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("rules.history.\(event.kind)")
                    }
                }
            }
        }
    }
}

struct RuleRow: View {
    @Environment(AppModel.self) private var model
    var rule: Rule
    var onEdit: () -> Void

    var body: some View {
        let status = model.ruleStatuses[rule.id]
        HStack(alignment: .top, spacing: 12) {
            Toggle(isOn: Binding(get: { rule.isEnabled }, set: { value in
                model.update { s in if let i = s.rules.firstIndex(where: { $0.id == rule.id }) { s.rules[i].isEnabled = value } }
            })) { EmptyView() }
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(String(localized: "Enable \(rule.name)"))
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(rule.name).fontWeight(.semibold)
                    if status?.isActive == true {
                        Label(String(localized: "Active"), systemImage: "circle.fill").font(.subheadline).foregroundStyle(Palette.orange)
                    }
                }
                Text(RuleSummary.sentence(rule, model: model)).font(.body).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Text(String(localized: "Now: \(RuleSummary.value(status?.currentValue ?? .unavailable, rule: rule, model: model))"))
                    if let last = status?.lastFired { Text(String(localized: "Last fired \(last.relativeDescription)")) }
                    if let next = status?.nextEligible, next > Date() { Text(String(localized: "Quiet until \(next.formatted(date: .omitted, time: .shortened))")) }
                }
                .font(.subheadline).foregroundStyle(.tertiary)
            }
            Spacer()
            Button(String(localized: "Test")) { model.testRule(rule) }
                .help(String(localized: "Send a test notification for this rule now"))
                .accessibilityIdentifier("rules.test.\(rule.name)")
            Button(String(localized: "Edit…"), action: onEdit)
            Menu {
                Button(String(localized: "Duplicate")) {
                    var copy = rule
                    copy.id = UUID(); copy.name += " " + String(localized: "copy")
                    model.update { $0.rules.append(copy) }
                }
                Button(String(localized: "Delete"), role: .destructive) { model.update { $0.rules.removeAll { $0.id == rule.id } } }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(String(localized: "More actions for \(rule.name)"))
        }
        .opacity(rule.isEnabled ? 1 : 0.6)
    }
}

enum RuleSummary {
    @MainActor
    static func sentence(_ rule: Rule, model: AppModel) -> String {
        var parts = [source(rule.metric, model: model), rule.comparison.displayName]
        if rule.comparison.isThreshold { parts.append("\(rule.threshold.formatted()) \(rule.metric.unitLabel)".trimmingCharacters(in: .whitespaces)) }
        if rule.comparison.needsText { parts.append("“\(RuleStateText.display(rule.targetText))”") }
        if rule.duration > 0 { parts.append(String(localized: "for \(DeckFormat.duration(rule.duration, includeSeconds: true))")) }
        var sentence = parts.joined(separator: " ")
        if rule.powerConstraint != .any { sentence += " · " + rule.powerConstraint.displayName.lowercased() }
        if !rule.schedule.weekdays.isEmpty || rule.schedule.startMinute != nil { sentence += " · " + String(localized: "scheduled") }
        return sentence
    }

    @MainActor
    static func source(_ metric: RuleMetric, model: AppModel) -> String {
        switch metric {
        case .diskFreePercent(let id), .diskFreeBytes(let id):
            let name = model.live.disks?.volumes.first { $0.id == id }?.name ?? model.settings.disks.knownVolumes[id] ?? String(localized: "a disk")
            return "\(metric.displayName) · \(name)"
        case .latency(let target): return "\(metric.displayName) · \(target == LatencyCollector.routerTarget ? String(localized: "router") : target)"
        case .sensor(let id): return model.live.sensors?.readings.first { $0.id == id }?.name ?? metric.displayName
        case .weatherTemperature(let id), .weatherCondition(let id), .severeWeatherAlert(let id):
            return "\(metric.displayName) · \(model.weatherLocations.first { $0.id == id }?.name ?? String(localized: "a place"))"
        case .daylightSavingChange(let zone): return "\(metric.displayName) · \(zone)"
        default: return metric.displayName
        }
    }

    @MainActor
    static func value(_ value: RuleValue, rule: Rule, model: AppModel) -> String {
        switch value {
        case .number(let n): return "\(n.formatted(.number.precision(.fractionLength(n < 10 ? 1 : 0)))) \(rule.metric.unitLabel)".trimmingCharacters(in: .whitespaces)
        case .text(let t): return RuleStateText.display(t)
        case .unavailable: return String(localized: "unavailable")
        }
    }
}

struct RuleTemplates {
    @MainActor
    static func all(model: AppModel) -> [Rule] {
        var rules: [Rule] = [
            Rule(name: String(localized: "CPU busy for a while"), metric: .cpuUsage, comparison: .above, threshold: 90, duration: 120, hysteresis: 15, cooldown: 1800),
            Rule(name: String(localized: "Memory pressure critical"), metric: .memoryPressure, comparison: .changesTo, targetText: "critical", duration: 10, cooldown: 1800, notifyOnRecovery: true),
            Rule(name: String(localized: "SoC running hot"), metric: .socTemperature, comparison: .above, threshold: 95, duration: 60, hysteresis: 8, cooldown: 1800),
            Rule(name: String(localized: "Internet connection lost"), metric: .reachability, comparison: .changesTo, targetText: "offline", duration: 15, cooldown: 300, notifyOnRecovery: true),
            Rule(name: String(localized: "VPN disconnected"), metric: .vpnActive, comparison: .changesTo, targetText: "off", duration: 5, cooldown: 300),
            Rule(name: String(localized: "Battery low"), metric: .batteryPercent, comparison: .below, threshold: 15, hysteresis: 5, cooldown: 3600, powerConstraint: .onBattery),
            Rule(name: String(localized: "Charger disconnected"), metric: .powerSource, comparison: .changesFrom, targetText: "ac", cooldown: 60),
            Rule(name: String(localized: "Battery fully charged"), metric: .chargeState, comparison: .changesTo, targetText: "charged", cooldown: 3600),
        ]
        if let root = model.live.disks?.volumes.first(where: \.isRootVolume) {
            rules.insert(Rule(name: String(localized: "Startup disk almost full"), metric: .diskFreePercent(volumeID: root.id), comparison: .below,
                              threshold: 10, duration: 60, hysteresis: 2, cooldown: 6 * 3600, severity: .persistent), at: 0)
        }
        if let disk = model.live.diskHealth?.disks.first {
            rules.append(Rule(name: String(localized: "Drive health changed"), metric: .diskHealth(bsdName: disk.bsdName), comparison: .changes, cooldown: 3600, severity: .persistent))
        }
        if let place = model.weatherLocations.first {
            rules.append(Rule(name: String(localized: "Severe weather at \(place.name)"), metric: .severeWeatherAlert(locationID: place.id), comparison: .changesFrom, targetText: "none", cooldown: 3600, severity: .persistent))
        }
        rules.append(Rule(name: String(localized: "Clocks change this week"), metric: .daylightSavingChange(timeZoneID: TimeZone.current.identifier), comparison: .below, threshold: 7, cooldown: 7 * 86_400))
        return rules
    }
}

// MARK: - Editor

struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var rule: Rule
    var isNew: Bool

    init(rule: Rule, isNew: Bool) {
        _rule = State(initialValue: rule)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(String(localized: "Name"), text: $rule.name)
                        .accessibilityIdentifier("ruleEditor.name")
                    Toggle(String(localized: "Enabled"), isOn: $rule.isEnabled)
                }
                Section(String(localized: "When")) {
                    MetricPicker(metric: $rule.metric)
                    Picker(String(localized: "Condition"), selection: $rule.comparison) {
                        ForEach(RuleComparison.options(numeric: rule.metric.isNumeric)) { Text($0.displayName).tag($0) }
                    }
                    if rule.comparison.isThreshold {
                        LabeledContent(String(localized: "Threshold")) {
                            HStack {
                                TextField(String(localized: "Threshold"), value: $rule.threshold, format: .number)
                                    .labelsHidden()
                                    .frame(width: 90).multilineTextAlignment(.trailing)
                                    .accessibilityIdentifier("ruleEditor.threshold")
                                Text(rule.metric.unitLabel).foregroundStyle(.secondary)
                            }
                        }
                        LabeledContent(String(localized: "Hysteresis")) {
                            HStack {
                                TextField(String(localized: "Hysteresis"), value: $rule.hysteresis, format: .number).labelsHidden().frame(width: 90).multilineTextAlignment(.trailing)
                                Text(rule.metric.unitLabel).foregroundStyle(.secondary)
                            }
                        }
                        .help(String(localized: "The value must move back past the threshold by this much before the rule counts as recovered, so a value hovering near the line doesn't flap."))
                    }
                    if rule.comparison.needsText {
                        if !rule.metric.knownStates.isEmpty {
                            Picker(String(localized: "State"), selection: $rule.targetText) {
                                Text(String(localized: "Choose…")).tag("")
                                ForEach(rule.metric.knownStates, id: \.self) { Text(RuleStateText.display($0)).tag($0) }
                            }
                        } else {
                            TextField(String(localized: "Value"), text: $rule.targetText)
                        }
                    }
                    DurationField(title: String(localized: "For at least"), seconds: $rule.duration)
                    LabeledContent(String(localized: "Current value")) {
                        Text(RuleSummary.value(model.currentValue(for: rule.metric), rule: rule, model: model)).monospacedDigit()
                    }
                    if let domain = rule.metric.requiredDomain, model.settings.schedules[domain]?.enabled == false {
                        AvailabilityNote(availability: .unavailable(String(localized: "\(domain.displayName) is not being collected right now, so this rule can't fire until it's turned on.")))
                    }
                }
                Section(String(localized: "Only when")) {
                    WeekdayPicker(selection: $rule.schedule.weekdays)
                    Toggle(String(localized: "Between specific times"), isOn: Binding(get: { rule.schedule.startMinute != nil },
                                                                                     set: { on in rule.schedule.startMinute = on ? 9 * 60 : nil; rule.schedule.endMinute = on ? 18 * 60 : nil }))
                    if rule.schedule.startMinute != nil {
                        MinutePicker(title: String(localized: "From"), minute: Binding(get: { rule.schedule.startMinute ?? 0 }, set: { rule.schedule.startMinute = $0 }))
                        MinutePicker(title: String(localized: "Until"), minute: Binding(get: { rule.schedule.endMinute ?? 0 }, set: { rule.schedule.endMinute = $0 }))
                    }
                    Picker(String(localized: "Power"), selection: $rule.powerConstraint) {
                        ForEach(PowerConstraint.allCases) { Text($0.displayName).tag($0) }
                    }
                }
                Section(String(localized: "Notify")) {
                    Picker(String(localized: "Style"), selection: $rule.severity) {
                        ForEach(RuleSeverity.allCases) { Text($0.displayName).tag($0) }
                    }
                    Text(String(localized: "Whether banners stay on screen is ultimately set in System Settings › Notifications › StatDeck."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Picker(String(localized: "Sound"), selection: Binding(get: { rule.soundName ?? "" }, set: { rule.soundName = $0.isEmpty ? nil : $0 })) {
                        Text(String(localized: "None")).tag("")
                        Text(String(localized: "Default")).tag("default")
                        ForEach(SystemSounds.names, id: \.self) { Text($0).tag($0) }
                    }
                    DurationField(title: String(localized: "Cooldown"), seconds: $rule.cooldown)
                    Toggle(String(localized: "Also notify when it recovers"), isOn: $rule.notifyOnRecovery)
                }
                if !rule.validationErrors.isEmpty {
                    Section {
                        ForEach(rule.validationErrors, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.red) }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button(String(localized: "Send Test Notification")) { model.testRule(rule) }
                Spacer()
                Button(String(localized: "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? String(localized: "Add Rule") : String(localized: "Save")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!rule.validationErrors.isEmpty)
                    .accessibilityIdentifier("ruleEditor.save")
            }
            .padding(16)
        }
        .frame(width: 560, height: 680)
        .onChange(of: rule.metric) { _, metric in
            if !RuleComparison.options(numeric: metric.isNumeric).contains(rule.comparison) {
                rule.comparison = metric.isNumeric ? .above : .changesTo
            }
            if !metric.knownStates.isEmpty && !metric.knownStates.contains(rule.targetText) { rule.targetText = "" }
        }
    }

    private func save() {
        model.update { settings in
            if let index = settings.rules.firstIndex(where: { $0.id == rule.id }) { settings.rules[index] = rule }
            else { settings.rules.append(rule) }
        }
        dismiss()
        if rule.isEnabled && !model.settings.general.notificationsEnabled {
            Task { await model.enableNotifications() }
        }
    }
}

private struct MetricPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var metric: RuleMetric

    var body: some View {
        Picker(String(localized: "Measurement"), selection: $metric) {
            ForEach(RuleMetric.Category.allCases, id: \.self) { category in
                Section(category.displayName) {
                    ForEach(options(category), id: \.self) { option in
                        Text(RuleSummary.source(option, model: model)).tag(option)
                    }
                }
            }
        }
        .accessibilityIdentifier("ruleEditor.metric")
    }

    private func options(_ category: RuleMetric.Category) -> [RuleMetric] {
        var all: [RuleMetric] = []
        switch category {
        case .compute: all = [.cpuUsage, .loadAverage, .gpuUsage]
        case .memory: all = [.memoryPressure, .memoryUsed, .memoryFree, .swapUsed]
        case .storage:
            for volume in model.live.disks?.volumes.filter({ $0.kind != .system }) ?? [] {
                all += [.diskFreePercent(volumeID: volume.id), .diskFreeBytes(volumeID: volume.id)]
            }
            for disk in model.live.diskHealth?.disks ?? [] { all += [.diskHealth(bsdName: disk.bsdName), .diskTemperature(bsdName: disk.bsdName)] }
        case .network:
            all = [.reachability, .primaryInterface, .wifiNetwork, .vpnActive, .localIPAddress, .publicIPAddress]
            all += model.settings.network.latencyTargets.map { .latency(target: $0) }
        case .sensors:
            all = [.socTemperature, .systemPower]
            all += (model.live.sensors?.fans ?? []).map { .fanSpeed(fanID: $0.id) }
            all += (model.live.sensors?.readings ?? []).filter { model.settings.sensors.favoriteSensorIDs.contains($0.id) }.map { .sensor(id: $0.id) }
        case .power: all = [.batteryPercent, .chargeState, .powerSource, .batteryHealth, .batteryTimeRemaining]
        case .weather:
            for place in model.weatherLocations {
                all += [.weatherTemperature(locationID: place.id), .weatherCondition(locationID: place.id), .severeWeatherAlert(locationID: place.id)]
            }
        case .time:
            let zones = [TimeZone.current.identifier] + model.settings.time.worldClocks.map(\.timeZoneIdentifier)
            all = Array(Set(zones)).sorted().map { .daylightSavingChange(timeZoneID: $0) }
        }
        if metric.category == category && !all.contains(metric) { all.insert(metric, at: 0) }
        return all
    }
}

private struct DurationField: View {
    var title: String
    @Binding var seconds: TimeInterval
    private let options: [TimeInterval] = [0, 5, 10, 30, 60, 120, 300, 600, 1800, 3600, 3 * 3600, 6 * 3600, 86_400]

    var body: some View {
        Picker(title, selection: $seconds) {
            ForEach(options.contains(seconds) ? options : options + [seconds], id: \.self) { value in
                Text(value == 0 ? String(localized: "Immediately") : DeckFormat.duration(value, includeSeconds: true)).tag(value)
            }
        }
    }
}

private struct WeekdayPicker: View {
    @Binding var selection: Set<Int>
    var body: some View {
        LabeledContent(String(localized: "Days")) {
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { day in
                    let on = selection.isEmpty || selection.contains(day)
                    Button(Calendar.current.veryShortWeekdaySymbols[day - 1]) {
                        var set = selection.isEmpty ? Set(1...7) : selection
                        if set.contains(day) { set.remove(day) } else { set.insert(day) }
                        selection = set.count == 7 ? [] : set
                    }
                    .buttonStyle(.bordered)
                    .tint(on ? Palette.accent : nil)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                    .accessibilityValue(on ? String(localized: "included") : String(localized: "excluded"))
                }
            }
        }
    }
}

private struct MinutePicker: View {
    var title: String
    @Binding var minute: Int
    var body: some View {
        DatePicker(title, selection: Binding(
            get: { Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date() },
            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minute = (c.hour ?? 0) * 60 + (c.minute ?? 0) }),
                   displayedComponents: .hourAndMinute)
    }
}

enum SystemSounds {
    static let names: [String] = {
        let url = URL(fileURLWithPath: "/System/Library/Sounds")
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return files.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }()
}

/// Shown before macOS's own notification prompt: what StatDeck will send and a preview.
struct NotificationExplanationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(String(localized: "Allow StatDeck to notify you?")).font(.title3.weight(.semibold))
            Text(String(localized: "StatDeck only sends notifications for rules you create — never marketing, tips or reminders. Here's what one looks like:"))
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Startup disk almost full")).fontWeight(.semibold)
                    Text(String(localized: "Disk free space (%) is 8%")).foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(localized: "now")).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(localized: "Example notification: Startup disk almost full"))
            Text(String(localized: "Next, macOS will ask for permission. You can change this any time in System Settings › Notifications."))
                .font(.body).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(String(localized: "Not Now")) { model.pendingNotificationExplanation = false; dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Continue")) { Task { await model.confirmNotificationRequest() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("notifications.continue")
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
