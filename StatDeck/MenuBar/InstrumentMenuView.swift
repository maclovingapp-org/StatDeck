import StatDeckCore
import SwiftUI

/// The expanded menu for one menu-bar instrument. Sections follow the order and visibility
/// configured for that instrument, and every menu links to its detailed page.
struct InstrumentMenuView: View {
    @Environment(AppModel.self) private var model
    var kind: InstrumentKind
    var configID: UUID
    var openDetail: (DeckSection) -> Void

    private var config: InstrumentConfig? { model.settings.instruments.first { $0.id == configID } }
    private var width: CGFloat { model.settings.general.menuDensity == .compact ? 320 : 360 }
    /// Tall enough for the calendar plus a few sections, but never taller than the screen.
    private var maxContentHeight: CGFloat {
        let available = (NSScreen.main?.visibleFrame.height ?? 900) - 140
        return max(420, min(780, available))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: model.settings.general.menuDensity == .compact ? 12 : 16) {
                    if model.isPaused {
                        Label(String(localized: "Monitoring is paused"), systemImage: "pause.circle").foregroundStyle(Palette.orange)
                    }
                    ForEach(visibleSections, id: \.id) { section in
                        MenuSectionView(kind: kind, sectionID: section.id, configID: configID, openDetail: openDetail)
                    }
                    if (kind == .combined || kind == .time), !model.settings.launchers.isEmpty {
                        launchers
                    }
                }
                .padding(14)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: maxContentHeight)
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "\(kind.displayName) instrument"))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label(kind.displayName, systemImage: kind.symbolName).font(.headline)
            Spacer()
            if let hotKey = config?.hotKey { Text(hotKey.display).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
            Button {
                openDetail(DeckSection.section(for: kind))
            } label: {
                Image(systemName: "arrow.up.forward.app")
                    .font(.body.weight(.medium))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.defaultAction)
            .help(String(localized: "Open in StatDeck"))
            .accessibilityLabel(String(localized: "Open in StatDeck"))
            .accessibilityIdentifier("menu.openDetail")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
    }

    /// Sections the user chose, minus ones with nothing to show yet: the menu never nags
    /// about features that are off; they are set up in the main window.
    private var visibleSections: [MenuSection] {
        (config?.sections.filter(\.isVisible) ?? []).filter { section in
            switch (kind, section.id) {
            case (.time, "events"): model.calendarEventsAvailable
            case (.time, "worldClocks"): !model.settings.time.worldClocks.isEmpty
            case (.time, "sun"): model.settings.astronomyPlace != nil
            case (.network, "publicIP"): model.settings.network.publicIPEnabled
            default: true
            }
        }
    }


    private var launchers: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "Launch")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(model.settings.launchers) { launcher in
                    Button {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: launcher.bundleIdentifier) {
                            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                        }
                    } label: {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: launcher.bundleIdentifier) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                        } else {
                            Image(systemName: "app.dashed")
                        }
                    }
                    .buttonStyle(.plain)
                    .help(launcher.name)
                    .accessibilityLabel(String(localized: "Open \(launcher.name)"))
                }
            }
        }
    }
}

private struct MenuSectionView: View {
    @Environment(AppModel.self) private var model
    var kind: InstrumentKind
    var sectionID: String
    var configID: UUID
    var openDetail: (DeckSection) -> Void

    var body: some View {
        let f = UnitFormatter(units: model.settings.units)
        let live = model.live
        VStack(alignment: .leading, spacing: 8) {
            if showsTitle {
                Text(MenuSectionCatalog.title(for: sectionID)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)
            }
            content(f, live)
        }
    }

    private var showsTitle: Bool { !["summary", "rates", "battery", "current", "highlights", "elements", "calendar"].contains(sectionID) }

    @ViewBuilder
    private func content(_ f: UnitFormatter, _ live: LiveData) -> some View {
        switch (kind, sectionID) {
        // CPU
        case (.cpu, "summary"):
            if let cpu = live.cpu {
                HStack(spacing: 18) {
                    RingGauge(fraction: cpu.total, tint: Palette.load(cpu.total), lineWidth: 6, label: f.percent(cpu.total)).frame(width: 58, height: 58)
                    MetricReadout(title: String(localized: "User"), value: f.percentParts(cpu.user), tint: Palette.blue, size: .title3)
                    MetricReadout(title: String(localized: "System"), value: f.percentParts(cpu.system + cpu.nice), tint: Palette.purple, size: .title3)
                }
            } else { waiting }
        case (.cpu, "history"):
            HistoryChart(specs: [SeriesSpec(key: .cpuTotal, label: String(localized: "CPU"), color: Palette.blue)], range: .tenMinutes, height: 70, format: { DeckFormat.percent($0) })
        case (.cpu, "clusters"):
            if let cpu = live.cpu {
                ForEach(cpu.clusters) { cluster in
                    HStack {
                        Text(cluster.cluster.name)
                        Spacer()
                        if let mhz = cluster.frequencyMHz.value { Text(DeckFormat.frequency(megahertz: mhz)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                        Text(f.percent(cluster.usage)).font(.body.monospacedDigit()).frame(width: 48, alignment: .trailing)
                    }
                    .font(.body)
                }
            }
        case (.cpu, "cores"):
            if let cpu = live.cpu { CoreClustersView(cpu: cpu, compact: true) }
        case (.cpu, "load"):
            if let cpu = live.cpu {
                DetailRow(label: String(localized: "Load average"), value: cpu.loadAverage.map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: "  "))
                DetailRow(label: String(localized: "Uptime"), value: DeckFormat.duration(cpu.uptime), monospaced: false)
                if let hot = live.sensors?.socHotspot.value { DetailRow(label: String(localized: "Hottest SoC sensor"), value: f.temperature(hot)) }
            }
        case (.gpu, "processes"):
            GPUAppsView(count: 5)
        case (.cpu, "processes"), (.memory, "processes"), (.disks, "processes"), (.power, "processes"):
            ProcessListView(metric: kind == .cpu ? .cpu : kind == .memory ? .memory : kind == .disks ? .disk : .energy,
                            count: model.settings.general.processListLength, showPID: false)
        // GPU
        case (.gpu, "summary"):
            if let device = live.gpu?.primary {
                HStack(spacing: 18) {
                    RingGauge(fraction: device.utilization.value ?? 0, tint: Palette.purple, lineWidth: 6, label: device.utilization.value.map { f.percent($0) } ?? "–").frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(device.name).fontWeight(.medium)
                        HStack { Text(String(localized: "Renderer")).foregroundStyle(.secondary); MeasuredText(measured: device.rendererUtilization) { f.percent($0) } }.font(.subheadline)
                        HStack { Text(String(localized: "Tiler")).foregroundStyle(.secondary); MeasuredText(measured: device.tilerUtilization) { f.percent($0) } }.font(.subheadline)
                    }
                }
            } else { waiting }
        case (.gpu, "history"):
            HistoryChart(specs: [SeriesSpec(key: .gpuUtilization, label: String(localized: "GPU"), color: Palette.purple)], range: .tenMinutes, height: 70, format: { DeckFormat.percent($0) })
        case (.gpu, "details"):
            if let device = live.gpu?.primary {
                HStack { Text(String(localized: "Memory in use")).foregroundStyle(.secondary); Spacer(); MeasuredText(measured: device.memoryInUse) { f.bytes($0) } }.font(.body)
                HStack { Text(String(localized: "Frequency")).foregroundStyle(.secondary); Spacer(); MeasuredText(measured: device.frequencyMHz) { DeckFormat.frequency(megahertz: $0) } }.font(.body)
                HStack { Text(String(localized: "Power")).foregroundStyle(.secondary); Spacer(); MeasuredText(measured: device.powerWatts) { DeckFormat.watts($0) } }.font(.body)
                HStack { Text(String(localized: "Frame rate")).foregroundStyle(.secondary); Spacer(); MeasuredText(measured: live.gpu?.frameRate ?? .unavailable("")) { "\(Int($0))" } }.font(.body)
            }
        // Memory
        case (.memory, "summary"):
            if let m = live.memory {
                HStack(spacing: 18) {
                    RingGauge(fraction: m.pressureLevel, tint: Palette.pressure(m.pressure), lineWidth: 6, label: m.pressure.displayName).frame(width: 64, height: 64)
                    MetricReadout(title: String(localized: "Used"), value: f.memoryParts(Double(m.used)), detail: String(localized: "of \(f.memory(m.physical))"), size: .title3)
                    MetricReadout(title: String(localized: "Available"), value: f.memoryParts(Double(m.available)), tint: Palette.green, size: .title3)
                }
            } else { waiting }
        case (.memory, "pressure"):
            HistoryChart(specs: [SeriesSpec(key: .memoryPressure, label: String(localized: "Pressure"), color: Palette.green)], range: .tenMinutes, height: 60,
                         format: { $0 < 0.5 ? MemoryPressure.normal.displayName : $0 < 0.8 ? MemoryPressure.warning.displayName : MemoryPressure.critical.displayName })
        case (.memory, "breakdown"):
            if let m = live.memory { MemoryBreakdownView(memory: m, formatter: f) }
        case (.memory, "swap"):
            if let m = live.memory {
                DetailRow(label: String(localized: "Swap used"), value: "\(f.memory(m.swapUsed)) / \(f.memory(m.swapTotal))")
                DetailRow(label: String(localized: "Page-ins / outs"), value: "\(f.diskRate(m.pageInsPerSecond)) / \(f.diskRate(m.pageOutsPerSecond))")
                DetailRow(label: String(localized: "Compressed"), value: f.memory(m.compressed))
            }
        // Disks
        case (.disks, "volumes"):
            if let disks = live.disks {
                ForEach(disks.volumes.filter { $0.kind != .system && !model.settings.disks.hiddenVolumeIDs.contains($0.id) }) { volume in
                    VolumeRow(volume: volume, formatter: f, compact: true)
                }
            } else { waiting }
        case (.disks, "activity"):
            if let disks = live.disks {
                HStack {
                    Label(f.diskRate(disks.readBytesPerSecond), systemImage: "arrow.down").foregroundStyle(Palette.blue)
                    Spacer()
                    Label(f.diskRate(disks.writeBytesPerSecond), systemImage: "arrow.up").foregroundStyle(Palette.orange)
                }
                .font(.body.monospacedDigit())
                HistoryChart(specs: [SeriesSpec(key: .diskRead, label: String(localized: "Read"), color: Palette.blue),
                                     SeriesSpec(key: .diskWrite, label: String(localized: "Write"), color: Palette.orange, dashed: true, filled: false)],
                             range: .tenMinutes, yDomain: .automatic(minimumMax: 1_000_000), height: 60, showsAxis: false, format: { f.diskRate($0) })
            }
        case (.disks, "health"):
            if let health = live.diskHealth {
                if health.disks.isEmpty { AvailabilityNote(availability: health.note, compact: true) }
                ForEach(health.disks) { disk in
                    HStack {
                        Image(systemName: disk.status == .good ? "checkmark.seal" : "exclamationmark.triangle").foregroundStyle(Palette.health(disk.status))
                        Text(disk.model ?? disk.bsdName).lineLimit(1)
                        Spacer()
                        Text(f.temperature(disk.temperatureCelsius)).font(.body.monospacedDigit())
                        Text(disk.status.displayName).font(.subheadline).foregroundStyle(.secondary)
                    }.font(.body)
                }
            } else { Text(String(localized: "Checked about once a minute.")).font(.subheadline).foregroundStyle(.secondary) }
        // Network
        case (.network, "rates"):
            if let net = live.network {
                let rates = StatusValueResolver.networkRates(net, settings: model.settings.network)
                HStack(spacing: 20) {
                    MetricReadout(title: String(localized: "Download"), value: f.rateParts(rates.in), tint: Palette.blue, symbol: "arrow.down", size: .title3)
                    MetricReadout(title: String(localized: "Upload"), value: f.rateParts(rates.out), tint: Palette.orange, symbol: "arrow.up", size: .title3)
                }
                HStack {
                    Label(net.reachability.displayName, systemImage: net.reachability == .online ? "checkmark.circle" : "xmark.circle")
                        .foregroundStyle(net.reachability == .online ? Palette.green : Palette.red)
                    Spacer()
                    Text(String(localized: "Session ↓ \(f.bytes(live.sessionIn)) ↑ \(f.bytes(live.sessionOut))")).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                .font(.subheadline)
            } else { waiting }
        case (.network, "history"):
            HistoryChart(specs: [SeriesSpec(key: .networkIn, label: String(localized: "Download"), color: Palette.blue),
                                 SeriesSpec(key: .networkOut, label: String(localized: "Upload"), color: Palette.orange, dashed: true, filled: false)],
                         range: .tenMinutes, yDomain: .automatic(minimumMax: 10_000), height: 70, format: { f.rate($0) })
        case (.network, "interfaces"):
            if let net = live.network {
                ForEach(net.interfaces.filter { $0.isUp && $0.addresses.contains { !$0.isLinkLocal } && $0.kind != .loopback && !model.settings.network.hiddenInterfaces.contains($0.bsdName) }) { interface in
                    VStack(alignment: .leading, spacing: 2) {
                        InterfaceRow(interface: interface, network: net, formatter: f, filter: model.settings.network.addressFilter, compact: true)
                        ForEach(interface.addresses.filter { !$0.isLinkLocal && (model.settings.network.addressFilter == .all || (model.settings.network.addressFilter == .ipv4) == ($0.family == .v4)) }.prefix(2), id: \.address) { address in
                            DetailRow(label: address.family == .v4 ? "IPv4" : "IPv6", value: address.address, copyable: true)
                        }
                    }
                }
            }
        case (.network, "wifi"):
            if let wifi = live.wifi, wifi.isPoweredOn {
                HStack { Text(String(localized: "Network")).foregroundStyle(.secondary); Spacer(); Text(wifi.ssid.value ?? wifi.ssid.availability.label).foregroundStyle(wifi.ssid.value == nil ? .secondary : .primary).help(wifi.ssid.availability.explanation ?? "") }.font(.body)
                DetailRow(label: String(localized: "Signal / noise"), value: "\(wifi.rssi.map(String.init) ?? "–") / \(wifi.noise.map(String.init) ?? "–") dBm")
                DetailRow(label: String(localized: "Channel"), value: [wifi.channel.map(String.init), wifi.channelBand, wifi.channelWidth].compactMap { $0 }.joined(separator: " · "))
            } else { Text(String(localized: "Wi-Fi is off or not present.")).font(.subheadline).foregroundStyle(.secondary) }
        case (.network, "latency"):
            ForEach(live.latency?.results ?? []) { result in
                HStack {
                    Text(result.target == LatencyCollector.routerTarget ? String(localized: "Router") : result.target)
                    Spacer()
                    Text(result.roundTripMs.map { DeckFormat.milliseconds($0) } ?? String(localized: "no reply")).monospacedDigit()
                }.font(.body)
            }
            if live.latency == nil { Text(String(localized: "Measuring…")).font(.subheadline).foregroundStyle(.secondary) }
        case (.network, "apps"):
            NetworkAppsView(count: 5)
        case (.network, "publicIP"):
            DetailRow(label: String(localized: "Public IPv4"), value: live.publicIP?.ipv4 ?? "–", copyable: live.publicIP?.ipv4 != nil)
        // Sensors
        case (.sensors, "highlights"):
            if let s = live.sensors {
                HStack(spacing: 18) {
                    MetricReadout(title: String(localized: "Hottest SoC"), value: s.socHotspot.value.map { f.temperatureParts($0) } ?? FormattedValue(number: "–", unit: ""),
                                  tint: s.socHotspot.value.map { Palette.temperature($0) } ?? .secondary, size: .title3)
                    if let watts = s.systemPowerWatts.value {
                        MetricReadout(title: String(localized: "System power"), value: FormattedValue(number: watts.formatted(.number.precision(.fractionLength(1))), unit: "W"), size: .title3)
                    }
                }
            } else { waiting }
        case (.sensors, "fans"):
            if let fans = live.sensors?.fans, !fans.isEmpty {
                ForEach(fans) { fan in
                    HStack {
                        Image(systemName: "fan").foregroundStyle(Palette.blue)
                        Text(fan.name)
                        UsageBar(fraction: fan.fraction ?? 0, tint: Palette.blue, height: 5)
                        Text(DeckFormat.rpm(fan.rpm)).font(.body.monospacedDigit()).frame(width: 80, alignment: .trailing)
                    }.font(.body)
                }
                Text(String(localized: "Fans are controlled by macOS.")).font(.subheadline).foregroundStyle(.tertiary)
            } else { Text(String(localized: "No fans reported.")).font(.subheadline).foregroundStyle(.secondary) }
        case (.sensors, "temperatures"):
            if let s = live.sensors {
                let favorites = s.readings.filter { model.settings.sensors.favoriteSensorIDs.contains($0.id) && $0.kind == .temperature }
                let groups = Dictionary(grouping: s.readings.filter { $0.kind == .temperature && $0.isLabelValidated }, by: \.group)
                ForEach(favorites) { r in DetailRow(label: r.name, value: f.sensor(r)) }
                ForEach(SensorGroup.allCases, id: \.self) { group in
                    if let readings = groups[group] { DetailRow(label: String(localized: "\(group.displayName) (max)"), value: f.temperature(readings.map(\.value).max())) }
                }
            }
        case (.sensors, "power"):
            if let s = live.sensors {
                ForEach(s.readings.filter { $0.kind == .power || $0.kind == .frequency }) { r in DetailRow(label: r.name, value: f.sensor(r)) }
            }
        // Power
        case (.power, "battery"):
            if let power = live.power {
                if let b = power.battery {
                    HStack(spacing: 18) {
                        RingGauge(fraction: b.percentage, tint: b.percentage < 0.2 ? Palette.orange : Palette.green, lineWidth: 6, label: DeckFormat.percent(b.percentage)).frame(width: 58, height: 58)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(b.state.displayName).fontWeight(.medium)
                            if let tte = b.timeToEmpty { Text(String(localized: "\(DeckFormat.duration(tte)) remaining")).foregroundStyle(.secondary) }
                            if let ttf = b.timeToFull { Text(String(localized: "\(DeckFormat.duration(ttf)) until full")).foregroundStyle(.secondary) }
                            if let reason = b.notChargingReason { Text(reason).font(.subheadline).foregroundStyle(.secondary) }
                            Text(String(localized: "Energy mode: \(power.energyMode.displayName)")).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Label(String(localized: "Running on \(power.source.displayName.lowercased())"), systemImage: "powerplug")
                }
            } else { waiting }
        case (.power, "history"):
            HistoryChart(specs: [SeriesSpec(key: .batteryLevel, label: String(localized: "Charge"), color: Palette.green)], range: .twelveHours, height: 60, format: { DeckFormat.percent($0) })
        case (.power, "adapter"):
            if let adapter = live.power?.adapter {
                DetailRow(label: adapter.name ?? String(localized: "Adapter"), value: adapter.watts.map { DeckFormat.watts($0, decimals: 0) } ?? "–")
                if let input = live.power?.adapterInputWatts.value { DetailRow(label: String(localized: "Drawing"), value: DeckFormat.watts(input)) }
            } else { Text(String(localized: "Not connected.")).font(.subheadline).foregroundStyle(.secondary) }
        case (.power, "health"):
            if let b = live.power?.battery {
                DetailRow(label: String(localized: "Maximum capacity"), value: b.healthFraction.map { DeckFormat.percent(min(1, $0)) } ?? "–")
                DetailRow(label: String(localized: "Cycle count"), value: b.cycleCount.map(String.init) ?? "–")
            }
        case (.power, "accessories"):
            if model.settings.accessoryMonitoring {
                ForEach(live.accessories?.accessories ?? []) { a in
                    DetailRow(label: a.name, value: a.levels.values.map { DeckFormat.percent($0) }.joined(separator: " / "), monospaced: true)
                }
                if live.accessories?.accessories.isEmpty ?? true { Text(String(localized: "No accessories reporting.")).font(.subheadline).foregroundStyle(.secondary) }
            } else {
                Text(String(localized: "Off. Turn on in Power.")).font(.subheadline).foregroundStyle(.secondary)
            }
        // Weather
        case (.weather, _):
            WeatherMenuSection(sectionID: sectionID)
        // Time
        case (.time, "calendar"):
            let sections = model.settings.instruments.first { $0.id == configID }?.sections ?? []
            CalendarPanel(showsHero: true, showsAgenda: true,
                          showsSun: sections.contains { $0.id == "sun" && $0.isVisible },
                          showsMoon: sections.contains { $0.id == "moon" && $0.isVisible })
        case (.time, "events"):
            if model.calendarEvents.isEmpty { Text(String(localized: "Nothing coming up.")).font(.subheadline).foregroundStyle(.secondary) }
            ForEach(model.calendarEvents.prefix(5)) { EventRow(event: $0) }
        case (.time, "worldClocks"):
            TimelineView(.everyMinute) { context in
                VStack(spacing: 6) {
                    ForEach(model.settings.time.worldClocks) { WorldClockRow(clock: $0, now: context.date, use24Hour: model.settings.time.clocks.first?.use24Hour) }
                }
            }
        case (.time, "sun"):
            if let place = model.settings.astronomyPlace {
                let zone = place.timeZone
                let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone)
                let sun = AstronomyCache.sunTimes(place, on: Date())
                DetailRow(label: String(localized: "Sunrise · \(place.name)"), value: sun.sunrise?.formatted(style) ?? "–")
                DetailRow(label: String(localized: "Sunset"), value: sun.sunset?.formatted(style) ?? "–")
                DetailRow(label: String(localized: "Golden hour"), value: sun.goldenHourEvening.map { "\($0.start.formatted(style))–\($0.end.formatted(style))" } ?? "–")
            }
        case (.time, "moon"):
            // Phase and illumination are the same everywhere; rise and set need a place.
            let phase = Astronomy.moonPhase(at: Date())
            HStack {
                Label(phase.name.displayName, systemImage: phase.name.symbolName)
                Spacer()
                Text(DeckFormat.percent(phase.illumination)).monospacedDigit()
            }.font(.body)
            if let place = model.settings.astronomyPlace {
                let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: place.timeZone)
                let moon = AstronomyCache.moonInfo(place, at: Date())
                DetailRow(label: String(localized: "Moonrise / set"), value: "\(moon.moonrise?.formatted(style) ?? "–") / \(moon.moonset?.formatted(style) ?? "–")")
            }
        // Combined
        case (.combined, "elements"):
            CombinedMenuElements(configID: configID, openDetail: openDetail)
        default:
            EmptyView()
        }
    }


    private var waiting: some View {
        HStack { ProgressView().controlSize(.small); Text(String(localized: "Collecting…")).foregroundStyle(.secondary) }
    }
}

private struct WeatherMenuSection: View {
    @Environment(AppModel.self) private var model
    var sectionID: String

    var body: some View {
        let f = UnitFormatter(units: model.settings.units)
        if !model.settings.weather.enabled {
            Text(String(localized: "Weather is off. Turn it on in the Weather section.")).font(.subheadline).foregroundStyle(.secondary)
        } else if let location = model.weatherLocations.first, let report = model.live.weather?.reports[location.id] {
            switch sectionID {
            case "current":
                HStack(spacing: 14) {
                    WeatherSymbol(condition: report.current.condition, isDay: report.current.isDay).font(.system(size: 34))
                    VStack(alignment: .leading) {
                        Text(location.name).fontWeight(.medium)
                        Text(f.weatherTemperature(report.current.temperature)).font(.metric(.title))
                        Text(report.current.condition.displayName).foregroundStyle(.secondary)
                    }
                }
                if report.isStale(now: Date()) { AvailabilityNote(availability: .unavailable(String(localized: "Out of date")), compact: true) }
            case "hourly":
                HStack(spacing: 0) {
                    ForEach(report.hourly.prefix(6)) { hour in
                        VStack(spacing: 3) {
                            Text(hour.time.formatted(Date.FormatStyle(timeZone: location.timeZone).hour())).font(.subheadline).foregroundStyle(.secondary)
                            WeatherSymbol(condition: hour.condition, isDay: hour.isDay)
                            Text(f.weatherTemperature(hour.temperature)).font(.subheadline.monospacedDigit())
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            case "daily":
                ForEach(report.daily.prefix(5)) { day in
                    HStack {
                        Text(day.date.formatted(Date.FormatStyle(timeZone: location.timeZone).weekday(.abbreviated))).frame(width: 44, alignment: .leading)
                        WeatherSymbol(condition: day.condition, isDay: true).frame(width: 22)
                        Spacer()
                        Text("\(f.weatherTemperature(day.low)) / \(f.weatherTemperature(day.high))").font(.body.monospacedDigit())
                    }.font(.body)
                }
            case "alerts":
                if report.alerts.isEmpty {
                    Text(report.alertCoverage == NWSAlertProvider.source ? String(localized: "No active alerts.") : String(localized: "No alert feed for this region.")).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(report.alerts) { alert in Label(alert.event, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.red) }
                }
                Text(report.attribution).font(.subheadline).foregroundStyle(.tertiary)
            default:
                EmptyView()
            }
        } else if sectionID == "current" {
            Text(model.weatherLocations.isEmpty ? String(localized: "Add a place in the Weather section.") : String(localized: "Loading forecast…"))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct CombinedMenuElements: View {
    @Environment(AppModel.self) private var model
    var configID: UUID
    var openDetail: (DeckSection) -> Void

    var body: some View {
        let elements = model.settings.instruments.first { $0.id == configID }?.elements.filter(\.showInMenu) ?? []
        if elements.isEmpty {
            Text(String(localized: "No elements are set to appear in this menu.")).font(.subheadline).foregroundStyle(.secondary)
        }
        VStack(spacing: 10) {
            ForEach(elements) { element in
                let value = StatusValueResolver.value(for: element.metric, model: model, history: model.statusHistory)
                Button {
                    openDetail(section(for: element.metric))
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: value.symbolName).frame(width: 18).foregroundStyle(Color(nsColor: value.tint))
                        Text(element.metric.displayName)
                        Spacer()
                        if !value.history.isEmpty {
                            SparklineShape(values: value.history).stroke(Color(nsColor: value.tint), lineWidth: 1.2).frame(width: 60, height: 16)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(value.primary).font(.body.monospacedDigit())
                            if let secondary = value.secondary { Text(secondary).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(value.accessibility)
            }
        }
    }

    private func section(for metric: CombinedMetric) -> DeckSection {
        switch metric.domain {
        case .cpu, .gpu: .compute
        case .memory: .memory
        case .disks: .disks
        case .network, .latency: .network
        case .sensors: .sensors
        case .power: .power
        case .weather: .weather
        default: .time
        }
    }
}

nonisolated struct SparklineShape: Shape {
    var values: [Double]
    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        for (index, value) in values.enumerated() {
            let point = CGPoint(x: rect.minX + rect.width * CGFloat(index) / CGFloat(values.count - 1),
                                y: rect.maxY - rect.height * CGFloat(min(1, max(0, value))))
            index == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }
}
