import AppKit
import StatDeckCore

/// The values one status element needs, resolved from live data. Keeping this separate
/// from drawing makes the renderer a pure function of (display, values).
struct StatusValue {
    var label: String
    var primary: String           // main text, e.g. "37%"
    var secondary: String?        // second line / outbound rate
    var fraction: Double?         // 0...1 for bars, rings, dots
    var fractions: [Double] = []  // multiple bars (clusters or cores)
    var calendarDay: Int?         // Icon mode draws a calendar page with this day instead of a symbol
    var history: [Double] = []    // normalised 0...1 recent values
    var secondaryHistory: [Double] = []
    var tint: NSColor
    var secondaryTint: NSColor?
    var symbolName: String
    var widthSample: String       // widest possible primary text for stable width
    var secondaryWidthSample: String?
    var accessibility: String
    var isUnavailable = false
    var arrowsActive: (up: Bool, down: Bool) = (false, false)
    /// Stacked mode shows ↑/↓ only when the two lines are directional rates.
    var isDirectional = false
}

@MainActor
enum StatusValueResolver {
    static let blue = Palette.blueNS
    static let green = Palette.greenNS
    static let orange = Palette.orangeNS
    static let red = Palette.redNS
    static let purple = Palette.purpleNS

    static func loadColor(_ f: Double) -> NSColor { f < 0.6 ? Palette.accentNS : (f < 0.85 ? orange : red) }

    static func value(for kind: InstrumentKind, model: AppModel, history: StatusHistory) -> StatusValue {
        let live = model.live
        let formatter = UnitFormatter(units: model.settings.units)
        let prefs = model.settings.units
        let unavailable = String(localized: "unavailable")
        switch kind {
        case .cpu:
            guard let cpu = live.cpu else { return placeholder(kind, label: "CPU", sample: DeckFormat.widestSample(for: .percent, preferences: prefs)) }
            return StatusValue(label: "CPU", primary: formatter.percent(cpu.total), secondary: nil, fraction: cpu.total,
                               fractions: cpu.clusters.map(\.usage), history: history.values(.cpuTotal), tint: loadColor(cpu.total),
                               symbolName: "cpu", widthSample: DeckFormat.widestSample(for: .percent, preferences: prefs),
                               accessibility: String(localized: "CPU \(formatter.percent(cpu.total))"))
        case .gpu:
            guard let util = live.gpu?.primary?.utilization.value else {
                return placeholder(kind, label: "GPU", sample: DeckFormat.widestSample(for: .percent, preferences: prefs), unavailable: live.gpu != nil)
            }
            return StatusValue(label: "GPU", primary: formatter.percent(util), secondary: nil, fraction: util,
                               history: history.values(.gpuUtilization), tint: Palette.purpleNS, symbolName: "rectangle.3.group",
                               widthSample: DeckFormat.widestSample(for: .percent, preferences: prefs),
                               accessibility: String(localized: "GPU \(formatter.percent(util))"))
        case .memory:
            guard let memory = live.memory else { return placeholder(kind, label: "MEM", sample: DeckFormat.widestSample(for: .percent, preferences: prefs)) }
            // Text shows how much memory is used; rings, bars, dots and graphs show pressure,
            // which is what actually predicts slowdowns (compressed memory counts as "used").
            let tint = memory.pressure == .normal ? green : (memory.pressure == .warning ? orange : red)
            return StatusValue(label: "MEM", primary: formatter.percent(memory.usedFraction), secondary: memory.pressure.displayName,
                               fraction: memory.pressureLevel, history: history.values(.memoryPressure),
                               tint: tint, symbolName: "memorychip", widthSample: DeckFormat.widestSample(for: .percent, preferences: prefs),
                               secondaryWidthSample: MemoryPressure.critical.displayName,
                               accessibility: String(localized: "Memory \(formatter.percent(memory.usedFraction)) used, pressure \(memory.pressure.displayName)"))
        case .disks:
            guard let root = live.disks?.volumes.first(where: \.isRootVolume) else {
                return placeholder(kind, label: "SSD", sample: DeckFormat.widestSample(for: .percent, preferences: prefs))
            }
            let read = live.disks?.readBytesPerSecond ?? 0, write = live.disks?.writeBytesPerSecond ?? 0
            return StatusValue(label: "SSD", primary: formatter.percent(root.usedFraction), secondary: formatter.bytes(root.free),
                               fraction: root.usedFraction, history: history.values(.diskRead), secondaryHistory: history.values(.diskWrite),
                               tint: Palette.nsColor(for: Palette.freeSpace(root.freeFraction)), secondaryTint: orange, symbolName: "internaldrive",
                               widthSample: DeckFormat.widestSample(for: .percent, preferences: prefs),
                               secondaryWidthSample: DeckFormat.widestSample(for: .bytes, preferences: prefs),
                               accessibility: String(localized: "Startup disk \(formatter.percent(root.usedFraction)) used, \(formatter.bytes(root.free)) free"),
                               arrowsActive: (write > 4096, read > 4096))
        case .network:
            guard let net = live.network else {
                return placeholder(kind, label: "NET", sample: DeckFormat.widestSample(for: .rate, preferences: prefs))
            }
            let rates = networkRates(net, settings: model.settings.network)
            return StatusValue(label: "NET", primary: formatter.rate(rates.in), secondary: formatter.rate(rates.out),
                               fraction: nil, history: history.values(.networkIn), secondaryHistory: history.values(.networkOut),
                               tint: blue, secondaryTint: orange, symbolName: "arrow.up.arrow.down",
                               widthSample: DeckFormat.widestSample(for: .rate, preferences: prefs),
                               secondaryWidthSample: DeckFormat.widestSample(for: .rate, preferences: prefs),
                               accessibility: String(localized: "Download \(formatter.rate(rates.in)), upload \(formatter.rate(rates.out))"),
                               isUnavailable: net.reachability == .offline,
                               arrowsActive: (rates.out > 1024, rates.in > 1024), isDirectional: true)
        case .sensors:
            guard let hot = live.sensors?.socHotspot.value else {
                return placeholder(kind, label: "SOC", sample: DeckFormat.widestSample(for: .temperature, preferences: prefs), unavailable: live.sensors != nil)
            }
            let fan = live.sensors?.fans.first
            return StatusValue(label: "SOC", primary: formatter.temperature(hot), secondary: fan.map { DeckFormat.rpm($0.rpm) },
                               fraction: min(1, max(0, (hot - 20) / 90)), history: history.values(.socTemperature),
                               tint: Palette.nsColor(for: Palette.temperature(hot)), symbolName: "thermometer.medium",
                               widthSample: DeckFormat.widestSample(for: .temperature, preferences: prefs),
                               secondaryWidthSample: fan == nil ? nil : DeckFormat.widestSample(for: .rpm, preferences: prefs),
                               accessibility: String(localized: "Hottest SoC sensor \(formatter.temperature(hot))"))
        case .power:
            guard let power = live.power else { return placeholder(kind, label: "BAT", sample: "100%") }
            guard let battery = power.battery else {
                let watts = power.systemPowerWatts.value
                return StatusValue(label: "PWR", primary: watts.map { DeckFormat.watts($0, decimals: 0) } ?? "AC", secondary: nil, fraction: nil,
                                   tint: blue, symbolName: "powerplug", widthSample: "188 W",
                                   accessibility: String(localized: "On power adapter"))
            }
            let symbol = batterySymbol(battery)
            let time = battery.timeToEmpty ?? battery.timeToFull
            let tint: NSColor = battery.state == .charging ? green : (battery.percentage < 0.1 ? red : (battery.percentage < 0.2 ? orange : blue))
            return StatusValue(label: "BAT", primary: DeckFormat.percent(battery.percentage), secondary: time.map { DeckFormat.duration($0) },
                               fraction: battery.percentage, history: history.values(.batteryLevel), tint: tint, symbolName: symbol,
                               widthSample: "100%", secondaryWidthSample: "88 h 88 m",
                               accessibility: String(localized: "Battery \(DeckFormat.percent(battery.percentage)), \(battery.state.displayName)"))
        case .weather:
            let location = model.weatherLocations.first
            guard let location, let report = live.weather?.reports[location.id] else {
                return placeholder(kind, label: "WX", sample: "-88°", unavailable: model.settings.weather.enabled)
            }
            return StatusValue(label: location.name, primary: formatter.weatherTemperature(report.current.temperature),
                               secondary: report.current.condition.displayName, fraction: nil,
                               history: normalise(report.hourly.prefix(24).map(\.temperature)),
                               tint: blue, symbolName: report.current.condition.symbolName(isDay: report.current.isDay),
                               widthSample: "-88°", secondaryWidthSample: WeatherCondition.freezingDrizzle.displayName,
                               accessibility: String(localized: "\(location.name): \(formatter.weatherTemperature(report.current.temperature)), \(report.current.condition.displayName)"),
                               isUnavailable: report.isStale(now: Date()))
        case .time, .combined:
            return StatusValue(label: "", primary: "", secondary: nil, fraction: nil, tint: blue, symbolName: kind.symbolName,
                               widthSample: "", accessibility: unavailable)
        }
    }

    static func value(for metric: CombinedMetric, model: AppModel, history: StatusHistory) -> StatusValue {
        let formatter = UnitFormatter(units: model.settings.units)
        switch metric {
        case .cpuTotal: return relabel(value(for: .cpu, model: model, history: history), metric)
        case .gpuUtilization: return relabel(value(for: .gpu, model: model, history: history), metric)
        case .memoryUsed:
            // The Memory instrument draws pressure; this metric is explicitly about used memory.
            var v = relabel(value(for: .memory, model: model, history: history), metric)
            v.fraction = model.live.memory?.usedFraction
            v.history = history.values(.memoryUsed)
            return v
        case .memoryPressure:
            guard let m = model.live.memory else { return placeholder(.memory, label: metric.shortLabel, sample: "100%") }
            return StatusValue(label: metric.shortLabel, primary: m.pressure.displayName, secondary: nil, fraction: m.pressureLevel,
                               history: history.values(.memoryPressure), tint: Palette.nsColor(for: Palette.pressure(m.pressure)), symbolName: "memorychip",
                               widthSample: MemoryPressure.critical.displayName, accessibility: String(localized: "Memory pressure \(m.pressure.displayName)"))
        case .diskFree:
            var v = value(for: .disks, model: model, history: history)
            if let root = model.live.disks?.volumes.first(where: \.isRootVolume) {
                v.primary = formatter.bytes(root.free)
                v.widthSample = DeckFormat.widestSample(for: .bytes, preferences: model.settings.units)
            }
            return relabel(v, metric)
        case .diskActivity:
            let read = model.live.disks?.readBytesPerSecond ?? 0, write = model.live.disks?.writeBytesPerSecond ?? 0
            return StatusValue(label: metric.shortLabel, primary: formatter.diskRate(read), secondary: formatter.diskRate(write), fraction: nil,
                               history: history.values(.diskRead), secondaryHistory: history.values(.diskWrite), tint: blue, secondaryTint: orange,
                               symbolName: "internaldrive", widthSample: DeckFormat.widestSample(for: .rate, preferences: model.settings.units),
                               secondaryWidthSample: DeckFormat.widestSample(for: .rate, preferences: model.settings.units),
                               accessibility: String(localized: "Disk read \(formatter.diskRate(read)), write \(formatter.diskRate(write))"),
                               arrowsActive: (write > 4096, read > 4096), isDirectional: true)
        case .networkIn:
            var v = value(for: .network, model: model, history: history)
            v.secondary = nil; v.secondaryHistory = []
            return relabel(v, metric)
        case .networkOut:
            var v = value(for: .network, model: model, history: history)
            v.primary = v.secondary ?? "–"; v.secondary = nil; v.history = v.secondaryHistory; v.secondaryHistory = []; v.tint = orange
            return relabel(v, metric)
        case .networkBoth: return relabel(value(for: .network, model: model, history: history), metric)
        case .socTemperature: return relabel(value(for: .sensors, model: model, history: history), metric)
        case .fanSpeed:
            guard let fan = model.live.sensors?.fans.first else { return placeholder(.sensors, label: metric.shortLabel, sample: DeckFormat.widestSample(for: .rpm, preferences: model.settings.units), unavailable: model.live.sensors != nil) }
            return StatusValue(label: metric.shortLabel, primary: DeckFormat.rpm(fan.rpm), secondary: nil, fraction: fan.fraction,
                               history: history.values(.fan(fan.id)), tint: blue, symbolName: "fan", widthSample: DeckFormat.widestSample(for: .rpm, preferences: model.settings.units),
                               accessibility: String(localized: "Fan \(DeckFormat.rpm(fan.rpm))"))
        case .systemPower:
            guard let watts = model.live.sensors?.systemPowerWatts.value ?? model.live.power?.systemPowerWatts.value else {
                return placeholder(.power, label: metric.shortLabel, sample: DeckFormat.widestSample(for: .watts, preferences: model.settings.units), unavailable: model.live.sensors != nil)
            }
            return StatusValue(label: metric.shortLabel, primary: DeckFormat.watts(watts), secondary: nil, fraction: nil,
                               history: history.values(.systemPower), tint: orange, symbolName: "bolt", widthSample: DeckFormat.widestSample(for: .watts, preferences: model.settings.units),
                               accessibility: String(localized: "System power \(DeckFormat.watts(watts))"))
        case .battery: return relabel(value(for: .power, model: model, history: history), metric)
        case .weatherTemperature: return value(for: .weather, model: model, history: history)
        case .clock:
            let text = Date().formatted(date: .omitted, time: .shortened)
            return StatusValue(label: "", primary: text, secondary: nil, fraction: nil, tint: blue, symbolName: "clock",
                               widthSample: "88:88 AM", accessibility: text)
        case .latency:
            guard let result = model.live.latency?.results.first, let ms = result.roundTripMs else {
                return placeholder(.network, label: metric.shortLabel, sample: DeckFormat.widestSample(for: .milliseconds, preferences: model.settings.units), unavailable: model.live.latency != nil)
            }
            return StatusValue(label: metric.shortLabel, primary: DeckFormat.milliseconds(ms), secondary: nil, fraction: nil,
                               history: history.values(.latency(result.target)), tint: ms < 50 ? green : (ms < 150 ? orange : red),
                               symbolName: "stopwatch", widthSample: DeckFormat.widestSample(for: .milliseconds, preferences: model.settings.units),
                               accessibility: String(localized: "Latency \(DeckFormat.milliseconds(ms))"))
        }
    }

    static func networkRates(_ net: NetworkSnapshot, settings: NetworkSettings) -> (in: Double, out: Double) {
        switch settings.rateSource {
        case .aggregate: return (net.inBytesPerSecond, net.outBytesPerSecond)
        case .primary:
            guard let primary = net.primary else { return (net.inBytesPerSecond, net.outBytesPerSecond) }
            return (primary.inBytesPerSecond, primary.outBytesPerSecond)
        case .specific:
            guard let name = settings.specificInterface, let interface = net.interfaces.first(where: { $0.bsdName == name }) else { return (0, 0) }
            return (interface.inBytesPerSecond, interface.outBytesPerSecond)
        }
    }

    static func batterySymbol(_ battery: BatteryInfo) -> String {
        if battery.state == .charging { return "battery.100percent.bolt" }
        switch battery.percentage {
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private static func relabel(_ value: StatusValue, _ metric: CombinedMetric) -> StatusValue {
        var copy = value
        copy.label = metric.shortLabel
        return copy
    }

    private static func placeholder(_ kind: InstrumentKind, label: String, sample: String, unavailable: Bool = false) -> StatusValue {
        StatusValue(label: label, primary: "–", secondary: nil, fraction: nil, tint: .secondaryLabelColor, symbolName: kind.symbolName,
                    widthSample: sample, accessibility: unavailable ? String(localized: "\(kind.displayName) unavailable") : String(localized: "\(kind.displayName) waiting for data"),
                    isUnavailable: unavailable)
    }

    static func normalise(_ values: [Double]) -> [Double] {
        guard let lo = values.min(), let hi = values.max(), hi > lo else { return values.map { _ in 0.5 } }
        return values.map { ($0 - lo) / (hi - lo) }
    }
}

/// Short rolling buffers for menu-bar sparklines, fed from live data on each tick.
@MainActor
final class StatusHistory {
    private var buffers: [SeriesKey: RingBuffer<Double>] = [:]
    static let length = 40

    func record(_ key: SeriesKey, _ value: Double?) {
        guard let value, value.isFinite else { return }
        if buffers[key] == nil { buffers[key] = RingBuffer(capacity: Self.length) }
        buffers[key]!.append(value)
    }

    /// Values normalised to 0...1. Percent-like series are already fractions; rates are
    /// scaled to the visible peak so small activity is still legible.
    func values(_ key: SeriesKey, scale: GraphScale = .automatic) -> [Double] {
        guard let buffer = buffers[key] else { return [] }
        let raw = buffer.elements
        switch key {
        case .cpuTotal, .gpuUtilization, .memoryUsed, .memoryPressure, .batteryLevel:
            guard scale == .visiblePeak else { return raw.map { min(1, max(0, $0)) } }
            let peak = max(raw.max() ?? 1, 0.05)
            return raw.map { min(1, max(0, $0 / peak)) }
        case .socTemperature: return raw.map { min(1, max(0, ($0 - 20) / 90)) }
        default:
            // Automatic keeps a floor so idle noise stays near the baseline; visible peak
            // stretches whatever is on screen to full height.
            let peak = raw.max() ?? 1
            let floor: Double = switch key {
            case .networkIn, .networkOut: 100_000
            case .diskRead, .diskWrite: 1_000_000
            default: 1
            }
            let denominator = scale == .visiblePeak ? max(peak, 1) : max(peak, floor)
            return raw.map { $0 / denominator }
        }
    }

    /// The series a status element draws, used to re-scale per display settings.
    static func seriesKeys(for kind: InstrumentKind) -> (SeriesKey?, SeriesKey?) {
        switch kind {
        case .cpu: (.cpuTotal, nil)
        case .gpu: (.gpuUtilization, nil)
        case .memory: (.memoryPressure, nil)
        case .disks: (.diskRead, .diskWrite)
        case .network: (.networkIn, .networkOut)
        case .sensors: (.socTemperature, nil)
        case .power: (.batteryLevel, nil)
        default: (nil, nil)
        }
    }

    /// Records one point per series whose domain was just measured.
    func update(from live: LiveData, settings: DeckSettings, domains: Set<MetricDomain>) {
        if domains.contains(.cpu) { record(.cpuTotal, live.cpu?.total) }
        if domains.contains(.gpu) { record(.gpuUtilization, live.gpu?.primary?.utilization.value) }
        if domains.contains(.memory) {
            record(.memoryUsed, live.memory?.usedFraction)
            record(.memoryPressure, live.memory?.pressureLevel)
        }
        if domains.contains(.disks) {
            record(.diskRead, live.disks?.readBytesPerSecond)
            record(.diskWrite, live.disks?.writeBytesPerSecond)
        }
        if domains.contains(.network), let net = live.network {
            let rates = StatusValueResolver.networkRates(net, settings: settings.network)
            record(.networkIn, rates.in)
            record(.networkOut, rates.out)
        }
        if domains.contains(.sensors) {
            record(.socTemperature, live.sensors?.socHotspot.value)
            record(.systemPower, live.sensors?.systemPowerWatts.value)
            for fan in live.sensors?.fans ?? [] { record(.fan(fan.id), fan.rpm) }
        }
        if domains.contains(.power) { record(.batteryLevel, live.power?.battery?.percentage) }
        if domains.contains(.latency) {
            for result in live.latency?.results ?? [] { record(.latency(result.target), result.roundTripMs) }
        }
    }
}
