import StatDeckCore
import SwiftUI

struct SensorsView: View {
    /// The Mac's model identifier never changes; read it once, not on every render.
    private static let modelID = Sysctl.string("hw.model") ?? "unknown"

    @Environment(AppModel.self) private var model
    @Binding var search: String
    @State private var showFanControlInfo = false

    var body: some View {
        let f = UnitFormatter(units: model.settings.units, temperatureDecimals: model.settings.sensors.temperatureDecimals)
        let range = model.settings.general.chartRange
        DetailScroll {
            if let sensors = model.live.sensors {
                header(sensors, f)
                fans(sensors, range: range)
                DeckPanel(String(localized: "Thermal history"), accessory: { ModuleIntervalMenu(domain: .sensors) }) {
                    HistoryChart(specs: [SeriesSpec(key: .socTemperature, label: String(localized: "Hottest SoC sensor"), color: Palette.orange, showsEnvelope: true)]
                                 + favoriteSpecs(sensors),
                                 range: range, yDomain: .range(20, 110), format: { f.temperature($0) })
                }
                if model.settings.sensors.detailLevel == .simple {
                    simple(sensors, f)
                } else {
                    detailed(sensors, f)
                }
                providers(sensors)
            } else {
                DeckStateView(state: model.isPaused ? .paused : .loading)
            }
        }
    }

    private func favoriteSpecs(_ sensors: SensorSnapshot) -> [SeriesSpec] {
        let colors: [Color] = [Palette.blue, Palette.purple, Palette.green]
        return sensors.readings.filter { model.settings.sensors.favoriteSensorIDs.contains($0.id) && $0.kind == .temperature }
            .prefix(3).enumerated().map { index, reading in
                SeriesSpec(key: .sensor(reading.id), label: reading.name, color: colors[index % colors.count], dashed: true, filled: false)
            }
    }

    private func header(_ sensors: SensorSnapshot, _ f: UnitFormatter) -> some View {
        HStack(alignment: .top, spacing: 28) {
            MetricReadout(title: String(localized: "Hottest SoC sensor"),
                          value: sensors.socHotspot.value.map { f.temperatureParts($0) } ?? FormattedValue(number: "–", unit: ""),
                          tint: sensors.socHotspot.value.map { Palette.temperature($0) } ?? .secondary,
                          detail: String(localized: "of \(sensors.readings.filter { $0.rawKey.range(of: "pmu tdie", options: [.anchored, .caseInsensitive]) != nil }.count) die sensors"))
            if let system = sensors.systemPowerWatts.value {
                MetricReadout(title: String(localized: "System power"), value: FormattedValue(number: system.formatted(.number.precision(.fractionLength(1))), unit: "W"),
                              tint: Palette.purple)
            }
            if let thermal = model.live.power?.thermalState {
                MetricReadout(title: String(localized: "Thermal state"), value: FormattedValue(number: thermal.displayName, unit: ""),
                              tint: thermal == .nominal ? Palette.green : Palette.orange)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Picker(String(localized: "Detail"), selection: Binding(get: { model.settings.sensors.detailLevel },
                                                                       set: { v in model.update { $0.sensors.detailLevel = v } })) {
                    ForEach(DetailLevel.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .accessibilityIdentifier("sensors.detailLevel")
                Picker(String(localized: "Temperature unit"), selection: Binding(get: { model.settings.units.temperature },
                                                                                 set: { v in model.update { $0.units.temperature = v } })) {
                    Text("°C").tag(TemperatureUnit.celsius); Text("°F").tag(TemperatureUnit.fahrenheit)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
    }

    private func fans(_ sensors: SensorSnapshot, range: HistoryRange) -> some View {
        DeckPanel(String(localized: "Fans"), accessory: {
            Button(String(localized: "Fan control…")) { showFanControlInfo = true }
                .accessibilityIdentifier("sensors.fanControl")
                .popover(isPresented: $showFanControlInfo, arrowEdge: .bottom) { FanControlUnavailableView(fanCount: sensors.fans.count).padding(18).frame(width: 420) }
        }) {
            if sensors.fans.isEmpty {
                DeckStateView(state: .unsupported(String(localized: "This Mac has no fans, or they don't report to the System Management Controller.")))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(sensors.fans) { fan in
                        HStack(spacing: 14) {
                            Image(systemName: "fan").foregroundStyle(Palette.blue)
                            Text(fan.name).fontWeight(.medium).frame(width: 60, alignment: .leading)
                            UsageBar(fraction: fan.fraction ?? 0, tint: Palette.blue)
                            Text(DeckFormat.rpm(fan.rpm)).font(.body.monospacedDigit()).frame(width: 90, alignment: .trailing)
                            Text(fan.minimumRPM.flatMap { lo in fan.maximumRPM.map { hi in "\(Int(lo))–\(Int(hi))" } } ?? "").font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                            Text(fan.isSystemControlled ? String(localized: "Automatic") : String(localized: "Manual (another app)"))
                                .font(.subheadline).foregroundStyle(fan.isSystemControlled ? Color.secondary : Palette.orange)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    HistoryChart(specs: sensors.fans.prefix(4).enumerated().map { index, fan in
                        SeriesSpec(key: .fan(fan.id), label: fan.name, color: index == 0 ? Palette.blue : Palette.purple, dashed: index > 0, filled: index == 0)
                    }, range: range, yDomain: .automatic(minimumMax: 3000), height: 90, format: { DeckFormat.rpm($0) })
                }
            }
        }
    }

    private func matches(_ reading: SensorReading) -> Bool {
        search.isEmpty || reading.name.localizedCaseInsensitiveContains(search) || reading.rawKey.localizedCaseInsensitiveContains(search)
    }

    private func simple(_ sensors: SensorSnapshot, _ f: UnitFormatter) -> some View {
        let temps = sensors.readings.filter { $0.kind == .temperature && $0.isLabelValidated }
        let groups = Dictionary(grouping: temps, by: \.group)
        let favorites = sensors.readings.filter { model.settings.sensors.favoriteSensorIDs.contains($0.id) }
        return VStack(alignment: .leading, spacing: 22) {
            if !favorites.isEmpty {
                DeckPanel(String(localized: "Favorites")) {
                    SensorTable(readings: favorites.filter(matches), formatter: f, showSource: false)
                }
            }
            DeckPanel(String(localized: "Temperatures by area"), subtitle: String(localized: "Switch to Detailed to see every sensor.")) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(SensorGroup.allCases, id: \.self) { group in
                        if let readings = groups[group], !readings.isEmpty {
                            let values = readings.map(\.value)
                            HStack {
                                Text(group.displayName).fontWeight(.medium).frame(width: 140, alignment: .leading)
                                UsageBar(fraction: min(1, max(0, ((values.max() ?? 0) - 20) / 90)), tint: Palette.temperature(values.max() ?? 0))
                                Text(String(localized: "avg \(f.temperature(values.reduce(0, +) / Double(values.count)))")).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                Text(String(localized: "max \(f.temperature(values.max()))")).font(.body.monospacedDigit()).frame(width: 90, alignment: .trailing)
                                Text(String(localized: "\(readings.count) sensors")).font(.subheadline).foregroundStyle(.tertiary).frame(width: 80, alignment: .trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            DeckPanel(String(localized: "Power")) {
                SensorTable(readings: sensors.readings.filter { ($0.kind == .power || $0.kind == .frequency) && matches($0) }, formatter: f, showSource: true)
                AvailabilityNote(availability: sensors.cpuPowerWatts.availability)
            }
        }
    }

    private func detailed(_ sensors: SensorSnapshot, _ f: UnitFormatter) -> some View {
        let hidden = Set(model.settings.sensors.hiddenSensorIDs)
        return VStack(alignment: .leading, spacing: 22) {
            HStack {
                Toggle(String(localized: "Show unidentified SMC keys"), isOn: Binding(get: { model.settings.sensors.showUnidentifiedKeys },
                                                                                     set: { v in model.update { $0.sensors.showUnidentifiedKeys = v } }))
                    .toggleStyle(.checkbox)
                    .help(String(localized: "Lists raw SMC temperature and power keys by their codes. Their meaning is not documented for this Mac, so they are never given names."))
                Spacer()
                Stepper(String(localized: "Decimals: \(model.settings.sensors.temperatureDecimals)"),
                        value: Binding(get: { model.settings.sensors.temperatureDecimals }, set: { v in model.update { $0.sensors.temperatureDecimals = v } }), in: 0...2)
                    .fixedSize()
                if !hidden.isEmpty {
                    Button(String(localized: "Show \(hidden.count) hidden sensors")) { model.update { $0.sensors.hiddenSensorIDs = [] } }
                        .accessibilityIdentifier("sensors.resetHidden")
                }
            }
            ForEach(SensorKind.allCases.filter { $0 != .fan }, id: \.self) { kind in
                let readings = sensors.readings.filter { $0.kind == kind && !hidden.contains($0.id) && matches($0) }
                if !readings.isEmpty {
                    DeckPanel(kind.displayName, subtitle: String(localized: "\(readings.count) readings")) {
                        SensorTable(readings: readings, formatter: f, showSource: true)
                    }
                }
            }
        }
    }

    private func providers(_ sensors: SensorSnapshot) -> some View {
        let modelID = Self.modelID
        return DeckPanel(String(localized: "Sensor providers"), subtitle: String(localized: "Each provider is read independently; a failure in one never affects the others.")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sensors.providers) { provider in
                    HStack(alignment: .firstTextBaseline) {
                        Text(provider.source.displayName).frame(width: 220, alignment: .leading)
                        Text(provider.availability.label).foregroundStyle(provider.availability.isUsable ? Palette.green : .secondary)
                        Text(String(localized: "\(provider.readingCount) readings")).font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                    }
                    if let note = provider.availability.explanation { Text(note).font(.subheadline).foregroundStyle(.secondary) }
                }
                Divider()
                DetailRow(label: String(localized: "This Mac"), value: modelID)
                Text(SensorCompatibility.verifiedModels[modelID] ?? String(localized: "This model is not in StatDeck's verified table yet. Values are still validated against physical ranges, and unknown keys are never named."))
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SensorTable: View {
    @Environment(AppModel.self) private var model
    var readings: [SensorReading]
    var formatter: UnitFormatter
    var showSource: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(readings) { reading in
                HStack(spacing: 8) {
                    Button {
                        model.update { settings in
                            if let index = settings.sensors.favoriteSensorIDs.firstIndex(of: reading.id) { settings.sensors.favoriteSensorIDs.remove(at: index) }
                            else { settings.sensors.favoriteSensorIDs.append(reading.id) }
                        }
                    } label: {
                        Image(systemName: isFavorite(reading) ? "star.fill" : "star").foregroundStyle(isFavorite(reading) ? Palette.orange : .secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(isFavorite(reading) ? String(localized: "Remove \(reading.name) from favorites") : String(localized: "Add \(reading.name) to favorites"))
                    Text(reading.name).foregroundStyle(reading.isLabelValidated ? .primary : .secondary).lineLimit(1)
                    if showSource {
                        Text(verbatim: reading.rawKey).font(.subheadline.monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if reading.note?.isEmpty == false {
                        Image(systemName: "info.circle").font(.subheadline).foregroundStyle(.tertiary).help(reading.note ?? "")
                    }
                    Text(formatter.sensor(reading)).font(.body.monospacedDigit()).frame(minWidth: 70, alignment: .trailing)
                    Button {
                        model.update { $0.sensors.hiddenSensorIDs.append(reading.id) }
                    } label: { Image(systemName: "eye.slash") }
                        .buttonStyle(.borderless)
                        .help(String(localized: "Hide this sensor"))
                        .accessibilityLabel(String(localized: "Hide \(reading.name)"))
                }
                .font(.body)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func isFavorite(_ reading: SensorReading) -> Bool { model.settings.sensors.favoriteSensorIDs.contains(reading.id) }
}

/// Fan control is not offered in this build. This explains exactly why, instead of
/// showing a slider that does nothing.
struct FanControlUnavailableView: View {
    var fanCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "Fan control is unavailable"), systemImage: "fan.badge.automatic")
                .font(.headline)
            Text(FanControlPolicy.unavailabilityReason(hasDeveloperIDSignature: false, helperInstalled: false, fanCount: fanCount) ?? "")
                .fixedSize(horizontal: false, vertical: true)
            Text(String(localized: "What StatDeck would require before offering it:")).font(.body.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "• A Developer ID–signed build and a helper installed with your explicit approval."))
                Text(String(localized: "• The helper verifying StatDeck's signature on every connection and accepting only typed fan requests."))
                Text(String(localized: "• Speeds never below Apple's automatic minimum, with smooth ramping and a return to automatic on quit, sleep, crash or overheating."))
            }
            .font(.body)
            .foregroundStyle(.secondary)
            Text(String(localized: "Your fans are currently controlled by macOS, which is always safe."))
                .font(.body)
                .foregroundStyle(Palette.green)
        }
    }
}
