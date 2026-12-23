import Foundation

/// Builds a plain-text diagnostics report. Private values (addresses, network names,
/// process names, locations, calendar titles, device names, serial numbers) are redacted
/// unless the user explicitly turns redaction off before exporting. Nothing is sent
/// anywhere; the user saves the file themselves.
public struct DiagnosticsReport: Sendable {
    public var sections: [(title: String, lines: [String])]

    public init(sections: [(title: String, lines: [String])]) { self.sections = sections }

    public var text: String {
        sections.map { section in
            "## \(section.title)\n" + section.lines.map { "  \($0)" }.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }
}

public enum Redactor {
    public static let placeholder = "‹redacted›"

    /// Redacts IPv4/IPv6/MAC addresses in free text.
    public static func scrub(_ text: String) -> String {
        var result = text
        let patterns = [
            #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#,                                   // IPv4
            #"\b(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}\b"#,                  // MAC
            // IPv6 (loose), including "::" compression such as 2001:db8::1, ::1 and fe80::1%en0.
            #"(?i)(?<![0-9a-z:])(?:[0-9a-f]{0,4}:){2,7}[0-9a-f]{0,4}(?:%\w+)?(?![0-9a-z:])"#,
        ]
        for pattern in patterns {
            result = result.replacingOccurrences(of: pattern, with: placeholder, options: .regularExpression)
        }
        return result
    }

    public static func value(_ value: String?, redact: Bool) -> String {
        guard let value, !value.isEmpty else { return "–" }
        return redact ? placeholder : value
    }
}

public enum DiagnosticsBuilder {
    public struct Inputs: Sendable {
        public var version: VersionInfo
        public var model: String
        public var osVersion: String
        public var topology: CPUTopology
        public var settings: DeckSettings
        public var sensors: SensorSnapshot?
        public var network: NetworkSnapshot?
        public var wifi: WiFiSnapshot?
        public var processes: ProcessSnapshot?
        public var disks: DiskSnapshot?
        public var history: HistoryStatistics?
        public var permissions: [PermissionKind: PermissionState]
        public var performance: [String]

        public init(version: VersionInfo, model: String, osVersion: String, topology: CPUTopology, settings: DeckSettings,
                    sensors: SensorSnapshot?, network: NetworkSnapshot?, wifi: WiFiSnapshot?, processes: ProcessSnapshot?,
                    disks: DiskSnapshot?, history: HistoryStatistics?, permissions: [PermissionKind: PermissionState],
                    performance: [String]) {
            self.version = version; self.model = model; self.osVersion = osVersion; self.topology = topology
            self.settings = settings; self.sensors = sensors; self.network = network; self.wifi = wifi
            self.processes = processes; self.disks = disks; self.history = history; self.permissions = permissions
            self.performance = performance
        }
    }

    public static func build(_ i: Inputs, redact: Bool, now: Date = Date()) -> DiagnosticsReport {
        var sections: [(String, [String])] = []
        sections.append(("StatDeck", [
            "Version: \(i.version.display)",
            "Generated: \(now.formatted(.iso8601))",
            "Redaction: \(redact ? "on" : "OFF (contains private values)")",
        ]))
        sections.append(("Mac", [
            "Model: \(i.model)", "macOS: \(i.osVersion)", "Chip: \(i.topology.brandString)",
            "Core clusters: " + i.topology.clusters.map { "\($0.name) ×\($0.coreIDs.count)" }.joined(separator: ", "),
            "Compatibility notes: \(SensorCompatibility.verifiedModels[i.model] ?? "not in the verified-model table")",
        ]))
        sections.append(("Collectors", MetricDomain.allCases.map { domain in
            let s = i.settings.schedules[domain]
            return "\(domain.rawValue): \(s?.enabled == true ? "on" : "off"), \(s.map { "\(Int($0.backgroundInterval)) s" } ?? "-")"
        }))
        if let sensors = i.sensors {
            sections.append(("Sensor providers", sensors.providers.map {
                "\($0.source.rawValue): \($0.availability.label), \($0.readingCount) readings\($0.availability.explanation.map { " – \($0)" } ?? "")"
            } + ["Fans: \(sensors.fans.count)", "Readings: \(sensors.readings.count)"]))
        }
        if let network = i.network {
            var lines = network.interfaces.filter(\.isUp).map { interface in
                "\(interface.bsdName) \(interface.kind.rawValue)\(interface.isPrimary ? " (primary)" : ""): "
                    + interface.addresses.map { redact ? Redactor.placeholder : $0.address }.joined(separator: ", ")
            }
            lines.append("Router: \(Redactor.value(network.router, redact: redact))")
            lines.append("DNS: \(network.dnsServers.isEmpty ? "–" : (redact ? Redactor.placeholder : network.dnsServers.joined(separator: ", ")))")
            if let wifi = i.wifi {
                lines.append("Wi-Fi SSID: \(Redactor.value(wifi.ssid.value, redact: redact)) (\(wifi.ssid.availability.label))")
                lines.append("Wi-Fi channel: \(wifi.channel.map(String.init) ?? "–") \(wifi.channelBand ?? "")")
            }
            sections.append(("Network", lines))
        }
        if let disks = i.disks {
            sections.append(("Volumes", disks.volumes.map {
                "\(redact && $0.kind != .system && !$0.isRootVolume ? Redactor.placeholder : $0.name) [\($0.fileSystem), \($0.kind.rawValue)] total \($0.total) free \($0.free)"
            }))
        }
        if let processes = i.processes {
            sections.append(("Processes", [
                "Measured: \(processes.measuredCount), not accessible without privileges: \(processes.inaccessibleCount)",
                "Top CPU: " + processes.byCPU.prefix(5).map { redact ? Redactor.placeholder : $0.name }.joined(separator: ", "),
            ]))
        }
        if let history = i.history {
            sections.append(("History database", [
                "Series: \(history.seriesCount)", "Rows: \(history.rowCount)",
                "Size: \(DeckFormat.bytes(history.fileSizeBytes))", "Dropped rows (back-pressure): \(history.droppedRows)",
            ]))
        }
        sections.append(("Permissions", PermissionKind.allCases.map { "\($0.rawValue): \(i.permissions[$0]?.rawValue ?? "unknown")" }))
        sections.append(("Rules", [
            "Rules: \(i.settings.rules.count), enabled: \(i.settings.rules.filter(\.isEnabled).count)",
        ]))
        sections.append(("Weather", [
            "Enabled: \(i.settings.weather.enabled)",
            "Locations: \(i.settings.weather.locations.count) " + (redact ? "" : i.settings.weather.locations.map(\.name).joined(separator: ", ")),
        ]))
        if !i.performance.isEmpty { sections.append(("Performance", i.performance)) }
        let report = DiagnosticsReport(sections: sections)
        return redact ? DiagnosticsReport(sections: report.sections.map { ($0.title, $0.lines.map(Redactor.scrub)) }) : report
    }
}
