import Foundation
import IOKit

/// Reads accessory battery levels, only after the user enables accessory monitoring.
///
/// Two sources are used:
/// 1. HID services that publish `BatteryPercent` in the I/O Registry (Magic Keyboard,
///    Mouse and Trackpad, and some third-party devices). No permission is required.
/// 2. Optionally, a Bluetooth provider injected by the app (IOBluetooth), which reports
///    AirPods/Beats left, right and case levels when macOS exposes them. That provider is
///    only created after the user explicitly enables it, because it requires Bluetooth access.
public protocol AccessoryBatteryProvider: Sendable {
    func readAccessories() async -> [AccessoryBattery]
}

public actor AccessoryCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .accessories
    private var bluetooth: (any AccessoryBatteryProvider)?

    public init(bluetooth: (any AccessoryBatteryProvider)?) {
        self.bluetooth = bluetooth
    }

    public func setBluetoothProvider(_ provider: (any AccessoryBatteryProvider)?) { bluetooth = provider }
    public func resetBaseline() {}

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        var accessories = Self.readHIDBatteries()
        if let bluetooth {
            let extra = await bluetooth.readAccessories()
            accessories = AccessoryMerge.merge(hid: accessories, bluetooth: extra)
        }
        let note: Availability = accessories.isEmpty
            ? .unavailable(String(localized: "No connected accessory is publishing a battery level. Some devices and firmware versions do not report it consistently."))
            : .available
        return .accessories(AccessorySnapshot(accessories: accessories, note: note))
    }

    static func readHIDBatteries() -> [AccessoryBattery] {
        var result: [AccessoryBattery] = []
        var seen = Set<String>()
        for className in ["AppleDeviceManagementHIDEventService", "IOHIDDevice"] {
            IORegistry.forEachService(className: className) { service in
                guard let props = IORegistry.properties(of: service),
                      let percent = props.double("BatteryPercent"), (0...100).contains(percent) else { return }
                let address = props.string("DeviceAddress") ?? props.string("SerialNumber")
                let product = (props.string("Product") ?? "").trimmingCharacters(in: .whitespaces)
                let key = address ?? "\(product)#\(props.int("ProductID") ?? 0)#\(IORegistry.entryID(of: service))"
                guard !seen.contains(key) else { return }
                seen.insert(key)
                let name = product.isEmpty ? String(localized: "Accessory (name not published)") : product
                result.append(AccessoryBattery(
                    id: "hid:\(key)", name: name, category: AccessoryMerge.category(for: name, props: props),
                    levels: [.single: percent / 100],
                    isCharging: props.int("BatteryStatusFlags").map { $0 & 0x3 != 0 },
                    source: String(localized: "I/O Registry (HID)")))
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

public enum AccessoryMerge {
    /// Deduplicates devices seen by both sources, preferring the Bluetooth entry when it has
    /// component levels (left/right/case).
    public static func merge(hid: [AccessoryBattery], bluetooth: [AccessoryBattery]) -> [AccessoryBattery] {
        var result = bluetooth
        let names = Set(bluetooth.map { $0.name.lowercased() })
        for device in hid where !names.contains(device.name.lowercased()) {
            result.append(device)
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func category(for name: String, props: [String: Any]) -> String {
        let lower = name.lowercased()
        if lower.contains("keyboard") { return "Keyboard" }
        if lower.contains("trackpad") { return "Trackpad" }
        if lower.contains("mouse") { return "Mouse" }
        if lower.contains("airpods") || lower.contains("beats") || lower.contains("headphone") { return "Headphones" }
        if let usage = props.int("PrimaryUsage"), props.int("PrimaryUsagePage") == 1 {
            if usage == 6 { return "Keyboard" }
            if usage == 2 { return "Mouse" }
        }
        return "Other"
    }
}
