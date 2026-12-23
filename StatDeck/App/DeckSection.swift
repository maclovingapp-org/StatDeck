import StatDeckCore
import SwiftUI

enum DeckSection: String, CaseIterable, Identifiable, Hashable, Codable {
    case overview, compute, memory, disks, network, sensors, power, weather, time
    case rules, menuBar, appearance, general
    case privacy, updates, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .compute: String(localized: "CPU & GPU")
        case .memory: String(localized: "Memory")
        case .disks: String(localized: "Disks")
        case .network: String(localized: "Network")
        case .sensors: String(localized: "Sensors & Fans")
        case .power: String(localized: "Power")
        case .weather: String(localized: "Weather")
        case .time: String(localized: "Time & Astronomy")
        case .rules: String(localized: "Rules")
        case .menuBar: String(localized: "Menu Bar")
        case .appearance: String(localized: "Appearance")
        case .general: String(localized: "General")
        case .privacy: String(localized: "Permissions & Privacy")
        case .updates: String(localized: "Updates")
        case .about: String(localized: "About & Diagnostics")
        }
    }

    var symbolName: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .compute: "cpu"
        case .memory: "memorychip"
        case .disks: "internaldrive"
        case .network: "network"
        case .sensors: "thermometer.medium"
        case .power: "bolt.batteryblock"
        case .weather: "cloud.sun"
        case .time: "sun.horizon"
        case .rules: "bell.badge"
        case .menuBar: "menubar.rectangle"
        case .appearance: "paintpalette"
        case .general: "gearshape"
        case .privacy: "hand.raised"
        case .updates: "arrow.down.circle"
        case .about: "info.circle"
        }
    }

    enum Group: String, CaseIterable {
        case monitor, configure, system
        var title: String {
            switch self {
            case .monitor: String(localized: "Monitor")
            case .configure: String(localized: "Configure")
            case .system: String(localized: "StatDeck")
            }
        }
        var sections: [DeckSection] {
            switch self {
            case .monitor: [.overview, .compute, .memory, .disks, .network, .sensors, .power, .weather, .time]
            case .configure: [.rules, .menuBar, .appearance, .general]
            case .system: [.privacy, .updates, .about]
            }
        }
    }

    /// Domains sampled at the faster "visible" cadence while this section is on screen.
    var domains: Set<MetricDomain> {
        switch self {
        case .overview: [.cpu, .gpu, .memory, .disks, .network, .sensors, .power]
        case .compute: [.cpu, .gpu, .processes, .sensors]
        case .memory: [.memory, .processes]
        case .disks: [.disks, .diskHealth, .processes]
        case .network: [.network, .latency, .wifi, .publicIP, .processes]
        case .sensors: [.sensors]
        case .power: [.power, .sensors, .processes, .accessories]
        case .weather: [.weather]
        case .time, .rules, .menuBar, .appearance, .general, .privacy, .updates, .about: []
        }
    }

    static func section(for instrument: InstrumentKind) -> DeckSection {
        switch instrument {
        case .cpu, .gpu: .compute
        case .memory: .memory
        case .disks: .disks
        case .network: .network
        case .sensors: .sensors
        case .power: .power
        case .weather: .weather
        case .time: .time
        case .combined: .overview
        }
    }
}
