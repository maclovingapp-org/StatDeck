import Foundation
import Testing
@testable import StatDeckCore

@Suite("Unsupported and unavailable providers")
struct UnsupportedProviderTests {
    // MARK: Measured

    @Test func valueIsHiddenWhenNotUsable() {
        #expect(Measured<Double>(42, .unsupported("No sensor")).value == nil)
        #expect(Measured<Double>(42, .restricted("Needs permission")).value == nil)
        #expect(Measured<Double>(42, .unavailable("Disconnected")).value == nil)
        #expect(Measured<Double>(42, .available).value == 42)
        #expect(Measured<Double>(42, .estimated("Modelled")).value == 42)
    }

    @Test func missingValueIsNeverReportedAsAvailable() {
        let m = Measured<Double>(nil, .available)
        #expect(m.availability == .unavailable("No reading yet."))
        #expect(m.availability.explanation == "No reading yet.")
        // An explicit non-available state is kept as given.
        #expect(Measured<Double>(nil, .unsupported("x")).availability == .unsupported("x"))
        #expect(Measured<Double>(nil, .estimated("model")).availability == .estimated("model"))
    }

    @Test func convenienceConstructors() {
        #expect(Measured<Double>.unsupported("a") == Measured(nil, .unsupported("a")))
        #expect(Measured<Double>.restricted("b").availability == .restricted("b"))
        #expect(Measured<String>.unavailable("c").value == nil)
    }

    @Test func availabilityUsabilityAndExplanations() {
        #expect(Availability.available.isUsable && Availability.available.explanation == nil)
        #expect(Availability.estimated("e").isUsable && Availability.estimated("e").explanation == "e")
        for state in [Availability.unavailable("u"), .restricted("r"), .unsupported("s")] {
            #expect(!state.isUsable)
            #expect(state.explanation != nil)
        }
        #expect(Set([Availability.available, .estimated(""), .unavailable(""), .restricted(""), .unsupported("")].map(\.label)).count == 5)
    }

    @Test func availabilityRoundTripsThroughCodable() throws {
        let states: [Availability] = [.available, .estimated("e"), .unavailable("u"), .restricted("r"), .unsupported("s")]
        #expect(try JSONDecoder().decode([Availability].self, from: JSONEncoder().encode(states)) == states)
    }

    // MARK: Telemetry and propagation

    @Test func placeholderTelemetryCarriesNoValues() {
        let reading = PowerTelemetryReading.unavailable
        for measured in [reading.cpuWatts, reading.gpuWatts, reading.aneWatts, reading.dramWatts, reading.gpuFrequencyMHz] {
            #expect(measured.value == nil)
            #expect(!measured.availability.isUsable)
        }
        #expect(reading.clusterFrequencyMHz.isEmpty)
        #expect(!reading.clusterFrequencyNote.isUsable)
    }

    @Test func unsupportedTelemetryPropagatesUnchanged() {
        // How the CPU and GPU collectors hand an unsupported reading to their snapshots.
        let reason = "The IOReport energy model is not available on this Mac."
        let reading = PowerTelemetryReading(cpuWatts: .unsupported(reason), gpuWatts: .unsupported(reason),
                                            aneWatts: .unsupported(reason), dramWatts: .unsupported(reason),
                                            clusterFrequencyMHz: [:], clusterFrequencyNote: .unsupported(reason),
                                            gpuFrequencyMHz: .unsupported(reason))
        let frequency = Measured<Double>(nil, reading.clusterFrequencyNote)
        #expect(frequency.availability == .unsupported(reason))
        let gpu = GPUDevice(id: "1", name: "Apple GPU", utilization: Measured(0.3), rendererUtilization: Measured(0.2),
                            tilerUtilization: Measured(0.1), memoryInUse: .unsupported("n/a"), memoryAllocated: .unsupported("n/a"),
                            frequencyMHz: reading.gpuFrequencyMHz, powerWatts: reading.gpuWatts,
                            temperature: .unsupported("No validated sensor"), isIntegrated: true)
        #expect(gpu.powerWatts.value == nil && gpu.powerWatts.availability.explanation == reason)
        // History records only usable values.
        let keys = SeriesExtractor.values(from: .gpu(GPUSnapshot(devices: [gpu], frameRate: .unsupported("n/a"))),
                                          favoriteSensors: []).map(\.0)
        #expect(keys == [.gpuUtilization])
    }

    @Test func unsupportedMetricsNeverTriggerRules() {
        var context = RuleContext()
        context.sensors = CoreFixtures.sensors(soc: .unsupported("No die sensor"), systemPower: .unsupported("No PSTR"))
        context.power = CoreFixtures.power(source: .ac, systemPower: .unsupported("No PSTR"))
        context.gpu = GPUSnapshot(devices: [], frameRate: .unsupported("n/a"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(context.value(for: .socTemperature, now: now) == .unavailable)
        #expect(context.value(for: .systemPower, now: now) == .unavailable)
        #expect(context.value(for: .gpuUsage, now: now) == .unavailable)

        var engine = RuleEngine()
        let rules = [Rule(name: "Hot", metric: .socTemperature, comparison: .above, threshold: -100, cooldown: 0),
                     Rule(name: "Power", metric: .systemPower, comparison: .below, threshold: 1_000, cooldown: 0),
                     Rule(name: "GPU", metric: .gpuUsage, comparison: .above, threshold: -1, cooldown: 0)]
        #expect(engine.evaluate(rules: rules, context: context, now: now).isEmpty)

        // A sensor provider that is unsupported falls back to the power provider's reading.
        context.power = CoreFixtures.power(source: .ac, systemPower: Measured(18.5))
        #expect(context.value(for: .systemPower, now: now) == .number(18.5))
    }

    @Test func domainSamplesReportTheirDomain() {
        #expect(DomainSample.cpu(CoreFixtures.cpu(total: 0)).domain == .cpu)
        #expect(DomainSample.wifi(nil).domain == .wifi)
        #expect(DomainSample.accessories(AccessorySnapshot(accessories: [], note: .unavailable("none"))).domain == .accessories)
        #expect(DomainSample.diskHealth(DiskHealthSnapshot(disks: [], note: .unsupported("no NVMe"))).domain == .diskHealth)
    }

    // MARK: Accessories

    private func accessory(_ name: String, levels: [AccessoryBattery.Component: Double], source: String) -> AccessoryBattery {
        AccessoryBattery(id: "\(source):\(name)", name: name, category: "Other", levels: levels, isCharging: nil, source: source)
    }

    @Test func mergePrefersBluetoothEntriesForTheSameDevice() {
        let hid = [accessory("Magic Keyboard", levels: [.single: 0.8], source: "hid"),
                   accessory("AirPods Pro", levels: [.single: 0.5], source: "hid")]
        let bluetooth = [accessory("airpods pro", levels: [.left: 0.6, .right: 0.4, .caseUnit: 0.9], source: "bt")]
        let merged = AccessoryMerge.merge(hid: hid, bluetooth: bluetooth)
        #expect(merged.count == 2)
        #expect(merged.map(\.name) == ["airpods pro", "Magic Keyboard"])
        let airpods = merged[0]
        #expect(airpods.source == "bt")
        #expect(airpods.levels.count == 3)
        #expect(airpods.lowestLevel == 0.4)
    }

    @Test func mergeWithoutBluetoothKeepsHIDDevicesSorted() {
        let hid = [accessory("Magic Trackpad", levels: [.single: 0.3], source: "hid"),
                   accessory("Magic Keyboard", levels: [.single: 0.8], source: "hid")]
        #expect(AccessoryMerge.merge(hid: hid, bluetooth: []).map(\.name) == ["Magic Keyboard", "Magic Trackpad"])
        #expect(AccessoryMerge.merge(hid: [], bluetooth: []).isEmpty)
        #expect(accessory("Empty", levels: [:], source: "hid").lowestLevel == nil)
    }

    @Test func accessoryCategories() {
        #expect(AccessoryMerge.category(for: "Magic Keyboard with Touch ID", props: [:]) == "Keyboard")
        #expect(AccessoryMerge.category(for: "Magic Trackpad", props: [:]) == "Trackpad")
        #expect(AccessoryMerge.category(for: "MX Master Mouse", props: [:]) == "Mouse")
        #expect(AccessoryMerge.category(for: "Beats Studio", props: [:]) == "Headphones")
        #expect(AccessoryMerge.category(for: "Widget", props: ["PrimaryUsagePage": 1, "PrimaryUsage": 6]) == "Keyboard")
        #expect(AccessoryMerge.category(for: "Widget", props: ["PrimaryUsagePage": 1, "PrimaryUsage": 2]) == "Mouse")
        #expect(AccessoryMerge.category(for: "Widget", props: ["PrimaryUsagePage": 12, "PrimaryUsage": 6]) == "Other")
    }
}

@Suite struct EnergyWindowTests {
    @Test func burstyCountersAverageOverTheWindow() {
        var window = EnergyWindow()
        // A counter that publishes 30 J every third second reads 0, 0, 30 per 1 s delta.
        for step in 0..<12 { window.add(joules: step % 3 == 2 ? 30 : 0, seconds: 1) }
        #expect(abs(window.watts - 10) < 0.01)
    }

    @Test func oldEntriesFallOutOfTheWindow() {
        var window = EnergyWindow()
        for _ in 0..<12 { window.add(joules: 100, seconds: 1) }
        for _ in 0..<12 { window.add(joules: 10, seconds: 1) }
        #expect(abs(window.watts - 10) < 0.01)
    }

    @Test func invalidSamplesAreIgnored() {
        var window = EnergyWindow()
        window.add(joules: .nan, seconds: 1)
        window.add(joules: -5, seconds: 1)
        window.add(joules: 5, seconds: 0)
        #expect(window.watts == 0)
    }
}
