import Foundation

public enum AppearanceMode: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case system, light, dark
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }
}

public enum MenuDensity: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case compact, comfortable
    public var id: String { rawValue }
    public var displayName: String {
        self == .compact ? String(localized: "Compact") : String(localized: "Comfortable")
    }
}

public enum DetailLevel: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case simple, detailed
    public var id: String { rawValue }
    public var displayName: String { self == .simple ? String(localized: "Simple") : String(localized: "Detailed") }
}

public enum ProcessCPUScale: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case wholeMachine, singleCore
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .wholeMachine: String(localized: "Share of the whole Mac")
        case .singleCore: String(localized: "Share of one core (can exceed 100%)")
        }
    }
}

public enum StartingLayout: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case essential, balanced, detailed, custom
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .essential: String(localized: "Essential")
        case .balanced: String(localized: "Balanced")
        case .detailed: String(localized: "Detailed")
        case .custom: String(localized: "Custom")
        }
    }
    public var summary: String {
        switch self {
        case .essential: String(localized: "One Combined instrument with CPU, memory and network. The quietest menu bar.")
        case .balanced: String(localized: "CPU, memory, network and power as separate instruments, sampled gently.")
        case .detailed: String(localized: "Every hardware instrument, faster sampling, detailed sensor lists.")
        case .custom: String(localized: "Start from Balanced and choose each instrument yourself.")
        }
    }
}

public struct ModuleSettings: Sendable, Hashable, Codable {
    public var enabled: Bool
    public var interval: Double
    public init(enabled: Bool, interval: Double) { self.enabled = enabled; self.interval = interval }
}

public enum ClockStyle: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case digital, analogue
    public var id: String { rawValue }
    public var displayName: String { self == .digital ? String(localized: "Digital") : String(localized: "Analogue") }
}

/// A menu-bar clock built from a safe token template, e.g. "{EEE} {d} {MMM}  {time}".
public struct ClockConfig: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    public var timeZoneIdentifier: String?   // nil = system zone
    public var template: String
    public var secondLineTemplate: String?
    public var style: ClockStyle
    public var use24Hour: Bool?              // nil = follow locale
    public var showSeconds: Bool

    public init(id: UUID = UUID(), name: String, timeZoneIdentifier: String? = nil, template: String = "{EEE} {d} {MMM}  {time}",
                secondLineTemplate: String? = nil, style: ClockStyle = .digital, use24Hour: Bool? = nil, showSeconds: Bool = false) {
        self.id = id; self.name = name; self.timeZoneIdentifier = timeZoneIdentifier; self.template = template
        self.secondLineTemplate = secondLineTemplate; self.style = style; self.use24Hour = use24Hour; self.showSeconds = showSeconds
    }
}

public struct WorldClock: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var label: String
    public var timeZoneIdentifier: String
    public var latitude: Double?
    public var longitude: Double?
    public init(id: UUID = UUID(), label: String, timeZoneIdentifier: String, latitude: Double? = nil, longitude: Double? = nil) {
        self.id = id; self.label = label; self.timeZoneIdentifier = timeZoneIdentifier
        self.latitude = latitude; self.longitude = longitude
    }
}

public enum WorldClockSort: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case manual, offset, longitude
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .manual: String(localized: "Your order")
        case .offset: String(localized: "Time zone offset")
        case .longitude: String(localized: "Longitude")
        }
    }
}

public enum CalendarMode: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case month, rolling7, rolling14
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .month: String(localized: "Month")
        case .rolling7: String(localized: "Next 7 days")
        case .rolling14: String(localized: "Next 14 days")
        }
    }
}

public struct TimeSettings: Sendable, Hashable, Codable {
    public var clocks: [ClockConfig]
    public var worldClocks: [WorldClock]
    public var worldClockSort: WorldClockSort
    public var firstWeekday: Int?          // nil = locale; 1 = Sunday … 7 = Saturday
    public var showWeekNumbers: Bool
    public var calendarMode: CalendarMode
    /// Shows events once macOS grants Calendar access; the user can turn this off.
    public var showUpcomingEvents: Bool
    public var eventsWindowHours: Int
    public var selectedCalendarIDs: [String]  // empty = all
    public var dstWarningZones: [String]
    public var astronomyLocationID: UUID?  // nil = first weather location

    public init(clocks: [ClockConfig] = [ClockConfig(name: String(localized: "Menu bar clock"))],
                worldClocks: [WorldClock] = [], worldClockSort: WorldClockSort = .manual, firstWeekday: Int? = nil,
                showWeekNumbers: Bool = false, calendarMode: CalendarMode = .month, showUpcomingEvents: Bool = true,
                eventsWindowHours: Int = 48, selectedCalendarIDs: [String] = [], dstWarningZones: [String] = [],
                astronomyLocationID: UUID? = nil) {
        self.clocks = clocks; self.worldClocks = worldClocks; self.worldClockSort = worldClockSort
        self.firstWeekday = firstWeekday; self.showWeekNumbers = showWeekNumbers; self.calendarMode = calendarMode
        self.showUpcomingEvents = showUpcomingEvents; self.eventsWindowHours = eventsWindowHours
        self.selectedCalendarIDs = selectedCalendarIDs; self.dstWarningZones = dstWarningZones
        self.astronomyLocationID = astronomyLocationID
    }
}

public struct WeatherSettings: Sendable, Hashable, Codable {
    public var enabled: Bool
    public var locations: [SavedLocation]
    public var useCurrentLocation: Bool     // requires Location access
    public var refreshMinutes: Int
    public var windUnit: WindUnit
    public var precipitationUnit: PrecipitationUnit
    public var pressureUnit: PressureUnit

    public enum WindUnit: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case kmh, mph, ms, knots
        public var id: String { rawValue }
        public var displayName: String {
            switch self {
            case .kmh: "km/h"
            case .mph: "mph"
            case .ms: "m/s"
            case .knots: String(localized: "knots")
            }
        }
    }
    public enum PrecipitationUnit: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case millimeters, inches
        public var id: String { rawValue }
        public var displayName: String { self == .millimeters ? "mm" : "in" }
    }
    public enum PressureUnit: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case hectopascals, inchesOfMercury
        public var id: String { rawValue }
        public var displayName: String { self == .hectopascals ? "hPa" : "inHg" }
    }

    public init(enabled: Bool = false, locations: [SavedLocation] = [], useCurrentLocation: Bool = false, refreshMinutes: Int = 30,
                windUnit: WindUnit = Locale.current.measurementSystem == .us ? .mph : .kmh,
                precipitationUnit: PrecipitationUnit = Locale.current.measurementSystem == .us ? .inches : .millimeters,
                pressureUnit: PressureUnit = .hectopascals) {
        self.enabled = enabled; self.locations = locations; self.useCurrentLocation = useCurrentLocation
        self.refreshMinutes = refreshMinutes; self.windUnit = windUnit; self.precipitationUnit = precipitationUnit
        self.pressureUnit = pressureUnit
    }
}

public struct NetworkSettings: Sendable, Hashable, Codable {
    public enum RateSource: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case primary, aggregate, specific
        public var id: String { rawValue }
        public var displayName: String {
            switch self {
            case .primary: String(localized: "Primary interface")
            case .aggregate: String(localized: "All physical interfaces")
            case .specific: String(localized: "A specific interface")
            }
        }
    }
    public enum AddressFilter: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
        case all, ipv4, ipv6
        public var id: String { rawValue }
        public var displayName: String {
            switch self {
            case .all: String(localized: "IPv4 and IPv6")
            case .ipv4: "IPv4"
            case .ipv6: "IPv6"
            }
        }
    }
    public var rateSource: RateSource
    public var specificInterface: String?
    public var hiddenInterfaces: [String]
    public var showInactiveInterfaces: Bool
    public var addressFilter: AddressFilter
    public var latencyTargets: [String]
    public var publicIPEnabled: Bool

    public init(rateSource: RateSource = .primary, specificInterface: String? = nil, hiddenInterfaces: [String] = [],
                showInactiveInterfaces: Bool = false, addressFilter: AddressFilter = .all,
                latencyTargets: [String] = [LatencyCollector.routerTarget], publicIPEnabled: Bool = false) {
        self.rateSource = rateSource; self.specificInterface = specificInterface; self.hiddenInterfaces = hiddenInterfaces
        self.showInactiveInterfaces = showInactiveInterfaces; self.addressFilter = addressFilter
        self.latencyTargets = latencyTargets; self.publicIPEnabled = publicIPEnabled
    }
}

public struct DiskSettings: Sendable, Hashable, Codable {
    public var hiddenVolumeIDs: [String]
    public var showSystemVolumes: Bool
    /// Names of volumes seen before, so preferences survive while a disk is disconnected.
    public var knownVolumes: [String: String]
    public init(hiddenVolumeIDs: [String] = [], showSystemVolumes: Bool = false, knownVolumes: [String: String] = [:]) {
        self.hiddenVolumeIDs = hiddenVolumeIDs; self.showSystemVolumes = showSystemVolumes; self.knownVolumes = knownVolumes
    }
}

public struct SensorSettings: Sendable, Hashable, Codable {
    public var detailLevel: DetailLevel
    public var hiddenSensorIDs: [String]
    public var favoriteSensorIDs: [String]
    public var showUnidentifiedKeys: Bool
    public var temperatureDecimals: Int
    public init(detailLevel: DetailLevel = .simple, hiddenSensorIDs: [String] = [], favoriteSensorIDs: [String] = [],
                showUnidentifiedKeys: Bool = false, temperatureDecimals: Int = 0) {
        self.detailLevel = detailLevel; self.hiddenSensorIDs = hiddenSensorIDs; self.favoriteSensorIDs = favoriteSensorIDs
        self.showUnidentifiedKeys = showUnidentifiedKeys; self.temperatureDecimals = temperatureDecimals
    }
}

public struct AppLauncher: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    public var bundleIdentifier: String
    public init(id: UUID = UUID(), name: String, bundleIdentifier: String) {
        self.id = id; self.name = name; self.bundleIdentifier = bundleIdentifier
    }
}

public enum UpdateChannel: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case stable, beta
    public var id: String { rawValue }
    public var displayName: String { self == .stable ? String(localized: "Stable") : String(localized: "Beta") }
}

public struct GeneralSettings: Sendable, Hashable, Codable {
    public var appearance: AppearanceMode
    public var menuDensity: MenuDensity
    public var showInDock: Bool
    public var launchAtLogin: Bool
    public var reduceSamplingInLowPowerMode: Bool
    public var processListLength: Int
    public var processCPUScale: ProcessCPUScale
    public var chartRange: HistoryRange
    public var showChartTooltips: Bool
    public var updateChannel: UpdateChannel
    public var redactDiagnostics: Bool
    public var notificationsEnabled: Bool
    /// Adds other users' and system processes to process lists, read through macOS's
    /// built-in `/bin/ps`. Off until the user turns it on.
    public var includeSystemProcesses: Bool

    public init(appearance: AppearanceMode = .system, menuDensity: MenuDensity = .comfortable,
                showInDock: Bool = true, launchAtLogin: Bool = false, reduceSamplingInLowPowerMode: Bool = true,
                processListLength: Int = 5, processCPUScale: ProcessCPUScale = .singleCore, chartRange: HistoryRange = .tenMinutes,
                showChartTooltips: Bool = true, updateChannel: UpdateChannel = .stable, redactDiagnostics: Bool = true,
                notificationsEnabled: Bool = false, includeSystemProcesses: Bool = false) {
        self.appearance = appearance; self.menuDensity = menuDensity; self.showInDock = showInDock
        self.launchAtLogin = launchAtLogin; self.reduceSamplingInLowPowerMode = reduceSamplingInLowPowerMode
        self.processListLength = processListLength; self.processCPUScale = processCPUScale; self.chartRange = chartRange
        self.showChartTooltips = showChartTooltips; self.updateChannel = updateChannel; self.redactDiagnostics = redactDiagnostics
        self.notificationsEnabled = notificationsEnabled; self.includeSystemProcesses = includeSystemProcesses
    }
}

/// The complete, versioned StatDeck configuration.
public struct DeckSettings: Sendable, Hashable, Codable {
    public static let currentVersion = 2

    public var version: Int
    public var onboardingCompleted: Bool
    public var startingLayout: StartingLayout
    public var general: GeneralSettings
    public var units: UnitPreferences
    public var modules: [MetricDomain: ModuleSettings]
    public var instruments: [InstrumentConfig]
    public var network: NetworkSettings
    public var disks: DiskSettings
    public var sensors: SensorSettings
    public var weather: WeatherSettings
    public var time: TimeSettings
    public var rules: [Rule]
    public var launchers: [AppLauncher]
    public var accessoryMonitoring: Bool
    public var bluetoothAccessories: Bool

    public init(version: Int = DeckSettings.currentVersion, onboardingCompleted: Bool = false, startingLayout: StartingLayout = .balanced,
                general: GeneralSettings = GeneralSettings(), units: UnitPreferences = .default,
                modules: [MetricDomain: ModuleSettings] = DeckSettings.defaultModules(for: .balanced),
                instruments: [InstrumentConfig] = DeckSettings.defaultInstruments(for: .balanced),
                network: NetworkSettings = NetworkSettings(), disks: DiskSettings = DiskSettings(),
                sensors: SensorSettings = SensorSettings(), weather: WeatherSettings = WeatherSettings(),
                time: TimeSettings = TimeSettings(), rules: [Rule] = [], launchers: [AppLauncher] = [],
                accessoryMonitoring: Bool = false, bluetoothAccessories: Bool = false) {
        self.version = version; self.onboardingCompleted = onboardingCompleted; self.startingLayout = startingLayout
        self.general = general; self.units = units; self.modules = modules; self.instruments = instruments
        self.network = network; self.disks = disks; self.sensors = sensors; self.weather = weather; self.time = time
        self.rules = rules; self.launchers = launchers; self.accessoryMonitoring = accessoryMonitoring
        self.bluetoothAccessories = bluetoothAccessories
    }

    public static let `default` = DeckSettings()

    /// The place used for sun and moon times: the one chosen for astronomy, else the first
    /// weather place.
    public var astronomyPlace: SavedLocation? {
        weather.locations.first { $0.id == time.astronomyLocationID } ?? weather.locations.first
    }

    // MARK: Presets

    public static func defaultModules(for layout: StartingLayout) -> [MetricDomain: ModuleSettings] {
        var modules: [MetricDomain: ModuleSettings] = [:]
        for domain in MetricDomain.allCases {
            let factor: Double = layout == .detailed ? 0.5 : layout == .essential ? 1.5 : 1
            let interval = max(domain.minimumInterval, (domain.defaultInterval * factor).rounded())
            modules[domain] = ModuleSettings(enabled: !domain.isOptIn, interval: interval)
        }
        return modules
    }

    public static func defaultInstruments(for layout: StartingLayout) -> [InstrumentConfig] {
        func item(_ kind: InstrumentKind, _ enabled: Bool, _ mode: StatusDisplayMode, label: Bool = false) -> InstrumentConfig {
            InstrumentConfig(kind: kind, isEnabled: enabled, display: StatusDisplay(mode: mode, showLabel: label))
        }
        let combined = InstrumentConfig(
            kind: .combined, isEnabled: layout == .essential,
            display: StatusDisplay(mode: .stacked),
            elements: [
                CombinedElement(metric: .cpuTotal, display: StatusDisplay(mode: .stacked, showLabel: true)),
                CombinedElement(metric: .memoryPressure, display: StatusDisplay(mode: .stacked, showLabel: true)),
                CombinedElement(metric: .networkBoth, display: StatusDisplay(mode: .arrows)),
            ])
        var power = item(.power, layout != .essential, .percentage)
        power.chargingDisplay = StatusDisplay(mode: .icon)
        power.chargedDisplay = StatusDisplay(mode: .icon)
        switch layout {
        case .essential:
            return [combined, item(.cpu, false, .sparkline), item(.gpu, false, .percentage), item(.memory, false, .ring),
                    item(.disks, false, .percentage), item(.network, false, .arrows), item(.sensors, false, .text),
                    power, item(.weather, false, .text), item(.time, false, .text)]
        case .balanced, .custom:
            return [item(.cpu, true, .sparkline), item(.gpu, false, .percentage), item(.memory, true, .ring),
                    item(.disks, false, .percentage), item(.network, true, .arrows), item(.sensors, false, .text),
                    power, item(.weather, false, .text), item(.time, false, .text), combined]
        case .detailed:
            return [item(.cpu, true, .history), item(.gpu, true, .percentage), item(.memory, true, .stacked, label: true),
                    item(.disks, true, .stacked, label: true), item(.network, true, .stacked), item(.sensors, true, .stacked),
                    power, item(.weather, false, .text), item(.time, false, .text), combined]
        }
    }

    public static func preset(_ layout: StartingLayout) -> DeckSettings {
        var settings = DeckSettings(startingLayout: layout, modules: defaultModules(for: layout), instruments: defaultInstruments(for: layout))
        if layout == .detailed { settings.sensors.detailLevel = .detailed }
        if layout == .essential { settings.general.processListLength = 3 }
        return settings
    }

    /// Domains the current configuration needs sampled in the background.
    public var schedules: [MetricDomain: DomainSchedule] {
        var result: [MetricDomain: DomainSchedule] = [:]
        for domain in MetricDomain.allCases {
            let module = modules[domain] ?? ModuleSettings(enabled: !domain.isOptIn, interval: domain.defaultInterval)
            var enabled = module.enabled
            switch domain {
            case .publicIP: enabled = enabled && network.publicIPEnabled
            case .weather: enabled = enabled && weather.enabled && !weather.locations.isEmpty
            case .accessories: enabled = enabled && accessoryMonitoring
            case .latency: enabled = enabled && !network.latencyTargets.isEmpty
            default: break
            }
            var background = module.interval
            for instrument in instruments where instrument.isEnabled && instrument.kind.domains.contains(domain) {
                if let override = instrument.updateInterval { background = min(background, override) }
            }
            result[domain] = DomainSchedule(enabled: enabled, backgroundInterval: max(domain.minimumInterval, background),
                                            visibleInterval: domain.visibleInterval, visibleOnly: domain == .processes)
        }
        return result
    }

    // MARK: Validation

    /// Repairs out-of-range values in place and reports what changed. Used after decoding
    /// any settings file so malformed values can never reach collectors or the UI.
    @discardableResult
    public mutating func sanitize() -> [String] {
        var notes: [String] = []
        for domain in MetricDomain.allCases {
            if var module = modules[domain] {
                let clamped = min(3600 * 6, max(domain.minimumInterval, module.interval.isFinite ? module.interval : domain.defaultInterval))
                if clamped != module.interval { notes.append("Interval for \(domain.rawValue) adjusted"); module.interval = clamped }
                modules[domain] = module
            } else {
                modules[domain] = ModuleSettings(enabled: !domain.isOptIn, interval: domain.defaultInterval)
            }
        }
        general.processListLength = min(20, max(1, general.processListLength))
        units.rateDecimals = min(2, max(0, units.rateDecimals))
        units.percentDecimals = min(2, max(0, units.percentDecimals))
        sensors.temperatureDecimals = min(2, max(0, sensors.temperatureDecimals))
        weather.refreshMinutes = min(360, max(10, weather.refreshMinutes))
        time.eventsWindowHours = min(24 * 14, max(1, time.eventsWindowHours))
        if let weekday = time.firstWeekday, !(1...7).contains(weekday) { time.firstWeekday = nil }
        time.worldClocks.removeAll { TimeZone(identifier: $0.timeZoneIdentifier) == nil }
        time.clocks.removeAll { clock in clock.timeZoneIdentifier.map { TimeZone(identifier: $0) == nil } ?? false }
        if time.clocks.isEmpty { time.clocks = [ClockConfig(name: String(localized: "Menu bar clock"))] }
        time.dstWarningZones.removeAll { TimeZone(identifier: $0) == nil }
        weather.locations.removeAll { !(-90...90).contains($0.latitude) || !(-180...180).contains($0.longitude) }
        network.latencyTargets = Array(network.latencyTargets.filter { NetworkTargetValidator.isValid($0) }.prefix(8))

        // Every instrument kind exists exactly once, except extra clocks.
        var seen = Set<InstrumentKind>()
        instruments = instruments.filter { instrument in
            if instrument.kind == .time { return true }
            return seen.insert(instrument.kind).inserted
        }
        for kind in InstrumentKind.allCases where !instruments.contains(where: { $0.kind == kind }) {
            instruments.append(DeckSettings.defaultInstruments(for: .balanced).first { $0.kind == kind }!)
            notes.append("Restored missing \(kind.rawValue) instrument")
        }
        for index in instruments.indices {
            let kind = instruments[index].kind
            if !kind.supportedModes.contains(instruments[index].display.mode) {
                instruments[index].display.mode = kind.supportedModes.first ?? .text
            }
            let catalog = MenuSectionCatalog.sectionIDs(for: kind)
            let known = Set(catalog)
            var sections = instruments[index].sections.filter { known.contains($0.id) }
            let hidden = MenuSectionCatalog.hiddenByDefault(for: kind)
            // Sections added in a newer version go after their catalog predecessor, not at the end.
            for (position, id) in catalog.enumerated() where !sections.contains(where: { $0.id == id }) {
                let before = catalog[..<position].last { previous in sections.contains { $0.id == previous } }
                let insertAt = before.flatMap { previous in sections.firstIndex { $0.id == previous } }.map { $0 + 1 } ?? 0
                sections.insert(MenuSection(id: id, isVisible: !hidden.contains(id)), at: insertAt)
            }
            instruments[index].sections = sections
            if let interval = instruments[index].updateInterval, !(1...3600).contains(interval) {
                instruments[index].updateInterval = nil
            }
            instruments[index].elements = Array(instruments[index].elements.prefix(12))
        }
        let invalidRules = rules.filter { !$0.validationErrors.isEmpty }
        if !invalidRules.isEmpty { notes.append("Disabled \(invalidRules.count) invalid rule(s)") }
        for index in rules.indices where !rules[index].validationErrors.isEmpty { rules[index].isEnabled = false }
        rules = Array(rules.prefix(100))
        return notes
    }
}

public enum NetworkTargetValidator {
    /// Accepts "router", numeric IPv4/IPv6 addresses and plain host names. Rejects anything
    /// with spaces, schemes, paths or shell-like characters.
    public static func isValid(_ target: String) -> Bool {
        if target == LatencyCollector.routerTarget { return true }
        guard (1...253).contains(target.count) else { return false }
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, target, &v4) == 1 || inet_pton(AF_INET6, target, &v6) == 1 { return true }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        guard target.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        // Keep empty labels so ".", "a..b" and ".example" are rejected; one trailing dot (FQDN) is allowed.
        let name = target.hasSuffix(".") ? target.dropLast() : Substring(target)
        return name.split(separator: ".", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0.count <= 63 && !$0.hasPrefix("-") && !$0.hasSuffix("-") }
    }
}
