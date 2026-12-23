import AppKit
import CoreBluetooth
import CoreLocation
import EventKit
import IOBluetooth
import ServiceManagement
import StatDeckCore
import UserNotifications
import os

// MARK: - Notifications

/// Delivers rule notifications. Authorization is requested only when the user enables a
/// notification rule or turns notifications on, after an in-app explanation.
@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    var onOpen: ((UUID?) -> Void)?

    override init() {
        super.init()
        center.delegate = self
    }

    func authorizationState() async -> PermissionState {
        let settings = await center.notificationSettings()
        return PermissionMapping.notifications(rawStatus: settings.authorizationStatus.rawValue)
    }

    @discardableResult
    func requestAuthorization() async -> PermissionState {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await authorizationState()
    }

    func deliver(_ event: RuleEvent) {
        let content = UNMutableNotificationContent()
        content.title = event.ruleName
        content.body = event.message
        content.threadIdentifier = event.ruleID.uuidString
        content.userInfo = ["ruleID": event.ruleID.uuidString]
        content.interruptionLevel = event.severity == .persistent ? .active : .passive
        if let sound = event.soundName {
            content.sound = sound == "default" ? .default : UNNotificationSound(named: UNNotificationSoundName(sound))
        }
        // One notification identifier per rule and kind: a newer event replaces an older
        // undelivered one instead of stacking duplicates.
        let request = UNNotificationRequest(identifier: "\(event.ruleID.uuidString)-\(event.kind.rawValue)", content: content, trigger: nil)
        center.add(request) { error in
            if let error { DeckLog.rules.error("Notification failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = (response.notification.request.content.userInfo["ruleID"] as? String).flatMap(UUID.init(uuidString:))
        await MainActor.run { self.onOpen?(id) }
    }
}

// MARK: - Location

/// Location is used only for "weather at my current location" and to unlock Wi-Fi names.
/// No reverse geocoding is performed, so coordinates are never sent to Apple's geocoder.
@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?
    var onAuthorizationChange: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        let status = manager.authorizationStatus
        authorized.withLock { $0 = Self.isAuthorized(status) }
    }

    var state: PermissionState {
        PermissionMapping.location(rawStatus: Int(manager.authorizationStatus.rawValue),
                                   servicesEnabled: CLLocationManager.locationServicesEnabled())
    }

    /// Read from collector threads (Wi-Fi). Kept current by the authorization callback, which
    /// a location manager also delivers once right after it is created.
    nonisolated var isAuthorizedSnapshot: Bool { authorized.withLock { $0 } }
    private nonisolated let authorized = OSAllocatedUnfairLock(initialState: false)

    nonisolated private static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedAlways || status == .authorized
    }

    func requestAuthorization() {
        manager.requestWhenInUseAuthorization()
    }

    func currentLocation() async -> CLLocation? {
        guard state == .granted else { return nil }
        if let recent = manager.location, recent.timestamp.timeIntervalSinceNow > -900 { return recent }
        return await withCheckedContinuation { continuation in
            self.continuation?.resume(returning: nil)
            self.continuation = continuation
            manager.requestLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last
        Task { @MainActor in
            self.continuation?.resume(returning: location)
            self.continuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in
            self.continuation?.resume(returning: nil)
            self.continuation = nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        authorized.withLock { $0 = Self.isAuthorized(status) }
        Task { @MainActor in self.onAuthorizationChange?() }
    }
}

// MARK: - Calendar

struct CalendarEventItem: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarTitle: String
    var calendarColor: CGColor?
    var location: String?

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.start == b.start }
    func hash(into hasher: inout Hasher) { hasher.combine(id); hasher.combine(start) }
}

struct CalendarSource: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var sourceTitle: String
    var color: CGColor?
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

@MainActor
final class CalendarService {
    private var store = EKEventStore()

    var state: PermissionState {
        PermissionMapping.calendars(rawStatus: EKEventStore.authorizationStatus(for: .event).rawValue)
    }

    func requestAccess() async -> PermissionState {
        _ = try? await store.requestFullAccessToEvents()
        store = EKEventStore()   // a fresh store picks up the new authorization
        return state
    }

    func calendars() -> [CalendarSource] {
        guard state == .granted else { return [] }
        return store.calendars(for: .event).map {
            CalendarSource(id: $0.calendarIdentifier, title: $0.title, sourceTitle: $0.source?.title ?? "", color: $0.cgColor)
        }.sorted { ($0.sourceTitle, $0.title) < ($1.sourceTitle, $1.title) }
    }

    func upcomingEvents(hours: Int, calendarIDs: [String], now: Date = Date()) -> [CalendarEventItem] {
        Array(events(from: now.addingTimeInterval(-3600), to: now.addingTimeInterval(Double(hours) * 3600), calendarIDs: calendarIDs)
            .filter { $0.end > now }
            .prefix(50))
    }

    /// Events overlapping a date range, sorted by start. Reads the local EventKit store only.
    func events(from start: Date, to end: Date, calendarIDs: [String], limit: Int = 400) -> [CalendarEventItem] {
        guard state == .granted, end > start else { return [] }
        let all = store.calendars(for: .event)
        let selected = calendarIDs.isEmpty ? all : all.filter { calendarIDs.contains($0.calendarIdentifier) }
        guard !selected.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: selected)
        return store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(limit)
            .map { CalendarEventItem(id: $0.eventIdentifier ?? UUID().uuidString, title: $0.title ?? "", start: $0.startDate,
                                     end: $0.endDate, isAllDay: $0.isAllDay, calendarTitle: $0.calendar?.title ?? "",
                                     calendarColor: $0.calendar?.cgColor, location: $0.location) }
    }
}

// MARK: - Bluetooth accessories

/// AirPods / Beats component battery levels via IOBluetooth. Created only after the user
/// enables Bluetooth accessory monitoring, because first use triggers the Bluetooth prompt.
/// The battery properties are not part of IOBluetooth's documented API, so each is read
/// only if the device responds to it, and missing values are simply omitted.
struct BluetoothAccessoryProvider: AccessoryBatteryProvider {
    func readAccessories() async -> [AccessoryBattery] {
        await MainActor.run { Self.read() }
    }

    @MainActor
    private static func read() -> [AccessoryBattery] {
        guard CBCentralManager.authorization == .allowedAlways else { return [] }
        guard let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
        var result: [AccessoryBattery] = []
        for device in devices where device.isConnected() {
            var levels: [AccessoryBattery.Component: Double] = [:]
            let keys: [(String, AccessoryBattery.Component)] = [
                ("batteryPercentLeft", .left), ("batteryPercentRight", .right),
                ("batteryPercentCase", .caseUnit), ("batteryPercentSingle", .single),
            ]
            for (key, component) in keys where device.responds(to: NSSelectorFromString(key)) {
                if let number = device.value(forKey: key) as? NSNumber, (1...100).contains(number.intValue) {
                    levels[component] = number.doubleValue / 100
                }
            }
            guard !levels.isEmpty else { continue }
            let name = device.name ?? String(localized: "Bluetooth accessory")
            result.append(AccessoryBattery(id: "bt:\(device.addressString ?? name)", name: name,
                                           category: levels.keys.contains(.left) ? "Headphones" : "Other",
                                           levels: levels, isCharging: nil, source: String(localized: "Bluetooth")))
        }
        return result
    }

    @MainActor
    static var permissionState: PermissionState {
        PermissionMapping.bluetooth(rawStatus: CBCentralManager.authorization.rawValue)
    }
}

/// Holding a central manager is what triggers the system Bluetooth prompt.
@MainActor
final class BluetoothAuthorizer: NSObject, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    var onChange: (() -> Void)?

    func request() {
        guard manager == nil else { return }
        manager = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in self.onChange?() }
    }
}

// MARK: - Login item

@MainActor
enum LoginItemService {
    static var state: PermissionState {
        PermissionMapping.loginItem(rawStatus: SMAppService.mainApp.status.rawValue)
    }

    static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

// MARK: - Self monitoring

/// StatDeck's own resource use, shown in About & Diagnostics.
struct SelfUsage: Sendable {
    var cpuFraction: Double      // of one core
    var residentBytes: UInt64
    var footprintBytes: UInt64
    var wakeupsPerSecond: Double
}

actor SelfMonitor {
    private var lastCPU: UInt64 = 0
    private var lastWakeups: UInt64 = 0
    private var lastTime: Double = 0

    func sample() -> SelfUsage? {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        }
        guard status == 0 else { return nil }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let cpu = (info.ri_user_time + info.ri_system_time) * UInt64(timebase.numer) / UInt64(max(1, timebase.denom))
        let wakeups = info.ri_pkg_idle_wkups + info.ri_interrupt_wkups
        let now = MonotonicClock.uptimeSeconds()
        defer { lastCPU = cpu; lastWakeups = wakeups; lastTime = now }
        guard lastTime > 0, now > lastTime else { return nil }
        let elapsed = now - lastTime
        var task = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &task) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return SelfUsage(cpuFraction: Double(cpu - lastCPU) / 1e9 / elapsed, residentBytes: UInt64(task.resident_size),
                         footprintBytes: info.ri_phys_footprint,
                         wakeupsPerSecond: Double(wakeups &- lastWakeups) / elapsed)
    }
}
