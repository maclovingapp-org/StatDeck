import Foundation

/// A family of measurements with its own collector and sampling cadence.
public enum MetricDomain: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case cpu
    case gpu
    case processes
    case memory
    case disks
    case diskHealth
    case network
    case latency
    case publicIP
    case wifi
    case sensors
    case power
    case accessories
    case weather

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cpu: String(localized: "CPU")
        case .gpu: String(localized: "GPU")
        case .processes: String(localized: "Processes")
        case .memory: String(localized: "Memory")
        case .disks: String(localized: "Disks")
        case .diskHealth: String(localized: "Disk health")
        case .network: String(localized: "Network")
        case .latency: String(localized: "Latency")
        case .publicIP: String(localized: "Public IP")
        case .wifi: String(localized: "Wi-Fi")
        case .sensors: String(localized: "Sensors")
        case .power: String(localized: "Power")
        case .accessories: String(localized: "Accessory batteries")
        case .weather: String(localized: "Weather")
        }
    }

    /// Default background interval in seconds.
    public var defaultInterval: Double {
        switch self {
        case .cpu, .memory, .network: 3
        case .gpu: 3
        case .sensors, .power: 5
        case .disks: 3
        case .processes: 3
        case .diskHealth: 60
        case .latency: 15
        case .publicIP: 900
        case .wifi: 10
        case .accessories: 120
        case .weather: 1_800
        }
    }

    /// Interval used while a menu or window showing this domain is visible.
    public var visibleInterval: Double {
        switch self {
        case .cpu, .memory, .network, .gpu, .disks: 1
        case .sensors, .power, .processes: 2
        case .diskHealth: 30
        case .latency: 5
        case .publicIP: 600
        case .wifi: 3
        case .accessories: 60
        case .weather: 900
        }
    }

    /// Minimum interval the user may choose. Prevents expensive collectors from running hot.
    public var minimumInterval: Double {
        switch self {
        case .cpu, .memory, .network, .gpu, .disks: 1
        case .sensors, .power, .processes: 1
        case .diskHealth: 30
        case .latency: 2
        case .publicIP: 300
        case .wifi: 2
        case .accessories: 30
        case .weather: 600
        }
    }

    /// Domains that talk to the network or a permission-gated service.
    public var isOptIn: Bool {
        switch self {
        case .publicIP, .accessories, .weather: true
        default: false
        }
    }
}
