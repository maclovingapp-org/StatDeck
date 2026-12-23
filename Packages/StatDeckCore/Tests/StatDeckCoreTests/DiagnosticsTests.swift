import Foundation
import Testing
@testable import StatDeckCore

@Suite("Diagnostics redaction")
struct DiagnosticsTests {
    /// Private values planted in every input that ends up in the report.
    private let privateValues = [
        "192.168.1.23", "fe80::1c2b:3d4e:5f60:7182", "2001:db8::42", "192.168.1.1", "9.9.9.9", "MyHomeNetwork",
        "SecretProcessName", "Private Photos Drive", "Springfield Hideaway", "10.0.0.5", "a4:83:e7:12:34:56", "2001:db8::7",
    ]

    private func inputs() -> DiagnosticsBuilder.Inputs {
        var settings = DeckSettings.default
        settings.weather.enabled = true
        settings.weather.locations = [SavedLocation(name: "Springfield Hideaway", region: "Somewhere", countryCode: "US",
                                                    latitude: 39.8, longitude: -89.6, timeZoneIdentifier: "America/Chicago")]
        settings.rules = [Rule(name: "CPU", metric: .cpuUsage, comparison: .above, threshold: 90)]
        let topology = CPUTopology(
            clusters: [CoreCluster(id: 0, name: "Performance", kind: .performance, coreIDs: [4, 5, 6, 7]),
                       CoreCluster(id: 1, name: "Efficiency", kind: .efficiency, coreIDs: [0, 1, 2, 3])],
            clusterForCore: [:], letterForCluster: [:], logicalCoreCount: 8, brandString: "Apple M-Test")
        let en0 = CoreFixtures.interface("en0", kind: .wifi, primary: true, addresses: [
            IPAddressInfo(address: "192.168.1.23", family: .v4, prefixLength: 24, isLinkLocal: false),
            IPAddressInfo(address: "fe80::1c2b:3d4e:5f60:7182", family: .v6, prefixLength: 64, isLinkLocal: true),
            IPAddressInfo(address: "2001:db8::42", family: .v6, prefixLength: 64, isLinkLocal: false),
        ])
        let network = CoreFixtures.network(interfaces: [en0, CoreFixtures.interface("utun0", kind: .vpn, isUp: false)],
                                           primary: "en0", router: "192.168.1.1", dns: ["9.9.9.9"])
        let wifi = WiFiSnapshot(interfaceName: "en0", isPoweredOn: true, ssid: Measured("MyHomeNetwork"),
                                bssid: Measured("a4:83:e7:00:00:01"), rssi: -55, noise: -92, channel: 149, channelBand: "5 GHz",
                                channelWidth: "80 MHz", phyMode: "802.11ax", transmitRateMbps: 864, security: "WPA3 Personal",
                                countryCode: "US")
        let process = ProcessSample(pid: 123, name: "SecretProcessName", executablePath: "/Applications/Secret.app",
                                    cpuCores: 0.5, memoryBytes: 1 << 20, diskReadPerSecond: 0, diskWritePerSecond: 0,
                                    energyNanojoulesPerSecond: nil, wakeupsPerSecond: 0)
        let processes = ProcessSnapshot(byCPU: [process], byMemory: [process], byDisk: [], byEnergy: [], measuredCount: 400,
                                        inaccessibleCount: 12, logicalCoreCount: 8)
        let disks = DiskSnapshot(volumes: [
            CoreFixtures.volume(id: "root", name: "Macintosh HD", total: 1_000, free: 400, important: 500),
            CoreFixtures.volume(id: "ext", name: "Private Photos Drive", kind: .externalDisk, total: 2_000, free: 100,
                                important: nil, root: false),
        ], devices: [])
        let history = HistoryStatistics(seriesCount: 12, rowCount: 3_456, fileSizeBytes: 1_234_567, droppedRows: 0,
                                        oldestSample: nil)
        return DiagnosticsBuilder.Inputs(
            version: VersionInfo(marketing: "1.2.3", build: "45", bundleIdentifier: "app.statdeck.StatDeck"),
            model: "Mac17,8", osVersion: "26.0 (25A100)", topology: topology, settings: settings,
            sensors: CoreFixtures.sensors(), network: network, wifi: wifi, processes: processes, disks: disks,
            history: history, permissions: [.notifications: .granted, .location: .denied],
            performance: ["Last tick 12 ms", "Peer 10.0.0.5 via a4:83:e7:12:34:56 and 2001:db8::7"])
    }

    private let now = CoreFixtures.date(2026, 9, 27, 10, 15, 30)

    @Test func redactedReportContainsNoPrivateValues() {
        let text = DiagnosticsBuilder.build(inputs(), redact: true, now: now).text
        for value in privateValues {
            #expect(!text.contains(value), "report leaks \(value)")
        }
        #expect(text.contains(Redactor.placeholder))
        #expect(text.contains("Redaction: on"))
        // Non-private context is kept.
        for kept in ["Version: 1.2.3 (45)", "Model: Mac17,8", "Chip: Apple M-Test", "Performance ×4", "Macintosh HD",
                     "Rows: 3456", "notifications: granted", "location: denied", "Rules: 1, enabled: 1", "Last tick 12 ms",
                     "Generated: 2026-09-27T10:15:30Z", "Wi-Fi channel: 149 5 GHz"] {
            #expect(text.contains(kept), "report lost “\(kept)”")
        }
    }

    @Test func unredactedReportIncludesEverything() {
        let text = DiagnosticsBuilder.build(inputs(), redact: false, now: now).text
        for value in privateValues {
            #expect(text.contains(value), "report is missing \(value)")
        }
        #expect(!text.contains(Redactor.placeholder))
        #expect(text.contains("Redaction: OFF"))
    }

    @Test func sectionsAreStructured() {
        let report = DiagnosticsBuilder.build(inputs(), redact: true, now: now)
        let titles = report.sections.map(\.title)
        for title in ["StatDeck", "Mac", "Collectors", "Sensor providers", "Network", "Volumes", "Processes",
                      "History database", "Permissions", "Rules", "Weather", "Performance"] {
            #expect(titles.contains(title))
        }
        #expect(report.text.hasPrefix("## StatDeck\n"))
        #expect(report.text.hasSuffix("\n"))
        let collectors = report.sections.first { $0.title == "Collectors" }?.lines ?? []
        #expect(collectors.count == MetricDomain.allCases.count)
        #expect(collectors.contains("weather: off, 1800 s"))
    }

    @Test func optionalSectionsAreOmittedWhenMissing() {
        var bare = inputs()
        bare.network = nil; bare.wifi = nil; bare.processes = nil; bare.disks = nil; bare.history = nil; bare.sensors = nil
        bare.performance = []
        let titles = DiagnosticsBuilder.build(bare, redact: true, now: now).sections.map(\.title)
        #expect(!titles.contains("Network") && !titles.contains("Processes") && !titles.contains("Performance"))
    }

    // MARK: Free-text scrubbing

    @Test(arguments: [
        "192.168.0.1", "10.0.0.255", "aa:bb:cc:dd:ee:ff", "AA-BB-CC-DD-EE-FF", "2001:0db8:85a3:0000:0000:8a2e:0370:7334",
        "2001:db8::1", "fe80::1%en0", "::1", "fe80::1c2b:3d4e:5f60:7182", "::ffff:192.168.1.1",
    ])
    func scrubRemovesAddresses(address: String) {
        let scrubbed = Redactor.scrub("peer \(address) replied")
        #expect(!scrubbed.contains(address))
        #expect(scrubbed.hasPrefix("peer ") && scrubbed.hasSuffix(" replied"))
        #expect(scrubbed.contains(Redactor.placeholder))
    }

    @Test(arguments: ["Version 1.2.3 (45)", "Model: Mac17,8", "Rows: 3456", "Generated: 2026-09-27T10:15:30Z",
                      "std::vector", "Size: 1.2 MB", "Readings: 42"])
    func scrubKeepsOrdinaryText(text: String) {
        #expect(Redactor.scrub(text) == text)
    }

    @Test func valueRedaction() {
        #expect(Redactor.value("Home", redact: true) == Redactor.placeholder)
        #expect(Redactor.value("Home", redact: false) == "Home")
        #expect(Redactor.value(nil, redact: false) == "–")
        #expect(Redactor.value("", redact: true) == "–")
    }
}
