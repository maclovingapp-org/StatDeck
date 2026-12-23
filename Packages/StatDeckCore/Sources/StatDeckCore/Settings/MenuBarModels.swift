import Foundation

/// A menu-bar instrument type.
public enum InstrumentKind: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case cpu, gpu, memory, disks, network, sensors, power, weather, time, combined

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cpu: String(localized: "CPU")
        case .gpu: String(localized: "GPU")
        case .memory: String(localized: "Memory")
        case .disks: String(localized: "Disks")
        case .network: String(localized: "Network")
        case .sensors: String(localized: "Sensors")
        case .power: String(localized: "Power")
        case .weather: String(localized: "Weather")
        case .time: String(localized: "Time & Calendar")
        case .combined: String(localized: "Combined")
        }
    }

    public var symbolName: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "rectangle.3.group"
        case .memory: "memorychip"
        case .disks: "internaldrive"
        case .network: "arrow.up.arrow.down"
        case .sensors: "thermometer.medium"
        case .power: "battery.75percent"
        case .weather: "cloud.sun"
        case .time: "clock"
        case .combined: "square.stack.3d.up"
        }
    }

    /// Domains that must be sampled for this instrument's status item.
    public var domains: Set<MetricDomain> {
        switch self {
        case .cpu: [.cpu]
        case .gpu: [.gpu]
        case .memory: [.memory]
        case .disks: [.disks]
        case .network: [.network]
        case .sensors: [.sensors]
        case .power: [.power]
        case .weather: [.weather]
        case .time: []
        case .combined: []
        }
    }

    /// Display modes that are meaningful for this instrument.
    public var supportedModes: [StatusDisplayMode] {
        switch self {
        case .cpu, .gpu, .memory:
            [.icon, .percentage, .stacked, .bar, .dot, .sparkline, .ring, .history]
        case .disks:
            [.icon, .percentage, .text, .stacked, .bar, .ring, .arrows, .sparkline]
        case .network:
            [.icon, .text, .stacked, .arrows, .sparkline, .history, .dot]
        case .sensors:
            [.icon, .text, .stacked, .bar, .sparkline]
        case .power:
            [.icon, .percentage, .text, .stacked, .bar, .ring]
        case .weather:
            [.icon, .text, .stacked, .sparkline]
        case .time:
            [.text, .stacked, .analogue]
        case .combined:
            [.stacked]
        }
    }
}

public enum StatusDisplayMode: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case icon          // symbol only
    case percentage    // single value
    case text          // value with unit
    case stacked       // two-line label/value
    case bar           // vertical/horizontal bars
    case dot           // status dot + value
    case arrows        // up/down arrows with rates
    case sparkline     // mini line graph
    case ring          // circular gauge
    case history       // mini column history
    case analogue      // clock face

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .icon: String(localized: "Icon")
        case .percentage: String(localized: "Value")
        case .text: String(localized: "Text")
        case .stacked: String(localized: "Stacked")
        case .bar: String(localized: "Bars")
        case .dot: String(localized: "Dot")
        case .arrows: String(localized: "Arrows")
        case .sparkline: String(localized: "Sparkline")
        case .ring: String(localized: "Ring")
        case .history: String(localized: "History")
        case .analogue: String(localized: "Analogue")
        }
    }
}

public enum StatusWidth: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case compact, standard, wide
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .compact: String(localized: "Compact")
        case .standard: String(localized: "Standard")
        case .wide: String(localized: "Wide")
        }
    }
    public var graphWidth: Double {
        switch self {
        case .compact: 22
        case .standard: 32
        case .wide: 48
        }
    }
}

public enum GraphScale: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case automatic, visiblePeak
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .visiblePeak: String(localized: "Visible peak")
        }
    }
}

/// Which CPU loads the Bars mode draws.
public enum CPUBarGrouping: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case clusters, cores
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .clusters: String(localized: "Core clusters")
        case .cores: String(localized: "Every core")
        }
    }
}

/// How one status item (or one element of the Combined item) is drawn.
public struct StatusDisplay: Sendable, Hashable, Codable {
    public var mode: StatusDisplayMode
    public var showLabel: Bool
    public var width: StatusWidth
    public var decimals: Int
    public var graphScale: GraphScale
    /// CPU Bars mode only; nil means clusters (settings saved before this option existed).
    public var cpuBars: CPUBarGrouping?

    public init(mode: StatusDisplayMode, showLabel: Bool = false, width: StatusWidth = .standard, decimals: Int = 0,
                graphScale: GraphScale = .automatic, cpuBars: CPUBarGrouping? = nil) {
        self.mode = mode; self.showLabel = showLabel; self.width = width
        self.decimals = max(0, min(2, decimals)); self.graphScale = graphScale; self.cpuBars = cpuBars
    }
}

/// What the Time & Calendar item shows in the menu bar.
public enum TimeContent: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case time, calendar, both
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .time: String(localized: "Time")
        case .calendar: String(localized: "Calendar")
        case .both: String(localized: "Both")
        }
    }
    public var showsTime: Bool { self != .calendar }
    public var showsCalendar: Bool { self != .time }
}

/// How the date part of the Time & Calendar item is drawn.
public enum CalendarStyle: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case icon, date
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .icon: String(localized: "Calendar icon")
        case .date: String(localized: "Date text")
        }
    }
}

/// A measurement that can appear in the Combined item.
public enum CombinedMetric: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case cpuTotal, gpuUtilization, memoryUsed, memoryPressure, diskFree, diskActivity, networkIn, networkOut,
         networkBoth, socTemperature, fanSpeed, systemPower, battery, weatherTemperature, clock, latency

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cpuTotal: String(localized: "CPU usage")
        case .gpuUtilization: String(localized: "GPU usage")
        case .memoryUsed: String(localized: "Memory used")
        case .memoryPressure: String(localized: "Memory pressure")
        case .diskFree: String(localized: "Startup disk free")
        case .diskActivity: String(localized: "Disk activity")
        case .networkIn: String(localized: "Download rate")
        case .networkOut: String(localized: "Upload rate")
        case .networkBoth: String(localized: "Network rates")
        case .socTemperature: String(localized: "SoC temperature")
        case .fanSpeed: String(localized: "Fan speed")
        case .systemPower: String(localized: "System power")
        case .battery: String(localized: "Battery")
        case .weatherTemperature: String(localized: "Temperature outside")
        case .clock: String(localized: "Clock")
        case .latency: String(localized: "Latency")
        }
    }

    public var shortLabel: String {
        switch self {
        case .cpuTotal: "CPU"
        case .gpuUtilization: "GPU"
        case .memoryUsed: "MEM"
        case .memoryPressure: "PRS"
        case .diskFree: "SSD"
        case .diskActivity: "I/O"
        case .networkIn: "IN"
        case .networkOut: "OUT"
        case .networkBoth: "NET"
        case .socTemperature: "SOC"
        case .fanSpeed: "FAN"
        case .systemPower: "PWR"
        case .battery: "BAT"
        case .weatherTemperature: "WX"
        case .clock: ""
        case .latency: "PING"
        }
    }

    public var domain: MetricDomain? {
        switch self {
        case .cpuTotal: .cpu
        case .gpuUtilization: .gpu
        case .memoryUsed, .memoryPressure: .memory
        case .diskFree, .diskActivity: .disks
        case .networkIn, .networkOut, .networkBoth: .network
        case .socTemperature, .fanSpeed, .systemPower: .sensors
        case .battery: .power
        case .weatherTemperature: .weather
        case .clock: nil
        case .latency: .latency
        }
    }

    public var supportedModes: [StatusDisplayMode] {
        switch self {
        case .cpuTotal, .gpuUtilization, .memoryUsed, .memoryPressure: [.percentage, .stacked, .bar, .ring, .sparkline, .dot]
        case .diskFree: [.percentage, .stacked, .bar, .ring]
        case .diskActivity, .networkIn, .networkOut: [.text, .stacked, .sparkline]
        case .networkBoth: [.arrows, .stacked, .sparkline]
        case .socTemperature, .fanSpeed, .systemPower, .latency: [.text, .stacked, .sparkline]
        case .battery: [.percentage, .stacked, .icon, .ring]
        case .weatherTemperature: [.text, .icon, .stacked]
        case .clock: [.text, .stacked]
        }
    }
}

public struct CombinedElement: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var metric: CombinedMetric
    public var display: StatusDisplay
    public var showInMenuBar: Bool
    public var showInMenu: Bool

    public init(id: UUID = UUID(), metric: CombinedMetric, display: StatusDisplay, showInMenuBar: Bool = true, showInMenu: Bool = true) {
        self.id = id; self.metric = metric; self.display = display
        self.showInMenuBar = showInMenuBar; self.showInMenu = showInMenu
    }
}

/// A section inside an instrument's expanded menu.
public struct MenuSection: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var isVisible: Bool
    public init(id: String, isVisible: Bool = true) { self.id = id; self.isVisible = isVisible }
}

public struct HotKey: Sendable, Hashable, Codable {
    public var keyCode: UInt32
    public var modifiers: UInt32     // Carbon modifier flags
    public var display: String       // e.g. "⌃⌥C"
    public init(keyCode: UInt32, modifiers: UInt32, display: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.display = display
    }
}

/// Configuration for one menu-bar status item.
public struct InstrumentConfig: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var kind: InstrumentKind
    public var isEnabled: Bool
    public var display: StatusDisplay
    /// Power only: alternative displays per charge state.
    public var chargingDisplay: StatusDisplay?
    public var chargedDisplay: StatusDisplay?
    /// Combined only.
    public var elements: [CombinedElement]
    public var sections: [MenuSection]
    public var updateInterval: Double?     // overrides the domain's background interval
    public var hotKey: HotKey?
    /// Time only: which clock this item shows.
    public var clockID: UUID?
    /// Time only: nil means both, as the item looked before these options existed.
    public var timeContent: TimeContent?
    /// Time only: nil means date text, which is what the clock template drew before.
    public var calendarStyle: CalendarStyle?

    public init(id: UUID = UUID(), kind: InstrumentKind, isEnabled: Bool, display: StatusDisplay,
                chargingDisplay: StatusDisplay? = nil, chargedDisplay: StatusDisplay? = nil,
                elements: [CombinedElement] = [], sections: [MenuSection]? = nil, updateInterval: Double? = nil,
                hotKey: HotKey? = nil, clockID: UUID? = nil) {
        self.id = id; self.kind = kind; self.isEnabled = isEnabled; self.display = display
        self.chargingDisplay = chargingDisplay; self.chargedDisplay = chargedDisplay; self.elements = elements
        self.sections = sections ?? MenuSectionCatalog.defaultSections(for: kind)
        self.updateInterval = updateInterval; self.hotKey = hotKey; self.clockID = clockID
    }

    public func display(for state: ChargeState) -> StatusDisplay {
        switch state {
        case .charging: chargingDisplay ?? display
        case .charged, .notCharging: chargedDisplay ?? display
        default: display
        }
    }
}

public enum MenuSectionCatalog {
    public static func sectionIDs(for kind: InstrumentKind) -> [String] {
        switch kind {
        case .cpu: ["summary", "history", "clusters", "cores", "load", "processes"]
        case .gpu: ["summary", "history", "processes", "details"]
        case .memory: ["summary", "pressure", "breakdown", "swap", "processes"]
        case .disks: ["volumes", "activity", "health", "processes"]
        case .network: ["rates", "history", "apps", "interfaces", "wifi", "latency", "publicIP"]
        case .sensors: ["highlights", "fans", "temperatures", "power"]
        case .power: ["battery", "history", "adapter", "health", "accessories", "processes"]
        case .weather: ["current", "hourly", "daily", "alerts"]
        case .time: ["calendar", "events", "worldClocks", "sun", "moon"]
        case .combined: ["elements"]
        }
    }

    /// Sections that start hidden; the user turns them on in Menu Bar › Expanded menu.
    public static func hiddenByDefault(for kind: InstrumentKind) -> Set<String> {
        kind == .time ? ["sun", "moon"] : []
    }

    public static func defaultSections(for kind: InstrumentKind) -> [MenuSection] {
        let hidden = hiddenByDefault(for: kind)
        return sectionIDs(for: kind).map { MenuSection(id: $0, isVisible: !hidden.contains($0)) }
    }

    public static func title(for sectionID: String) -> String {
        switch sectionID {
        case "summary": String(localized: "Summary")
        case "history": String(localized: "History")
        case "clusters": String(localized: "Core clusters")
        case "cores": String(localized: "Per-core usage")
        case "load": String(localized: "Load and uptime")
        case "processes": String(localized: "Top processes")
        case "details": String(localized: "Details")
        case "pressure": String(localized: "Pressure")
        case "breakdown": String(localized: "Breakdown")
        case "swap": String(localized: "Swap and paging")
        case "volumes": String(localized: "Volumes")
        case "activity": String(localized: "Activity")
        case "health": String(localized: "Health")
        case "rates": String(localized: "Rates")
        case "interfaces": String(localized: "Interfaces")
        case "wifi": String(localized: "Wi-Fi")
        case "latency": String(localized: "Latency")
        case "publicIP": String(localized: "Public address")
        case "apps": String(localized: "Top apps")
        case "highlights": String(localized: "Highlights")
        case "fans": String(localized: "Fans")
        case "temperatures": String(localized: "Temperatures")
        case "power": String(localized: "Power")
        case "battery": String(localized: "Battery")
        case "adapter": String(localized: "Power adapter")
        case "accessories": String(localized: "Accessories")
        case "current": String(localized: "Current conditions")
        case "hourly": String(localized: "Hourly")
        case "daily": String(localized: "Daily")
        case "alerts": String(localized: "Alerts")
        case "calendar": String(localized: "Calendar")
        case "events": String(localized: "Upcoming events")
        case "worldClocks": String(localized: "World clocks")
        case "sun": String(localized: "Sun")
        case "moon": String(localized: "Moon")
        case "elements": String(localized: "Elements")
        default: sectionID
        }
    }
}
