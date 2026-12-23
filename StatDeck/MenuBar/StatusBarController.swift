import AppKit
import StatDeckCore
import SwiftUI

/// Owns one NSStatusItem per enabled instrument, renders their content, and shows each
/// instrument's expanded menu in a popover. Items are recreated only when the set or
/// order of instruments changes; value updates only redraw images.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private var items: [UUID: ManagedItem] = [:]
    private var orderedIDs: [UUID] = []
    private var history: StatusHistory { model.statusHistory }
    private var clockTimer: Timer?
    private var openPopoverID: UUID?
    var openMainWindow: ((DeckSection) -> Void)?

    final class ManagedItem {
        let statusItem: NSStatusItem
        var config: InstrumentConfig
        var popover: NSPopover?
        var lastRenderKey: String = ""
        var lastLength: CGFloat = -1
        var lastAccessibility = ""
        init(statusItem: NSStatusItem, config: InstrumentConfig) { self.statusItem = statusItem; self.config = config }
    }

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    // MARK: Configuration

    /// Applies settings, doing only the work a change needs: typing in a settings field
    /// shouldn't re-register every hotkey, rebuild the clock timer or force-redraw every item.
    func apply(_ settings: DeckSettings, old: DeckSettings?) {
        let enabled = settings.instruments.filter(\.isEnabled)
        let ids = enabled.map(\.id)
        if ids != orderedIDs {
            rebuild(enabled)
        } else {
            for config in enabled { items[config.id]?.config = config }
        }
        let instrumentsChanged = old?.instruments != settings.instruments
        if instrumentsChanged { registerHotKeys(settings) }
        if instrumentsChanged || old?.time.clocks != settings.time.clocks { configureClockTimer(settings) }
        // The redraw check covers visible content, so other changes (units, density) redraw
        // exactly the items they affect without forcing every one.
        refresh(force: instrumentsChanged)
    }

    private func rebuild(_ enabled: [InstrumentConfig]) {
        for item in items.values {
            item.popover?.close()
            NSStatusBar.system.removeStatusItem(item.statusItem)
        }
        items.removeAll()
        // The closed popovers' close callbacks may arrive after their items are gone, so
        // clear the open-menu state here, or menu-rate sampling would stay on.
        if openPopoverID != nil {
            openPopoverID = nil
            model.setMenuVisible([], kind: nil)
        }
        // AppKit inserts new items to the left of existing ones: create right-to-left so
        // the configured order reads left-to-right.
        for config in enabled.reversed() {
            let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            statusItem.behavior = []
            if let button = statusItem.button {
                button.target = self
                button.action = #selector(statusItemClicked(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                button.identifier = NSUserInterfaceItemIdentifier("statdeck.\(config.kind.rawValue)")
                button.setAccessibilityRole(.menuButton)
                button.setAccessibilityHelp(String(localized: "Opens the \(config.kind.displayName) instrument. Control-click for more options."))
                button.imagePosition = .imageOnly
            }
            items[config.id] = ManagedItem(statusItem: statusItem, config: config)
        }
        orderedIDs = enabled.map(\.id)
    }

    private func registerHotKeys(_ settings: DeckSettings) {
        HotKeyCenter.shared.unregisterAll()
        for config in settings.instruments {
            guard let hotKey = config.hotKey else { continue }
            let id = config.id, kind = config.kind
            HotKeyCenter.shared.register(hotKey) { [weak self] in
                guard let self else { return }
                if self.items[id] != nil { self.togglePopover(id) } else { self.openMainWindow?(DeckSection.section(for: kind)) }
            }
        }
    }

    private func configureClockTimer(_ settings: DeckSettings) {
        clockTimer?.invalidate()
        clockTimer = nil
        let clocks = settings.instruments.filter { $0.isEnabled && ($0.kind == .time || ($0.kind == .combined && $0.elements.contains { $0.metric == .clock })) }
        guard !clocks.isEmpty else { return }
        let needsSeconds = settings.time.clocks.contains { $0.showSeconds || ClockTemplate($0.template).usesSeconds }
        let interval: TimeInterval = needsSeconds ? 1 : 60
        let now = Date().timeIntervalSinceReferenceDate
        let firstFire = Date(timeIntervalSinceReferenceDate: (now / interval).rounded(.down) * interval + interval + 0.02)
        let timer = Timer(fire: firstFire, interval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshClocks() }
        }
        timer.tolerance = needsSeconds ? 0.05 : 0.5
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    // MARK: Rendering

    /// Redraws status items. After a sample batch, `measured` names the domains it contained:
    /// only those series gain a sparkline point (recording every series on every batch
    /// duplicated points), and clocks are left to their own minute timer.
    func refresh(force: Bool = false, measured: Set<MetricDomain>? = nil) {
        if let measured { history.update(from: model.live, settings: model.settings, domains: measured) }
        for item in items.values where measured == nil || item.config.kind != .time { render(item, force: force) }
    }

    private func refreshClocks() {
        for item in items.values where item.config.kind == .time || item.config.kind == .combined { render(item, force: false) }
    }

    private func style(for button: NSStatusBarButton?) -> StatusRenderer.Style {
        let workspace = NSWorkspace.shared
        return StatusRenderer.Style(density: model.settings.general.menuDensity,
                                    differentiateWithoutColor: workspace.accessibilityDisplayShouldDifferentiateWithoutColor,
                                    increasedContrast: workspace.accessibilityDisplayShouldIncreaseContrast)
    }

    private struct Element { var display: StatusDisplay; var value: StatusValue; var width: CGFloat }

    private func elements(for config: InstrumentConfig, style: StatusRenderer.Style) -> [Element] {
        switch config.kind {
        case .combined:
            return config.elements.filter(\.showInMenuBar).map { element in
                let value = StatusValueResolver.value(for: element.metric, model: model, history: history)
                return Element(display: element.display, value: value,
                               width: StatusRenderer.width(display: element.display, value: value, style: style))
            }
        case .time:
            let clock = model.settings.time.clocks.first { $0.id == config.clockID } ?? model.settings.time.clocks.first
            return timeElements(config: config, clock: clock, style: style)
        default:
            let display = config.kind == .power ? config.display(for: model.live.power?.chargeState ?? .noBattery) : config.display
            var value = StatusValueResolver.value(for: config.kind, model: model, history: history)
            applyDisplayOptions(display, kind: config.kind, to: &value)
            return [Element(display: display, value: value, width: StatusRenderer.width(display: display, value: value, style: style))]
        }
    }

    /// Per-instrument decimals and graph scaling.
    private func applyDisplayOptions(_ display: StatusDisplay, kind: InstrumentKind, to value: inout StatusValue) {
        // Memory text is used memory; its fraction is pressure, so take the percentage from the source.
        let percent = kind == .memory ? model.live.memory?.usedFraction : value.fraction
        if display.decimals > 0, [.cpu, .gpu, .memory, .disks, .power].contains(kind), let fraction = percent, !value.isUnavailable {
            value.primary = DeckFormat.percent(fraction, decimals: display.decimals)
            value.widthSample = display.decimals == 1 ? "100.0%" : "100.00%"
        }
        if kind == .cpu, display.mode == .bar, display.cpuBars == .cores, let cores = model.live.cpu?.cores, !cores.isEmpty {
            // Group cores by cluster so efficiency and performance cores sit together.
            value.fractions = cores.sorted { ($0.clusterID, $0.id) < ($1.clusterID, $1.id) }.map(\.total)
        }
        let keys = StatusHistory.seriesKeys(for: kind)
        if let primary = keys.0 { value.history = history.values(primary, scale: display.graphScale) }
        if let secondary = keys.1 { value.secondaryHistory = history.values(secondary, scale: display.graphScale) }
    }

    /// The Time & Calendar item: time, calendar or both, with the date drawn as a small
    /// calendar page or as text.
    private func timeElements(config: InstrumentConfig, clock: ClockConfig?, style: StatusRenderer.Style) -> [Element] {
        let content = config.timeContent ?? .both
        let calendarStyle = config.calendarStyle ?? .date
        let zone = clock?.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        func element(_ display: StatusDisplay, _ value: StatusValue) -> Element {
            Element(display: display, value: value, width: StatusRenderer.width(display: display, value: value, style: style))
        }
        var parts: [Element] = []
        if content.showsCalendar && calendarStyle == .icon {
            parts.append(element(StatusDisplay(mode: .icon), calendarBadgeValue(zone: zone)))
        }
        if content.showsCalendar && calendarStyle == .date && (content == .calendar || config.display.mode == .analogue) {
            // Date text on its own; with an analogue face the date sits beside it.
            parts.append(element(StatusDisplay(mode: .text), dateValue(zone: zone)))
        }
        if content.showsTime {
            if config.display.mode == .analogue {
                parts.append(element(config.display, clockValue(clock, template: "{time}")))
            } else {
                // Both as date text keeps the clock's own template, which already includes the date.
                let template = content == .both && calendarStyle == .date ? nil : "{time}"
                parts.append(element(config.display, clockValue(clock, template: template)))
            }
        }
        return parts
    }

    private func calendarBadgeValue(zone: TimeZone) -> StatusValue {
        var calendar = Calendar.current
        calendar.timeZone = zone
        let now = Date()
        let day = calendar.component(.day, from: now)
        return StatusValue(label: "", primary: "\(day)", secondary: nil, fraction: nil, calendarDay: day, tint: .labelColor,
                           symbolName: "calendar", widthSample: "",
                           accessibility: now.formatted(Date.FormatStyle(timeZone: zone).weekday(.wide).day().month(.wide)))
    }

    private func dateValue(zone: TimeZone) -> StatusValue {
        let style = Date.FormatStyle(timeZone: zone).weekday(.abbreviated).day().month(.abbreviated)
        let text = Date().formatted(style)
        // Sized to today's text: a date only changes at midnight, so this can't jitter, and a
        // wider sample would show as a gap beside the right-aligned text.
        return StatusValue(label: "", primary: text, secondary: nil, fraction: nil, tint: .labelColor, symbolName: "calendar",
                           widthSample: text, accessibility: Date().formatted(Date.FormatStyle(timeZone: zone).weekday(.wide).day().month(.wide)))
    }

    private func clockValue(_ clock: ClockConfig?, template override: String? = nil) -> StatusValue {
        var clock = clock ?? ClockConfig(name: "")
        if let override {
            clock.template = override
            clock.secondLineTemplate = nil
        }
        let zone = clock.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        let template = ClockTemplate(clock.template)
        let now = Date()
        let text = template.render(date: now, timeZone: zone, use24Hour: clock.use24Hour, showSeconds: clock.showSeconds, city: clock.name)
        let second = clock.secondLineTemplate.map { ClockTemplate($0).render(date: now, timeZone: zone, use24Hour: clock.use24Hour, showSeconds: clock.showSeconds, city: clock.name) }
        // Width sample: today at the widest time, so ticking digits can't jitter the menu bar
        // but a template's date part takes only the room today's date needs.
        var sampleCalendar = Calendar(identifier: .gregorian)
        sampleCalendar.timeZone = zone
        let sampleDate = sampleCalendar.date(bySettingHour: 23, minute: 58, second: 58, of: now) ?? now
        let sample = template.render(date: sampleDate, timeZone: zone, use24Hour: clock.use24Hour, showSeconds: clock.showSeconds, city: clock.name)
        let secondSample = clock.secondLineTemplate.map { ClockTemplate($0).render(date: sampleDate, timeZone: zone, use24Hour: clock.use24Hour, showSeconds: clock.showSeconds, city: clock.name) }
        return StatusValue(label: second == nil ? "" : text, primary: second == nil ? text : (second ?? ""), secondary: second == nil ? nil : text,
                           fraction: nil, tint: .labelColor, symbolName: "clock",
                           widthSample: second == nil ? sample + "  " : (secondSample ?? sample) + " ",
                           secondaryWidthSample: second == nil ? nil : sample + " ", accessibility: [text, second].compactMap { $0 }.joined(separator: ", "))
    }

    private func layoutParts(for config: InstrumentConfig, style: StatusRenderer.Style) -> [Element] {
        var parts = elements(for: config, style: style)
        if config.kind == .time, let clock = model.settings.time.clocks.first(where: { $0.id == config.clockID }) ?? model.settings.time.clocks.first,
           clock.style == .analogue {
            parts = parts.map { Element(display: StatusDisplay(mode: .analogue), value: $0.value, width: 22) }
        } else if config.kind == .time, parts.first?.value.secondary != nil {
            parts = parts.map { var p = $0; p.display.mode = .stacked; p.display.showLabel = false
                p.width = StatusRenderer.width(display: p.display, value: p.value, style: style); return p }
        }
        return parts
    }

    /// Renders an instrument exactly as the menu bar would, for the configuration preview.
    func previewImage(for config: InstrumentConfig, appearance: NSAppearance) -> NSImage {
        let style = style(for: nil)
        let parts = layoutParts(for: config, style: style)
        let spacing: CGFloat = style.density == .compact ? 3 : 6
        let width = max(18, parts.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, parts.count - 1)))
        let image = NSImage(size: NSSize(width: width, height: StatusRenderer.height), flipped: false) { rect in
            appearance.performAsCurrentDrawingAppearance {
                var x: CGFloat = 0
                for part in parts {
                    StatusRenderer.draw(display: part.display, value: part.value, in: NSRect(x: x, y: rect.minY, width: part.width, height: rect.height), style: style)
                    x += part.width + spacing
                }
            }
            return true
        }
        return image
    }

    private func render(_ item: ManagedItem, force: Bool) {
        guard let button = item.statusItem.button else { return }
        let style = style(for: button)
        let parts = layoutParts(for: item.config, style: style)
        let spacing: CGFloat = style.density == .compact ? 3 : 6
        let totalWidth = max(18, parts.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, parts.count - 1)))
        let accessibility = parts.map(\.value.accessibility).joined(separator: ", ")
        // The key captures only what is visibly drawn: text, and fractions quantised to the
        // resolution of an 18 pt glyph, so invisible changes never trigger a redraw.
        var hasher = Hasher()
        hasher.combine(Int(totalWidth))
        hasher.combine(button.effectiveAppearance.name.rawValue)
        for part in parts {
            hasher.combine(part.display)
            hasher.combine(part.value.primary)
            hasher.combine(part.value.secondary)
            hasher.combine(part.value.isUnavailable)
            hasher.combine(part.value.fraction.map { Int($0 * 60) })
            hasher.combine(part.value.fractions.map { Int($0 * 30) })
            hasher.combine(part.value.calendarDay)
            if [.sparkline, .history].contains(part.display.mode) {
                hasher.combine(part.value.history.map { Int($0 * 20) })
                hasher.combine(part.value.secondaryHistory.map { Int($0 * 20) })
            }
            hasher.combine(part.value.arrowsActive.up)
            hasher.combine(part.value.arrowsActive.down)
        }
        let key = String(hasher.finalize())
        guard force || key != item.lastRenderKey else { return }
        item.lastRenderKey = key

        let height = StatusRenderer.height
        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { rect in
            var x: CGFloat = 0
            for part in parts {
                StatusRenderer.draw(display: part.display, value: part.value,
                                    in: NSRect(x: x, y: rect.minY, width: part.width, height: rect.height), style: style)
                x += part.width + spacing
            }
            return true
        }
        image.isTemplate = true
        button.image = image
        // Changing length or tooltip forces menu-bar layout and a Core Animation commit;
        // only do it when the value actually changed.
        if item.lastLength != totalWidth + 4 {
            item.lastLength = totalWidth + 4
            item.statusItem.length = totalWidth + 4
        }
        if item.lastAccessibility != accessibility {
            item.lastAccessibility = accessibility
            button.setAccessibilityLabel(accessibility.isEmpty ? item.config.kind.displayName : accessibility)
            button.toolTip = accessibility
        }
    }

    // MARK: Interaction

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let (id, item) = items.first(where: { $0.value.statusItem.button === sender }) else { return }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showContextMenu(for: item)
        } else {
            togglePopover(id)
        }
    }

    func togglePopover(_ id: UUID) {
        guard let item = items[id], let button = item.statusItem.button else { return }
        if let popover = item.popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        if let openID = openPopoverID, openID != id { items[openID]?.popover?.performClose(nil) }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.delegate = self
        let kind = item.config.kind
        let configID = item.config.id
        let root = InstrumentMenuView(kind: kind, configID: configID, openDetail: { [weak self, weak popover] section in
            popover?.performClose(nil)
            self?.openMainWindow?(section)
        })
        .environment(model)
        let host = NSHostingController(rootView: root)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        item.popover = popover
        openPopoverID = id
        model.setMenuVisible(domains(for: item.config), kind: item.config.kind)
        let started = ContinuousClock.now
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let elapsed = ContinuousClock.now - started
        DeckLog.app.notice("Menu \(kind.rawValue, privacy: .public) opened in \(Int(elapsed.components.attoseconds / 1_000_000_000_000_000 + elapsed.components.seconds * 1000), privacy: .public) ms")
        popover.contentViewController?.view.window?.makeKey()
    }

    private func domains(for config: InstrumentConfig) -> Set<MetricDomain> {
        switch config.kind {
        case .combined: Set(config.elements.compactMap(\.metric.domain))
        case .cpu: [.cpu, .processes, .sensors]
        case .gpu: [.gpu, .processes]
        case .memory: [.memory, .processes]
        case .disks: [.disks, .diskHealth, .processes]
        case .network: [.network, .latency, .wifi, .processes]
        case .power: [.power, .accessories, .processes]
        default: config.kind.domains
        }
    }

    func popoverDidClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover else { return }
        // Release the hosted SwiftUI tree so closed menus do no work and hold no memory.
        popover.contentViewController = nil
        for (id, item) in items where item.popover === popover {
            item.popover = nil
            if openPopoverID == id { openPopoverID = nil }
        }
        if openPopoverID == nil { model.setMenuVisible([], kind: nil) }
    }

    private func showContextMenu(for item: ManagedItem) {
        let menu = NSMenu()
        let open = NSMenuItem(title: String(localized: "Open \(item.config.kind.displayName) in StatDeck"), action: #selector(openDetailFromMenu(_:)), keyEquivalent: "")
        open.representedObject = DeckSection.section(for: item.config.kind).rawValue
        open.target = self
        menu.addItem(open)
        let configure = NSMenuItem(title: String(localized: "Configure Menu Bar…"), action: #selector(openDetailFromMenu(_:)), keyEquivalent: "")
        configure.representedObject = DeckSection.menuBar.rawValue
        configure.target = self
        menu.addItem(configure)
        menu.addItem(.separator())
        let pause = NSMenuItem(title: model.isPaused ? String(localized: "Resume Monitoring") : String(localized: "Pause Monitoring"),
                               action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: String(localized: "Quit StatDeck"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        item.statusItem.menu = menu
        item.statusItem.button?.performClick(nil)
        item.statusItem.menu = nil
    }

    @objc private func openDetailFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let section = DeckSection(rawValue: raw) else { return }
        openMainWindow?(section)
    }

    @objc private func togglePause() { model.setPaused(!model.isPaused) }

    func closeAllPopovers() {
        for item in items.values { item.popover?.performClose(nil) }
    }

    /// Opens an instrument's popover (used by UI tests via the app's command menu).
    func openFirstPopover(kind: InstrumentKind) {
        if let id = orderedIDs.first(where: { items[$0]?.config.kind == kind }) { togglePopover(id) }
    }
}
