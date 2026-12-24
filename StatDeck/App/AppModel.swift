import AppKit
import MaclovingKit
import Observation
import StatDeckCore
import SwiftUI
import os

/// Root state and coordination for the whole app. UI state lives here on the main actor;
/// sampling, persistence and weather run in their own actors.
@MainActor
@Observable
final class AppModel {
    // MARK: Public state
    var settings: DeckSettings {
        didSet { settingsDidChange(from: oldValue) }
    }
    let live = LiveData()
    /// Bumped by the Find command to focus the top bar's filter field.
    var findRequest = 0

    /// The main window's section. Only monitor sections live there; configuration opens in
    /// the Settings window (`AppDelegate.open(_:)` routes either way).
    var selection: DeckSection = .overview {
        didSet { updateVisibleDomains() }
    }
    /// The Settings window's category, and the panel its search asked to reveal.
    var settingsSelection: DeckSection = .general
    var settingsScrollTarget: String?
    var isPaused = false
    var showOnboarding = false
    var permissionStates: [PermissionKind: PermissionState] = [:]
    var ruleStatuses: [UUID: RuleStatus] = [:]
    /// Changes only when a rule starts or stops being active; `ruleStatuses` changes with
    /// every value, so views that just need the count (the sidebar badge) read this.
    var activeRuleCount = 0
    var ruleHistory: [RuleEventRecord] = []
    var calendarEvents: [CalendarEventItem] = []
    var calendarSources: [CalendarSource] = []
    var historyStatistics: HistoryStatistics?
    var selfUsage: SelfUsage?
    var settingsRecoveredFromBackup = false
    var lastError: String?
    var pendingNotificationExplanation = false
    var changes: [ChangeFeed.Entry] = []
    /// Overview headline, stored so the window chrome only updates when the words change.
    var headline = ""

    let version = VersionInfo.current()
    /// Sparkle updates from macloving.app. Started at launch, never in UI-test or QA runs
    /// (they pass an isolated data directory), so those never contact the update server.
    private(set) var macloving: Macloving?
    let topology: CPUTopology
    let paths: DataPaths
    @ObservationIgnored let history: HistoryStore
    @ObservationIgnored let coordinator: SamplingCoordinator
    @ObservationIgnored let weatherService: WeatherService
    @ObservationIgnored let geocoder = OpenMeteoGeocoder()
    @ObservationIgnored let notifications = NotificationService()
    @ObservationIgnored let location = LocationService()
    @ObservationIgnored let calendar = CalendarService()
    @ObservationIgnored let bluetoothAuthorizer = BluetoothAuthorizer()
    @ObservationIgnored private let settingsStore: SettingsStore
    @ObservationIgnored private let selfMonitor = SelfMonitor()
    @ObservationIgnored private var ruleEngine = RuleEngine()
    @ObservationIgnored private var ruleContext = RuleContext()
    @ObservationIgnored private var consumers: [Task<Void, Never>] = []
    @ObservationIgnored private var menuVisibleDomains: Set<MetricDomain> = []
    @ObservationIgnored private var openMenuKind: InstrumentKind?
    @ObservationIgnored private var windowVisible = false
    @ObservationIgnored private var collectors: Collectors!
    @ObservationIgnored var onSettingsApplied: ((DeckSettings, DeckSettings?) -> Void)?
    /// Called after each batch with the domains it measured.
    @ObservationIgnored var onSampleBatch: ((Set<MetricDomain>) -> Void)?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private let changeFeed = ChangeFeed()
    @ObservationIgnored let statusHistory = StatusHistory()
    @ObservationIgnored weak var statusBar: StatusBarController?

    func startUpdates() {
        guard macloving == nil, LaunchOptions.dataDirectory == nil else { return }
        macloving = Macloving(appSlug: "statdeck")
    }

    struct Collectors {
        var telemetry: PowerTelemetry
        var sensors: SensorCollector
        var disks: DiskCollector
        var latency: LatencyCollector
        var weather: WeatherCollector
        var accessories: AccessoryCollector
        var processes: ProcessCollector
    }

    struct DataPaths {
        var support: URL
        var caches: URL
        var settingsDirectory: URL { support }
        var historyDatabase: URL { support.appendingPathComponent("History", isDirectory: true).appendingPathComponent("history.sqlite") }
        var weatherCache: URL { caches.appendingPathComponent("Weather", isDirectory: true) }

        static func resolve() -> DataPaths {
            // UI tests and QA runs pass -StatDeckDataDirectory to isolate their data.
            if let override = LaunchOptions.dataDirectory {
                let root = URL(fileURLWithPath: override, isDirectory: true)
                return DataPaths(support: root.appendingPathComponent("Support"), caches: root.appendingPathComponent("Caches"))
            }
            let fm = FileManager.default
            let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("StatDeck", isDirectory: true)
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("app.statdeck.StatDeck", isDirectory: true)
            return DataPaths(support: support, caches: caches)
        }
    }

    // MARK: Lifecycle

    init() {
        paths = DataPaths.resolve()
        if LaunchOptions.resetOnLaunch {
            try? FileManager.default.removeItem(at: paths.support)
            try? FileManager.default.removeItem(at: paths.caches)
        }
        try? FileManager.default.createDirectory(at: paths.support, withIntermediateDirectories: true)
        topology = CPUTopology.discover()
        settingsStore = SettingsStore(directory: paths.settingsDirectory)

        let database: HistoryDatabase?
        do {
            database = try HistoryDatabase.openReplacingDamaged(url: paths.historyDatabase)
        } catch {
            DeckLog.persistence.error("History database unavailable: \(String(describing: error), privacy: .public)")
            database = nil
        }
        history = HistoryStore(database: database)
        weatherService = WeatherService(provider: OpenMeteoProvider(), alerts: NWSAlertProvider(),
                                        cache: WeatherCache(directory: paths.weatherCache))
        settings = DeckSettings.default
        coordinator = SamplingCoordinator(schedules: [:])
    }

    /// Loads settings, builds collectors and starts sampling. Called once at launch.
    func start() async {
        let loaded = await settingsStore.load()
        var initial = loaded.settings
        settingsRecoveredFromBackup = loaded.recovered
        if LaunchOptions.skipOnboarding { initial.onboardingCompleted = true }
        if let preset = LaunchOptions.preset, let layout = StartingLayout(rawValue: preset) {
            initial = DeckSettings.preset(layout)
            initial.onboardingCompleted = true
        }
        settings = initial
        showOnboarding = !settings.onboardingCompleted

        let telemetry = PowerTelemetry()
        let sensors = SensorCollector(telemetry: telemetry, topology: topology)
        let disks = DiskCollector()
        let latency = LatencyCollector(targets: settings.network.latencyTargets)
        let weather = WeatherCollector(service: weatherService)
        let accessories = AccessoryCollector(bluetooth: settings.bluetoothAccessories ? BluetoothAccessoryProvider() : nil)
        let locationAuthorized: @Sendable () -> Bool = { [location] in location.isAuthorizedSnapshot }
        let processes = ProcessCollector(logicalCores: topology.logicalCoreCount)
        await processes.setIncludeSystemProcesses(settings.general.includeSystemProcesses)
        collectors = Collectors(telemetry: telemetry, sensors: sensors, disks: disks, latency: latency, weather: weather,
                                accessories: accessories, processes: processes)

        let all: [any MetricCollector] = [
            CPUCollector(topology: topology, telemetry: telemetry), GPUCollector(telemetry: telemetry),
            processes, MemoryCollector(), disks, DiskHealthCollector(),
            NetworkCollector(), latency, PublicIPCollector(), WiFiCollector(locationAuthorized: locationAuthorized),
            sensors, PowerCollector(), accessories, weather,
        ]
        for collector in all { await coordinator.register(collector) }
        await history.setFavoriteSensors(Set(settings.sensors.favoriteSensorIDs))
        await sensors.setTrackedSensors(Self.trackedSensorIDs(settings))
        await coordinator.updateSchedules(settings.schedules)
        await coordinator.setLowPowerMode(settings.general.reduceSamplingInLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled)
        await sensors.setIncludeRawSMC(settings.sensors.showUnidentifiedKeys && settings.sensors.detailLevel == .detailed)

        let uiStream = await coordinator.subscribe(bufferingNewest: 2)
        let historyStream = await coordinator.subscribe(bufferingNewest: 32)
        consumers.append(Task { [weak self] in
            for await batch in uiStream { self?.consume(batch) }
        })
        let history = self.history
        consumers.append(Task.detached(priority: .utility) {
            for await batch in historyStream { await history.record(batch) }
        })
        await coordinator.start()
        // Weather may wait for a location fix; it must not hold up the first sample.
        Task { await applyWeatherLocations() }
        onSettingsApplied?(settings, nil)
        refreshPermissions()
        refreshCalendar()
        ruleHistory = (try? await historyDatabaseEvents()) ?? []
        startedAt = Date()
    }

    func prepareForTermination() async {
        await coordinator.stop()
        await history.flush(now: Date(), includeOpenBuckets: true)
        await settingsStore.saveNow(settings, appVersion: version.marketing)
    }

    // MARK: Sampling

    @ObservationIgnored private var reportedFirstSample = false

    private func consume(_ batch: SampleBatch) {
        if !reportedFirstSample {
            reportedFirstSample = true
            let elapsed = ProcessStartTime.secondsSinceLaunch()
            DeckLog.app.notice("Launch to first sample: \(Int(elapsed * 1000), privacy: .public) ms")
        }
        live.apply(batch)
        for sample in batch.samples { ruleContext.apply(sample) }
        evaluateRules(now: batch.instant.wall)
        if batch.samples.contains(where: { $0.domain == .disks }) { rememberVolumes() }
        if changeFeed.observe(live) { changes = changeFeed.entries }
        let newHeadline = HealthSummary(model: self).headline
        if newHeadline != headline { headline = newHeadline }
        onSampleBatch?(Set(batch.samples.map(\.domain)))
    }

    /// Sensors read even when no sensor list is open: favourites (recorded in history) and
    /// sensors that rules watch.
    static func trackedSensorIDs(_ settings: DeckSettings) -> Set<String> {
        var ids = Set(settings.sensors.favoriteSensorIDs)
        for rule in settings.rules {
            if case .sensor(let id) = rule.metric { ids.insert(id) }
        }
        return ids
    }

    func setMenuVisible(_ domains: Set<MetricDomain>, kind: InstrumentKind?) {
        menuVisibleDomains = domains
        openMenuKind = kind
        updateVisibleDomains()
    }

    func setWindowVisible(_ visible: Bool) {
        guard visible != windowVisible else { return }
        windowVisible = visible
        updateVisibleDomains()
    }

    private func updateVisibleDomains() {
        var domains = menuVisibleDomains
        if windowVisible { domains.formUnion(selection.domains) }
        let coordinator = self.coordinator
        Task { await coordinator.setVisible(domains) }
        guard let collectors else { return }
        let interactive = !domains.isDisjoint(with: [.cpu, .gpu, .sensors, .power])
        let electrical = windowVisible && selection == .sensors && settings.sensors.detailLevel == .detailed
        // Per-app network usage runs nettop each sample, so only while it is on screen.
        let appNetwork = openMenuKind == .network || (windowVisible && selection == .network)
        let appGPU = openMenuKind == .gpu || (windowVisible && selection == .compute)
        let allSensors = openMenuKind == .sensors || (windowVisible && selection == .sensors)
        let telemetry = collectors.telemetry, sensors = collectors.sensors, processes = collectors.processes
        Task {
            await telemetry.setInteractive(interactive)
            await sensors.setIncludeElectrical(electrical)
            await sensors.setIncludeAllSensors(allSensors)
            await processes.setIncludeNetwork(appNetwork)
            await processes.setIncludeGPU(appGPU)
        }
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        let coordinator = self.coordinator
        Task { await coordinator.setPaused(paused) }
    }

    func systemWillSleep() {
        let coordinator = self.coordinator, history = self.history
        Task {
            await coordinator.systemWillSleep()
            // History is written every few minutes; don't leave the latest rows in memory
            // over a sleep the Mac might not wake from cleanly.
            await history.flush(now: Date())
        }
    }

    func systemDidWake() {
        let coordinator = self.coordinator, telemetry = collectors?.telemetry
        Task {
            // Energy counters kept running during sleep; without a new baseline the first
            // post-wake power reading divides sleep energy by awake time and spikes.
            await telemetry?.reset()
            await coordinator.systemDidWake()
        }
        refreshCalendar()
    }

    func lowPowerModeChanged() {
        let enabled = settings.general.reduceSamplingInLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled
        let coordinator = self.coordinator
        Task { await coordinator.setLowPowerMode(enabled) }
    }

    func refresh(_ domain: MetricDomain) {
        let coordinator = self.coordinator
        Task { await coordinator.refresh(domain) }
    }

    func volumesChanged() {
        guard let disks = collectors?.disks else { return }
        let coordinator = self.coordinator
        Task {
            await disks.invalidateVolumes()
            await coordinator.refresh(.disks)
        }
    }

    // MARK: Settings side effects

    private func settingsDidChange(from old: DeckSettings) {
        guard settings != old else { return }
        let store = settingsStore
        let snapshot = settings
        let marketing = version.marketing
        Task { await store.scheduleSave(snapshot, appVersion: marketing) }
        guard collectors != nil else { return }

        if settings.schedules != old.schedules {
            let coordinator = self.coordinator
            let schedules = settings.schedules
            Task { await coordinator.updateSchedules(schedules) }
        }
        if settings.network.latencyTargets != old.network.latencyTargets {
            let latency = collectors.latency
            let targets = settings.network.latencyTargets
            Task { await latency.setTargets(targets) }
        }
        if settings.weather.locations != old.weather.locations || settings.weather.useCurrentLocation != old.weather.useCurrentLocation
            || settings.weather.enabled != old.weather.enabled {
            Task { await applyWeatherLocations() }
        }
        if settings.sensors.favoriteSensorIDs != old.sensors.favoriteSensorIDs {
            let history = self.history
            let favorites = Set(settings.sensors.favoriteSensorIDs)
            Task { await history.setFavoriteSensors(favorites) }
        }
        if Self.trackedSensorIDs(settings) != Self.trackedSensorIDs(old) {
            let sensors = collectors.sensors, tracked = Self.trackedSensorIDs(settings)
            Task { await sensors.setTrackedSensors(tracked) }
        }
        if settings.sensors.detailLevel != old.sensors.detailLevel { updateVisibleDomains() }
        if settings.sensors.showUnidentifiedKeys != old.sensors.showUnidentifiedKeys || settings.sensors.detailLevel != old.sensors.detailLevel {
            let sensors = collectors.sensors
            let include = settings.sensors.showUnidentifiedKeys && settings.sensors.detailLevel == .detailed
            Task { await sensors.setIncludeRawSMC(include) }
        }
        if settings.bluetoothAccessories != old.bluetoothAccessories || settings.accessoryMonitoring != old.accessoryMonitoring {
            let accessories = collectors.accessories
            let provider: (any AccessoryBatteryProvider)? = settings.bluetoothAccessories ? BluetoothAccessoryProvider() : nil
            Task { await accessories.setBluetoothProvider(provider) }
            if !settings.accessoryMonitoring { live.clearAccessories() }
        }
        if !settings.network.publicIPEnabled && old.network.publicIPEnabled { live.clearPublicIP() }
        if settings.general.includeSystemProcesses != old.general.includeSystemProcesses {
            let processes = collectors.processes, include = settings.general.includeSystemProcesses
            Task { await processes.setIncludeSystemProcesses(include) }
            refreshPermissions()
        }
        if settings.general.reduceSamplingInLowPowerMode != old.general.reduceSamplingInLowPowerMode { lowPowerModeChanged() }
        if settings.time.showUpcomingEvents != old.time.showUpcomingEvents || settings.time.selectedCalendarIDs != old.time.selectedCalendarIDs
            || settings.time.eventsWindowHours != old.time.eventsWindowHours {
            refreshCalendar()
        }
        if settings.rules != old.rules {
            for rule in settings.rules where old.rules.first(where: { $0.id == rule.id }) != rule { ruleEngine.reset(ruleID: rule.id) }
        }
        onSettingsApplied?(settings, old)
    }

    /// Mutates settings through a closure (keeps call sites terse in views).
    func update(_ change: (inout DeckSettings) -> Void) {
        var copy = settings
        change(&copy)
        settings = copy
    }

    // MARK: Weather

    static let currentLocationID = UUID(uuidString: "00000000-0000-0000-0000-00000000C0DE")!

    private func applyWeatherLocations() async {
        guard let weather = collectors?.weather else { return }
        var locations = settings.weather.enabled ? settings.weather.locations : []
        if settings.weather.enabled && settings.weather.useCurrentLocation, let here = await location.currentLocation() {
            let current = OpenMeteoGeocoder.location(named: String(localized: "Current Location"),
                                                     latitude: (here.coordinate.latitude * 100).rounded() / 100,
                                                     longitude: (here.coordinate.longitude * 100).rounded() / 100)
            var withID = current
            withID.id = Self.currentLocationID
            locations.insert(withID, at: 0)
        }
        await weather.setLocations(locations)
        refresh(.weather)
    }

    func refreshWeatherNow() {
        guard let weather = collectors?.weather else { return }
        Task {
            await weather.requestForcedRefresh()
            refresh(.weather)
        }
    }

    var weatherLocations: [SavedLocation] {
        var result = settings.weather.locations
        if settings.weather.useCurrentLocation, live.weather?.reports[Self.currentLocationID] != nil {
            result.insert(SavedLocation(id: Self.currentLocationID, name: String(localized: "Current Location"), region: nil,
                                        countryCode: nil, latitude: 0, longitude: 0, timeZoneIdentifier: TimeZone.current.identifier,
                                        isCurrentLocation: true), at: 0)
        }
        return result
    }

    func clearWeatherCache() async {
        await weatherService.clearCache()
        refreshWeatherNow()
    }

    // MARK: Rules

    private func evaluateRules(now: Date) {
        let formatter = UnitFormatter(units: settings.units)
        let events = ruleEngine.evaluate(rules: settings.rules, context: ruleContext, now: now) { rule, value in
            RuleDescriptions.describe(rule: rule, value: value, formatter: formatter)
        }
        var statuses: [UUID: RuleStatus] = [:]
        for rule in settings.rules { statuses[rule.id] = ruleEngine.status(for: rule, context: ruleContext, now: now) }
        if statuses != ruleStatuses { ruleStatuses = statuses }
        let active = statuses.values.reduce(0) { $0 + ($1.isActive ? 1 : 0) }
        if active != activeRuleCount { activeRuleCount = active }
        for event in events { deliver(event) }
    }

    private func deliver(_ event: RuleEvent) {
        if settings.general.notificationsEnabled { notifications.deliver(event) }
        Task {
            do {
                try await historyDatabase()?.appendRuleEvent(ruleID: event.ruleID, ruleName: event.ruleName, kind: event.kind.rawValue,
                                                             message: event.message, date: event.date)
                ruleHistory = try await historyDatabaseEvents()
            } catch {
                DeckLog.persistence.error("Recording a rule event failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func testRule(_ rule: Rule) {
        let formatter = UnitFormatter(units: settings.units)
        let event = ruleEngine.testEvent(for: rule, context: ruleContext, now: Date()) { rule, value in
            RuleDescriptions.describe(rule: rule, value: value, formatter: formatter)
        }
        deliver(event)
    }

    func currentValue(for metric: RuleMetric) -> RuleValue {
        ruleContext.value(for: metric, now: Date())
    }

    /// Enables notifications for rules: shows the in-app explanation first if the system
    /// has not been asked yet.
    func enableNotifications() async {
        let state = await notifications.authorizationState()
        if state == .notRequested {
            pendingNotificationExplanation = true
            return
        }
        update { $0.general.notificationsEnabled = true }
        refreshPermissions()
    }

    func confirmNotificationRequest() async {
        pendingNotificationExplanation = false
        let state = await notifications.requestAuthorization()
        update { $0.general.notificationsEnabled = state == .granted || state == .limited }
        refreshPermissions()
    }

    private func historyDatabase() -> HistoryDatabase? {
        do {
            return try HistoryDatabase.shared(at: paths.historyDatabase)
        } catch {
            DeckLog.persistence.error("Opening the history database failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func historyDatabaseEvents() async throws -> [RuleEventRecord] {
        try await historyDatabase()?.ruleEvents(limit: 100) ?? []
    }

    func clearRuleHistory() async {
        do {
            try await historyDatabase()?.clearRuleEvents()
            ruleHistory = []
        } catch {
            lastError = String(localized: "Rule history couldn't be cleared: \(error.localizedDescription)")
        }
    }

    // MARK: Permissions

    func refreshPermissions() {
        Task {
            var states: [PermissionKind: PermissionState] = [:]
            states[.notifications] = await notifications.authorizationState()
            states[.location] = location.state
            states[.calendars] = calendar.state
            states[.bluetooth] = BluetoothAccessoryProvider.permissionState
            states[.loginItem] = LoginItemService.state
            states[.systemProcesses] = settings.general.includeSystemProcesses ? .granted : .notRequested
            states[.privilegedHelper] = .unavailable
            if states != permissionStates { permissionStates = states }
        }
    }

    func request(_ kind: PermissionKind) async {
        switch kind {
        case .notifications:
            await confirmNotificationRequest()
        case .location:
            location.onAuthorizationChange = { [weak self] in
                self?.refreshPermissions()
                Task { await self?.applyWeatherLocations() }
                self?.refresh(.wifi)
            }
            location.requestAuthorization()
        case .calendars:
            _ = await calendar.requestAccess()
            refreshCalendar()
        case .bluetooth:
            bluetoothAuthorizer.onChange = { [weak self] in self?.refreshPermissions() }
            bluetoothAuthorizer.request()
        case .loginItem:
            if let error = LoginItemService.setEnabled(true) { lastError = error }
            update { $0.general.launchAtLogin = LoginItemService.state == .granted }
        case .systemProcesses:
            update { $0.general.includeSystemProcesses = true }
        case .privilegedHelper:
            break
        }
        refreshPermissions()
    }

    func openSettings(for kind: PermissionKind) {
        if let url = kind.settingsURL { NSWorkspace.shared.open(url) }
    }

    // MARK: Calendar

    func refreshCalendar() {
        guard settings.time.showUpcomingEvents, calendar.state == .granted else {
            calendarEvents = []
            calendarSources = calendar.state == .granted ? calendar.calendars() : []
            return
        }
        calendarSources = calendar.calendars()
        calendarEvents = calendar.upcomingEvents(hours: settings.time.eventsWindowHours, calendarIDs: settings.time.selectedCalendarIDs)
    }

    /// True when the user turned on calendar events and macOS granted access.
    var calendarEventsAvailable: Bool { settings.time.showUpcomingEvents && calendar.state == .granted }

    /// Events in any date range (the calendar grid asks for the month it shows).
    func calendarEvents(from start: Date, to end: Date) -> [CalendarEventItem] {
        guard calendarEventsAvailable else { return [] }
        return calendar.events(from: start, to: end, calendarIDs: settings.time.selectedCalendarIDs)
    }

    // MARK: Disks

    private func rememberVolumes() {
        guard let volumes = live.disks?.volumes else { return }
        var known = settings.disks.knownVolumes
        var changed = false
        for volume in volumes where volume.kind != .system && known[volume.id] != volume.name {
            known[volume.id] = volume.name
            changed = true
        }
        if changed, known.count <= 200 { update { $0.disks.knownVolumes = known } }
    }

    // MARK: Data management

    func clearHistory() async {
        do {
            try await history.clear()
        } catch {
            lastError = String(localized: "History couldn't be cleared: \(error.localizedDescription)")
        }
        historyStatistics = await history.statistics()
    }

    func refreshHistoryStatistics() async {
        historyStatistics = await history.statistics()
    }

    func resetAllData() async {
        do {
            try await history.clear()
            try await historyDatabase()?.clearRuleEvents()
        } catch {
            lastError = String(localized: "Some data couldn't be deleted: \(error.localizedDescription)")
        }
        await weatherService.clearCache()
        ruleHistory = []
        ruleEngine.resetAll()
        await settingsStore.delete()
        var fresh = DeckSettings.default
        fresh.onboardingCompleted = false
        settings = fresh
        live.resetSessionTotals()
        showOnboarding = true
    }

    func restoreDefaults(keepingRules: Bool) {
        var fresh = DeckSettings.preset(settings.startingLayout)
        fresh.onboardingCompleted = true
        if keepingRules { fresh.rules = settings.rules }
        fresh.weather.locations = settings.weather.locations
        settings = fresh
    }

    func exportSettings() throws -> Data {
        try SettingsCodec.export(settings, appVersion: version.marketing)
    }

    func applyImport(_ preview: SettingsImportPreview) {
        settings = preview.incoming
    }

    func completeOnboarding(with configured: DeckSettings) {
        var final = configured
        final.onboardingCompleted = true
        settings = final
        showOnboarding = false
    }

    // MARK: Diagnostics

    func sampleSelfUsage() async {
        selfUsage = await selfMonitor.sample()
    }

    var uptimeOfApp: TimeInterval { Date().timeIntervalSince(startedAt) }

    func diagnostics(redact: Bool) async -> String {
        let statistics = await history.statistics()
        var performance: [String] = []
        if let usage = selfUsage {
            performance.append("StatDeck CPU: \(DeckFormat.percent(usage.cpuFraction, decimals: 2)) of one core")
            performance.append("StatDeck memory footprint: \(DeckFormat.bytes(usage.footprintBytes))")
            performance.append("StatDeck wake-ups: \(usage.wakeupsPerSecond.formatted(.number.precision(.fractionLength(1))))/s")
        }
        performance.append("Running for: \(DeckFormat.duration(uptimeOfApp))")
        let inputs = DiagnosticsBuilder.Inputs(
            version: version, model: Sysctl.string("hw.model") ?? "unknown",
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString, topology: topology, settings: settings,
            sensors: live.sensors, network: live.network, wifi: live.wifi, processes: live.processes, disks: live.disks,
            history: statistics, permissions: permissionStates, performance: performance)
        return DiagnosticsBuilder.build(inputs, redact: redact).text
    }
}

enum ProcessStartTime {
    /// Seconds since this process started, from the kernel's process start time.
    static func secondsSinceLaunch() -> Double {
        var info = proc_bsdinfo()
        guard proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return 0 }
        let start = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
        return Date().timeIntervalSince1970 - start
    }
}

extension HistoryDatabase {
    private static let lock = OSAllocatedUnfairLock<[URL: HistoryDatabase]>(initialState: [:])

    /// A second handle on the same file for rule events (WAL allows concurrent readers and
    /// serialises writers), kept separate from the high-frequency history actor.
    static func shared(at url: URL) throws -> HistoryDatabase {
        if let existing = lock.withLock({ $0[url] }) { return existing }
        let database = try HistoryDatabase(url: url)
        lock.withLock { $0[url] = database }
        return database
    }
}

enum RuleDescriptions {
    static func describe(rule: Rule, value: RuleValue, formatter: UnitFormatter) -> String {
        let current: String
        switch value {
        case .number(let n):
            switch rule.metric {
            case .socTemperature, .diskTemperature, .weatherTemperature: current = formatter.temperature(n)
            case .sensor: current = n.formatted(.number.precision(.fractionLength(1)))
            case .memoryFree, .swapUsed, .diskFreeBytes: current = formatter.bytes(n * 1_000_000_000)
            case .latency: current = DeckFormat.milliseconds(n)
            case .fanSpeed: current = DeckFormat.rpm(n)
            case .systemPower: current = DeckFormat.watts(n)
            case .batteryTimeRemaining: current = DeckFormat.duration(n * 60)
            case .daylightSavingChange: current = String(localized: "\(Int(n.rounded(.up))) days away")
            case .loadAverage: current = n.formatted(.number.precision(.fractionLength(2)))
            default: current = DeckFormat.percent(n / 100)
            }
        case .text(let text): current = RuleStateText.display(text)
        case .unavailable: current = String(localized: "unavailable")
        }
        return String(localized: "\(rule.metric.displayName) is \(current)")
    }
}
