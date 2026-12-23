import Foundation
import IOKit.ps
import Testing
@testable import StatDeckCore

@Suite("Power math")
struct PowerMathTests {
    /// An IOPowerSources description as macOS publishes it (minutes for times, -1 = unknown).
    private func source(current: Int = 50, max: Int = 100, charging: Bool = false, charged: Bool? = nil, onAC: Bool,
                        timeToEmpty: Int? = nil, timeToFull: Int? = nil, health: String? = nil) -> [String: Any] {
        var d: [String: Any] = [
            kIOPSCurrentCapacityKey: current, kIOPSMaxCapacityKey: max, kIOPSIsChargingKey: charging,
            kIOPSPowerSourceStateKey: onAC ? kIOPSACPowerValue : kIOPSBatteryPowerValue,
        ]
        if let charged { d[kIOPSIsChargedKey] = charged }
        if let timeToEmpty { d[kIOPSTimeToEmptyKey] = timeToEmpty }
        if let timeToFull { d[kIOPSTimeToFullChargeKey] = timeToFull }
        if let health { d["BatteryHealthCondition"] = health }
        return d
    }

    // MARK: Charge state

    @Test func chargingState() {
        let b = PowerMath.battery(from: source(current: 40, charging: true, onAC: true, timeToEmpty: 300, timeToFull: 90),
                                  registry: nil)
        #expect(b.state == .charging)
        #expect(b.percentage == 0.4)
        #expect(b.timeToFull == 5_400)          // minutes → seconds
        #expect(b.timeToEmpty == nil)           // not meaningful while charging
        #expect(b.isOptimizedChargingEngaged == nil)
    }

    @Test func dischargingState() {
        let b = PowerMath.battery(from: source(current: 75, onAC: false, timeToEmpty: 120, timeToFull: 30), registry: nil)
        #expect(b.state == .discharging)
        #expect(b.timeToEmpty == 7_200)
        #expect(b.timeToFull == nil)
    }

    @Test(arguments: [-1, 0])
    func unknownTimesAreNil(minutes: Int) {
        let discharging = PowerMath.battery(from: source(onAC: false, timeToEmpty: minutes), registry: nil)
        #expect(discharging.timeToEmpty == nil)
        let charging = PowerMath.battery(from: source(charging: true, onAC: true, timeToFull: minutes), registry: nil)
        #expect(charging.timeToFull == nil)
    }

    @Test func chargedState() {
        #expect(PowerMath.battery(from: source(current: 97, charged: true, onAC: true), registry: nil).state == .charged)
        // Full on AC counts as charged even without the flag.
        #expect(PowerMath.battery(from: source(current: 100, onAC: true), registry: nil).state == .charged)
    }

    @Test func notChargingState() {
        let registry: [String: Any] = ["ChargerData": ["NotChargingReason": 4]]
        let held = PowerMath.battery(from: source(current: 80, onAC: true), registry: registry)
        #expect(held.state == .notCharging)
        #expect(held.isOptimizedChargingEngaged == true)
        #expect(held.notChargingReason != nil)
        let noReason = PowerMath.battery(from: source(current: 80, onAC: true), registry: ["ChargerData": ["NotChargingReason": 0]])
        #expect(noReason.state == .notCharging)
        #expect(noReason.notChargingReason == nil)
        // A reason is only reported while not charging.
        let charging = PowerMath.battery(from: source(current: 80, charging: true, onAC: true), registry: registry)
        #expect(charging.notChargingReason == nil)
    }

    @Test func percentageIsClampedAndSafe() {
        #expect(PowerMath.battery(from: source(current: 120, max: 100, onAC: false), registry: nil).percentage == 1)
        #expect(PowerMath.battery(from: source(current: 50, max: 0, onAC: false), registry: nil).percentage == 0)
        #expect(PowerMath.battery(from: [:], registry: nil).state == .discharging)
    }

    // MARK: Registry conversions

    @Test func registryValuesAreConverted() throws {
        let registry: [String: Any] = [
            "DesignCapacity": 5_000, "AppleRawMaxCapacity": 4_500, "AppleRawCurrentCapacity": 2_250, "CycleCount": 321,
            "Voltage": 12_500, "Amperage": NSNumber(value: Int64(-1_500)), "Temperature": 3_050,
        ]
        let b = PowerMath.battery(from: source(onAC: false), registry: registry)
        #expect(b.designCapacitymAh == 5_000 && b.fullChargeCapacitymAh == 4_500 && b.currentCapacitymAh == 2_250)
        #expect(b.healthFraction == 0.9)
        #expect(b.cycleCount == 321)
        #expect(b.voltage == 12.5)
        #expect(b.amperage == -1.5)
        #expect(try #require(b.watts) == 12.5 * -1.5)
        #expect(b.temperatureCelsius == 30.5)
    }

    @Test func batteryDataIsTheFallbackForCapacities() {
        let registry: [String: Any] = ["BatteryData": ["DesignCapacity": 6_000, "FullChargeCapacity": 5_400, "RemainingCapacity": 100]]
        let b = PowerMath.battery(from: source(onAC: false), registry: registry)
        #expect(b.designCapacitymAh == 6_000 && b.fullChargeCapacitymAh == 5_400 && b.currentCapacitymAh == 100)
    }

    @Test func implausibleBatteryTemperatureIsDropped() {
        let b = PowerMath.battery(from: source(onAC: false), registry: ["Temperature": 20_000])
        #expect(b.temperatureCelsius == nil)
    }

    @Test func signedMilliampsFromUnsignedStorage() {
        #expect(PowerMath.signedMilliamps(1_500) == 1_500)
        #expect(PowerMath.signedMilliamps(-1_500) == -1_500)
        #expect(PowerMath.signedMilliamps(0) == 0)
        // Two's-complement values stored as UInt64 (exactly representable as Double).
        #expect(PowerMath.signedMilliamps(18_446_744_073_709_549_568) == -2_048)
        #expect(PowerMath.signedMilliamps(18_446_744_073_709_547_520) == -4_096)
    }

    @Test func batteryHealthConditionIsLocalised() {
        #expect(PowerMath.battery(from: source(onAC: false, health: "Good"), registry: nil).condition == "Normal")
        #expect(PowerMath.battery(from: source(onAC: false, health: "Poor"), registry: nil).condition == "Service recommended")
        #expect(PowerMath.localizedCondition("Check Battery") == "Service recommended")
        #expect(PowerMath.localizedCondition("Permanent Battery Failure") == "Service required")
        #expect(PowerMath.localizedCondition("Brand New Condition") == "Brand New Condition")
        #expect(PowerMath.battery(from: source(onAC: false), registry: nil).condition == nil)
    }

    // MARK: Adapter and energy mode

    @Test func adapterDetailsAreParsed() throws {
        let registry: [String: Any] = [
            "ExternalConnected": true,
            "AdapterDetails": ["Watts": 96, "Name": "96W USB-C Power Adapter", "AdapterVoltage": 20_000, "Current": 4_800,
                               "IsWireless": false],
        ]
        let adapter = try #require(PowerMath.adapter(from: registry))
        #expect(adapter.name == "96W USB-C Power Adapter")
        #expect(adapter.watts == 96)
        #expect(adapter.voltage == 20)
        #expect(adapter.current == 4.8)
        #expect(adapter.isWireless == false)
    }

    @Test func adapterFallbacksAndAbsence() throws {
        let unnamed = try #require(PowerMath.adapter(from: ["ExternalConnected": true,
                                                            "AdapterDetails": ["Watts": 0, "Description": "pd charger"]]))
        #expect(unnamed.name == "pd charger")
        #expect(unnamed.watts == nil)           // zero watts means "not reported"
        #expect(unnamed.voltage == nil && unnamed.current == nil && unnamed.isWireless == nil)
        #expect(PowerMath.adapter(from: ["ExternalConnected": false, "AdapterDetails": ["Watts": 30]]) == nil)
        #expect(PowerMath.adapter(from: ["ExternalConnected": true]) == nil)
        #expect(PowerMath.adapter(from: [:]) == nil)
    }

    @Test func energyMode() {
        #expect(PowerMath.energyMode(lowPowerEnabled: true, highPowerPreference: true) == .lowPower)
        #expect(PowerMath.energyMode(lowPowerEnabled: false, highPowerPreference: true) == .highPower)
        #expect(PowerMath.energyMode(lowPowerEnabled: false, highPowerPreference: false) == .automatic)
        #expect(PowerMath.energyMode(lowPowerEnabled: false, highPowerPreference: nil) == .automatic)
    }

    @Test func snapshotChargeStateWithoutBattery() {
        #expect(CoreFixtures.power(source: .ac).chargeState == .noBattery)
        #expect(CoreFixtures.power(source: .battery, battery: CoreFixtures.battery(percentage: 1, state: .charged)).chargeState == .charged)
        let noVoltage = BatteryInfo(percentage: 0.5, state: .discharging, timeToEmpty: nil, timeToFull: nil, cycleCount: nil,
                                    designCapacitymAh: 0, fullChargeCapacitymAh: 100, currentCapacitymAh: nil, condition: nil,
                                    voltage: nil, amperage: -1, temperatureCelsius: nil, isOptimizedChargingEngaged: nil,
                                    notChargingReason: nil)
        #expect(noVoltage.watts == nil)
        #expect(noVoltage.healthFraction == nil)   // design capacity of zero is not a valid baseline
    }
}
