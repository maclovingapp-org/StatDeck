import Foundation
import Testing
@testable import StatDeckCore

private let exportDate = Date(timeIntervalSince1970: 1_790_000_000)

/// Settings with user content. Dates use whole seconds because the file format stores
/// ISO 8601 timestamps without fractional seconds.
private func customisedSettings() -> DeckSettings {
    var settings = DeckSettings.preset(.detailed)
    settings.onboardingCompleted = true
    settings.general.appearance = .dark
    settings.units.rateDecimals = 2
    settings.rules = [Rule(name: "CPU hot", metric: .cpuUsage, comparison: .above, threshold: 90, duration: 30,
                           hysteresis: 5, cooldown: 600, createdAt: exportDate)]
    settings.weather.locations = [SavedLocation(name: "Berlin", region: "Berlin", countryCode: "DE", latitude: 52.52,
                                                longitude: 13.405, timeZoneIdentifier: "Europe/Berlin")]
    settings.time.worldClocks = [WorldClock(label: "Tokyo", timeZoneIdentifier: "Asia/Tokyo")]
    settings.network.latencyTargets = ["router", "1.1.1.1", "example.com"]
    return settings
}

private func jsonObject(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func previewError(_ data: Data) -> SettingsImportError? {
    do {
        _ = try SettingsCodec.preview(data, comparedTo: .default)
        return nil
    } catch {
        return error
    }
}

@Suite("Settings import and export")
struct SettingsCodecTests {
    @Test func exportThenPreviewRoundTrips() throws {
        let settings = customisedSettings()
        let data = try SettingsCodec.export(settings, appVersion: "1.2.3", now: exportDate)
        let preview = try SettingsCodec.preview(data, comparedTo: settings)
        #expect(preview.incoming == settings)
        #expect(preview.repairs.isEmpty)
        #expect(preview.appVersion == "1.2.3")
        #expect(preview.changes == ["No differences from your current settings"])

        let envelope = try jsonObject(data)
        #expect(envelope["format"] as? String == SettingsEnvelope.formatIdentifier)
        #expect(envelope["version"] as? Int == DeckSettings.currentVersion)
    }

    @Test func previewListsChangesAgainstCurrentSettings() throws {
        let data = try SettingsCodec.export(customisedSettings(), appVersion: "1.0.0", now: exportDate)
        let preview = try SettingsCodec.preview(data, comparedTo: .default)
        #expect(preview.changes.contains("Appearance: Dark"))
        #expect(preview.changes.contains("Rules: 1 (currently 0)"))
        #expect(preview.changes.contains("Units and precision"))
        #expect(preview.incoming.onboardingCompleted)
    }

    @Test func rejectsJSONFromOtherApps() throws {
        let other = try JSONSerialization.data(withJSONObject: ["format": "com.example.other", "version": 1, "settings": [:]])
        #expect(previewError(other) == .notStatDeckSettings)
        let noFormat = try JSONSerialization.data(withJSONObject: ["name": "hello"])
        #expect(previewError(noFormat) == .notStatDeckSettings)
    }

    @Test(arguments: [Data("not json at all".utf8), Data([0xFF, 0xD8, 0xFF, 0xE0]), Data("[1, 2, 3]".utf8), Data()])
    func rejectsGarbage(data: Data) {
        guard case .malformed = previewError(data) else {
            Issue.record("expected a malformed-file error")
            return
        }
    }

    @Test func rejectsOversizedFilesBeforeParsing() {
        let data = Data(repeating: 0x20, count: SettingsCodec.maximumImportBytes + 1)
        #expect(previewError(data) == .tooLarge)
    }

    @Test func rejectsNewerFormatVersions() throws {
        var object = try jsonObject(SettingsCodec.export(.default, appVersion: "9.0.0", now: exportDate))
        object["version"] = DeckSettings.currentVersion + 1
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(previewError(data) == .newerVersion(DeckSettings.currentVersion + 1))
    }

    @Test func rejectsStructurallyBrokenSettings() throws {
        let missing = try JSONSerialization.data(withJSONObject: ["format": SettingsEnvelope.formatIdentifier, "version": 1])
        guard case .malformed = previewError(missing) else { Issue.record("missing settings accepted"); return }

        var object = try jsonObject(SettingsCodec.export(.default, appVersion: "1.0.0", now: exportDate))
        var settings = try #require(object["settings"] as? [String: Any])
        settings["rules"] = "not a list"
        object["settings"] = settings
        let mismatched = try JSONSerialization.data(withJSONObject: object)
        guard case .malformed(let reason) = previewError(mismatched) else { Issue.record("type mismatch accepted"); return }
        #expect(reason.contains("rules"))
    }

    @Test func versionZeroEnvelopeIsMigrated() throws {
        let original = customisedSettings()
        var object = try jsonObject(SettingsCodec.export(original, appVersion: "0.9.0", now: exportDate))
        object.removeValue(forKey: "version")
        var settings = try #require(object["settings"] as? [String: Any])
        settings.removeValue(forKey: "version")
        object["settings"] = settings
        let data = try JSONSerialization.data(withJSONObject: object)

        let preview = try SettingsCodec.preview(data, comparedTo: original)
        #expect(preview.incoming.version == DeckSettings.currentVersion)
        #expect(preview.incoming == original)

        let migrated = try jsonObject(SettingsMigration.migrate(object, from: 0))
        #expect(migrated["version"] as? Int == DeckSettings.currentVersion)
        #expect((migrated["settings"] as? [String: Any])?["version"] as? Int == DeckSettings.currentVersion)
    }

    @Test func importRepairsAndReportsBadValues() throws {
        var settings = customisedSettings()
        settings.modules[.cpu]?.interval = 0.01
        settings.rules.append(Rule(name: "", metric: .cpuUsage, comparison: .above, createdAt: exportDate))
        let data = try SettingsCodec.export(settings, appVersion: "1.0.0", now: exportDate)
        let preview = try SettingsCodec.preview(data, comparedTo: .default)
        #expect(preview.repairs.contains("Interval for cpu adjusted"))
        #expect(preview.repairs.contains("Disabled 1 invalid rule(s)"))
        #expect(preview.incoming.modules[.cpu]?.interval == MetricDomain.cpu.minimumInterval)
        #expect(preview.incoming.rules.last?.isEnabled == false)
    }
}

@Suite("Settings sanitising")
struct SettingsSanitizeTests {
    @Test(arguments: StartingLayout.allCases)
    func presetsAreAlreadyClean(layout: StartingLayout) {
        var settings = DeckSettings.preset(layout)
        let original = settings
        #expect(settings.sanitize().isEmpty)
        #expect(settings == original)
    }

    @Test func outOfRangeIntervalsAreRepaired() {
        var settings = DeckSettings.default
        settings.modules[.cpu]?.interval = 0.1
        settings.modules[.weather]?.interval = 1e9
        settings.modules[.memory]?.interval = .nan
        settings.modules[.latency] = nil
        let notes = settings.sanitize()
        #expect(settings.modules[.cpu]?.interval == 1)
        #expect(settings.modules[.weather]?.interval == 21_600.0)
        #expect(settings.modules[.memory]?.interval == MetricDomain.memory.defaultInterval)
        #expect(settings.modules[.latency] == ModuleSettings(enabled: true, interval: MetricDomain.latency.defaultInterval))
        #expect(notes.contains("Interval for cpu adjusted"))
        #expect(notes.contains("Interval for weather adjusted"))
        #expect(notes.contains("Interval for memory adjusted"))
    }

    @Test func numericPreferencesAreClamped() {
        var settings = DeckSettings.default
        settings.general.processListLength = 0
        settings.units.rateDecimals = 7
        settings.units.percentDecimals = -3
        settings.sensors.temperatureDecimals = 9
        settings.weather.refreshMinutes = 1
        settings.time.eventsWindowHours = 10_000
        settings.time.firstWeekday = 9
        settings.sanitize()
        #expect(settings.general.processListLength == 1)
        #expect(settings.units.rateDecimals == 2 && settings.units.percentDecimals == 0)
        #expect(settings.sensors.temperatureDecimals == 2)
        #expect(settings.weather.refreshMinutes == 10)
        #expect(settings.time.eventsWindowHours == 24 * 14)
        #expect(settings.time.firstWeekday == nil)

        settings.general.processListLength = 500
        settings.sanitize()
        #expect(settings.general.processListLength == 20)
    }

    @Test func invalidTimeZonesAndLocationsAreRemoved() {
        var settings = DeckSettings.default
        settings.time.worldClocks = [WorldClock(label: "OK", timeZoneIdentifier: "Europe/Paris"),
                                     WorldClock(label: "Bad", timeZoneIdentifier: "Nowhere/Invalid")]
        settings.time.clocks = [ClockConfig(name: "Bad", timeZoneIdentifier: "Not/AZone")]
        settings.time.dstWarningZones = ["America/New_York", "Atlantis/Capital"]
        settings.weather.locations = [
            SavedLocation(name: "OK", region: nil, countryCode: nil, latitude: 10, longitude: 20, timeZoneIdentifier: "UTC"),
            SavedLocation(name: "Bad lat", region: nil, countryCode: nil, latitude: 95, longitude: 0, timeZoneIdentifier: "UTC"),
            SavedLocation(name: "Bad lon", region: nil, countryCode: nil, latitude: 0, longitude: -181, timeZoneIdentifier: "UTC"),
        ]
        settings.sanitize()
        #expect(settings.time.worldClocks.map(\.label) == ["OK"])
        #expect(settings.time.clocks.count == 1)
        #expect(settings.time.clocks[0].timeZoneIdentifier == nil)   // replaced by a system-zone clock
        #expect(settings.time.dstWarningZones == ["America/New_York"])
        #expect(settings.weather.locations.map(\.name) == ["OK"])
    }

    @Test func invalidLatencyTargetsAreDroppedAndCapped() {
        var settings = DeckSettings.default
        settings.network.latencyTargets = ["router", "http://x", "8.8.8.8", "a b", "; rm -rf /", "", "::1", "example.com"]
        settings.sanitize()
        #expect(settings.network.latencyTargets == ["router", "8.8.8.8", "::1", "example.com"])

        settings.network.latencyTargets = (1...12).map { "host\($0).example.com" }
        settings.sanitize()
        #expect(settings.network.latencyTargets.count == 8)
        #expect(settings.network.latencyTargets.first == "host1.example.com")
    }

    @Test func duplicateInstrumentsAreRemovedExceptClocks() {
        var settings = DeckSettings.default
        let extraCPU = InstrumentConfig(kind: .cpu, isEnabled: true, display: StatusDisplay(mode: .percentage))
        let extraClock = InstrumentConfig(kind: .time, isEnabled: true, display: StatusDisplay(mode: .text))
        let firstCPU = settings.instruments.first { $0.kind == .cpu }!.id
        settings.instruments += [extraCPU, extraClock]
        settings.sanitize()
        #expect(settings.instruments.filter { $0.kind == .cpu }.map(\.id) == [firstCPU])
        #expect(settings.instruments.filter { $0.kind == .time }.count == 2)
    }

    @Test func missingInstrumentsAreRestored() {
        var settings = DeckSettings.default
        settings.instruments.removeAll { $0.kind == .gpu || $0.kind == .weather }
        let notes = settings.sanitize()
        #expect(Set(settings.instruments.map(\.kind)) == Set(InstrumentKind.allCases))
        #expect(notes.contains("Restored missing gpu instrument"))
        #expect(notes.contains("Restored missing weather instrument"))
        #expect(settings.instruments.first { $0.kind == .gpu }?.isEnabled == false)
    }

    @Test func instrumentDetailsAreRepaired() throws {
        var settings = DeckSettings.default
        let index = try #require(settings.instruments.firstIndex { $0.kind == .network })
        settings.instruments[index].display.mode = .analogue               // not a network mode
        settings.instruments[index].sections = [MenuSection(id: "bogus"), MenuSection(id: "latency", isVisible: false)]
        settings.instruments[index].updateInterval = 0.2
        let combined = try #require(settings.instruments.firstIndex { $0.kind == .combined })
        settings.instruments[combined].elements = (0..<20).map { _ in
            CombinedElement(metric: .cpuTotal, display: StatusDisplay(mode: .percentage))
        }
        settings.sanitize()
        let network = settings.instruments[index]
        #expect(network.display.mode == InstrumentKind.network.supportedModes.first)
        let latencyVisible = network.sections.first { $0.id == "latency" }?.isVisible
        #expect(latencyVisible == false)                                      // user choice kept
        // Missing sections return in catalog order around the ones the user kept.
        #expect(network.sections.map(\.id) == MenuSectionCatalog.sectionIDs(for: .network))
        #expect(Set(network.sections.map(\.id)) == Set(MenuSectionCatalog.sectionIDs(for: .network)))
        #expect(network.updateInterval == nil)
        #expect(settings.instruments[combined].elements.count == 12)
    }

    @Test func invalidRulesAreDisabledNotDeleted() {
        var settings = DeckSettings.default
        settings.rules = [Rule(name: "Good", metric: .cpuUsage, comparison: .above, threshold: 80),
                          Rule(name: "No target", metric: .reachability, comparison: .changesTo),
                          Rule(name: "Bad number", metric: .cpuUsage, comparison: .above, threshold: .nan)]
        let notes = settings.sanitize()
        #expect(settings.rules.map(\.isEnabled) == [true, false, false])
        #expect(notes.contains("Disabled 2 invalid rule(s)"))

        settings.rules = (0..<150).map { Rule(name: "R\($0)", metric: .cpuUsage, comparison: .above, threshold: 50) }
        settings.sanitize()
        #expect(settings.rules.count == 100)
    }
}

@Suite("Latency target validation")
struct NetworkTargetValidatorTests {
    @Test(arguments: ["router", "192.168.1.1", "8.8.8.8", "::1", "2001:db8::1", "fe80::1", "example.com", "one.one.one.one",
                      "localhost", "my-nas.local", "xn--bcher-kva.example", "example.com."])
    func acceptsAddressesAndHostNames(target: String) {
        #expect(NetworkTargetValidator.isValid(target))
    }

    @Test(arguments: ["http://x", "a b", "; rm -rf", "", " ", "example.com/path", "host;id", "$(reboot)", "`id`", "-bad.com",
                      "bad-.com", "user@host", "host:80", "a\u{0}b", "münchen.de", ".", "..", "a..b", ".example.com", "exa mple"])
    func rejectsSchemesShellCharactersAndMalformedNames(target: String) {
        #expect(!NetworkTargetValidator.isValid(target))
    }

    @Test func enforcesDNSLengthLimits() {
        let label63 = String(repeating: "a", count: 63)
        #expect(NetworkTargetValidator.isValid(label63 + ".com"))
        #expect(!NetworkTargetValidator.isValid(String(repeating: "a", count: 64) + ".com"))
        let name253 = [label63, label63, label63, String(repeating: "b", count: 61)].joined(separator: ".")
        #expect(name253.count == 253)
        #expect(NetworkTargetValidator.isValid(name253))
        #expect(!NetworkTargetValidator.isValid(name253 + "b"))
    }
}

@Suite("Settings diff")
struct SettingsDiffTests {
    @Test func identicalSettingsHaveNoDifferences() {
        #expect(SettingsDiff.describe(from: .default, to: .default) == ["No differences from your current settings"])
    }

    @Test func describesEachKindOfChange() throws {
        let a = DeckSettings.default
        var b = a
        b.general.appearance = .light
        b.units.percentDecimals = 1
        b.modules[.cpu]?.interval = 5
        b.network.publicIPEnabled = true
        b.sensors.detailLevel = .detailed
        b.disks.showSystemVolumes = true
        b.time.worldClocks = [WorldClock(label: "LA", timeZoneIdentifier: "America/Los_Angeles")]
        b.weather.locations = [SavedLocation(name: "Oslo", region: nil, countryCode: "NO", latitude: 59.9, longitude: 10.7,
                                             timeZoneIdentifier: "Europe/Oslo")]
        b.rules = [Rule(name: "x", metric: .cpuUsage, comparison: .above, threshold: 1)]
        let cpu = try #require(b.instruments.firstIndex { $0.kind == .cpu })
        let gpu = try #require(b.instruments.firstIndex { $0.kind == .gpu })
        b.instruments[cpu].isEnabled = false
        b.instruments[gpu].isEnabled = true
        let changes = SettingsDiff.describe(from: a, to: b)
        for expected in ["Appearance: Light", "Units and precision", "Sampling intervals", "Network preferences",
                         "Sensor preferences", "Disk preferences", "World clocks: 1", "Weather locations: 1",
                         "Rules: 1 (currently 0)", "Hide the CPU instrument", "Show the GPU instrument"] {
            #expect(changes.contains(expected), "missing “\(expected)” in \(changes)")
        }
        #expect(!changes.contains("Reorder menu-bar instruments"))
        #expect(!changes.contains("General preferences"))   // appearance already described
    }

    @Test func reorderAndGeneralChanges() {
        let a = DeckSettings.default
        var b = a
        b.instruments.swapAt(0, 1)
        b.general.showInDock = false
        let changes = SettingsDiff.describe(from: a, to: b)
        #expect(changes.contains("Reorder menu-bar instruments"))
        #expect(changes.contains("General preferences"))
    }
}

@Suite("Settings presets and schedules")
struct SettingsPresetTests {
    private func enabledKinds(_ settings: DeckSettings) -> Set<InstrumentKind> {
        Set(settings.instruments.filter(\.isEnabled).map(\.kind))
    }

    @Test func essentialEnablesOnlyTheCombinedInstrument() {
        let settings = DeckSettings.preset(.essential)
        #expect(enabledKinds(settings) == [.combined])
        #expect(settings.general.processListLength == 3)
        #expect(settings.modules[.cpu]?.interval == 5)          // 1.5 × default (3 s), rounded
        let combined = settings.instruments.first { $0.kind == .combined }
        #expect(combined?.elements.map(\.metric) == [.cpuTotal, .memoryPressure, .networkBoth])
    }

    @Test func balancedAndDetailedPresets() {
        let balanced = DeckSettings.preset(.balanced)
        #expect(enabledKinds(balanced) == [.cpu, .memory, .network, .power])
        #expect(balanced.sensors.detailLevel == .simple)

        let detailed = DeckSettings.preset(.detailed)
        #expect(detailed.sensors.detailLevel == .detailed)
        #expect(enabledKinds(detailed) == [.cpu, .gpu, .memory, .disks, .network, .sensors, .power])
        #expect(detailed.modules[.cpu]?.interval == 2)
        #expect(detailed.modules[.weather]?.interval == 900)
        #expect(DeckSettings.preset(.custom).instruments.map(\.kind) == balanced.instruments.map(\.kind))
    }

    @Test(arguments: StartingLayout.allCases)
    func everyPresetHasEachInstrumentOnceAndOptInDomainsOff(layout: StartingLayout) {
        let settings = DeckSettings.preset(layout)
        #expect(settings.instruments.map(\.kind).sorted { $0.rawValue < $1.rawValue } ==
                InstrumentKind.allCases.sorted { $0.rawValue < $1.rawValue })
        for domain in MetricDomain.allCases {
            let module = settings.modules[domain]
            #expect(module?.enabled == !domain.isOptIn)
            #expect((module?.interval ?? 0) >= domain.minimumInterval)
        }
    }

    @Test func optInDomainsAreOffByDefault() {
        let schedules = DeckSettings.default.schedules
        #expect(schedules[.publicIP]?.enabled == false)
        #expect(schedules[.weather]?.enabled == false)
        #expect(schedules[.accessories]?.enabled == false)
        #expect(schedules[.cpu] == DomainSchedule(enabled: true, backgroundInterval: 3, visibleInterval: 1))
        #expect(schedules[.latency]?.enabled == true)   // the local router probe
        #expect(schedules.count == MetricDomain.allCases.count)
    }

    @Test func optInDomainsNeedTheirFeatureSwitch() {
        var settings = DeckSettings.default
        for domain in [MetricDomain.publicIP, .weather, .accessories] { settings.modules[domain]?.enabled = true }
        #expect(settings.schedules[.publicIP]?.enabled == false)
        #expect(settings.schedules[.weather]?.enabled == false)
        #expect(settings.schedules[.accessories]?.enabled == false)

        settings.network.publicIPEnabled = true
        settings.weather.enabled = true
        settings.accessoryMonitoring = true
        #expect(settings.schedules[.publicIP]?.enabled == true)
        #expect(settings.schedules[.weather]?.enabled == false)            // no location yet
        #expect(settings.schedules[.accessories]?.enabled == true)
        settings.weather.locations = [SavedLocation(name: "Rome", region: nil, countryCode: "IT", latitude: 41.9, longitude: 12.5,
                                                    timeZoneIdentifier: "Europe/Rome")]
        #expect(settings.schedules[.weather]?.enabled == true)

        // Feature switch alone is not enough when the module is off.
        settings.modules[.publicIP]?.enabled = false
        #expect(settings.schedules[.publicIP]?.enabled == false)

        settings.network.latencyTargets = []
        #expect(settings.schedules[.latency]?.enabled == false)
    }

    @Test func instrumentIntervalOverridesOnlyApplyWhenEnabled() throws {
        var settings = DeckSettings.default
        let cpu = try #require(settings.instruments.firstIndex { $0.kind == .cpu })
        settings.instruments[cpu].updateInterval = 0.5
        let gpu = try #require(settings.instruments.firstIndex { $0.kind == .gpu })
        settings.instruments[gpu].updateInterval = 1
        #expect(settings.schedules[.cpu]?.backgroundInterval == MetricDomain.cpu.minimumInterval)
        #expect(settings.schedules[.gpu]?.backgroundInterval == 3)   // GPU instrument is off in Balanced
    }

    @Test func powerInstrumentSwitchesDisplayByChargeState() throws {
        let power = try #require(DeckSettings.default.instruments.first { $0.kind == .power })
        #expect(power.display(for: .discharging).mode == .percentage)
        #expect(power.display(for: .charging).mode == .icon)
        #expect(power.display(for: .charged).mode == .icon)
        #expect(power.display(for: .notCharging).mode == .icon)
        #expect(power.display(for: .noBattery).mode == .percentage)
    }
}

@Suite("Settings store")
struct SettingsStoreTests {
    @Test func saveAndLoadRoundTrip() async throws {
        let directory = CoreFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        let settings = customisedSettings()
        await store.saveNow(settings, appVersion: "1.0.0")
        let loaded = await store.load()
        #expect(loaded.settings == settings)
        #expect(!loaded.recovered)
    }

    @Test func onboardingFlagIsReadFromTheFile() async throws {
        let directory = CoreFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        var settings = customisedSettings()
        settings.onboardingCompleted = false
        await store.saveNow(settings, appVersion: "1.0.0")
        #expect(await store.load().settings.onboardingCompleted == false)
    }

    @Test func missingFileGivesDefaultsWithoutRecovery() async {
        let directory = CoreFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let loaded = await SettingsStore(directory: directory).load()
        #expect(loaded.settings == DeckSettings.default)
        #expect(!loaded.recovered)
    }

    @Test func corruptFileFallsBackToBackupThenDefaults() async throws {
        let directory = CoreFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        let first = customisedSettings()
        var second = first
        second.general.appearance = .light
        await store.saveNow(first, appVersion: "1.0.0")
        await store.saveNow(second, appVersion: "1.0.0")    // the first version becomes the backup
        let backupURL = store.fileURL.appendingPathExtension("backup")
        #expect(FileManager.default.fileExists(atPath: backupURL.path))

        try Data("{ this is not json".utf8).write(to: store.fileURL)
        let recovered = await store.load()
        #expect(recovered.recovered)
        #expect(recovered.settings == first)

        try Data([0x00, 0x01]).write(to: backupURL)
        let defaults = await store.load()
        #expect(defaults.recovered)
        #expect(defaults.settings == DeckSettings.default)
    }

    @Test func deleteRemovesFileAndBackup() async {
        let directory = CoreFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        await store.saveNow(.default, appVersion: "1.0.0")
        await store.saveNow(.default, appVersion: "1.0.0")
        await store.delete()
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.appendingPathExtension("backup").path))
    }

    @Test func unchangedSettingsAreNotRewritten() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        await store.saveNow(.default, appVersion: "1.0.0")
        let written = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.modificationDate] as? Date
        try await Task.sleep(for: .milliseconds(1100))
        let reopened = SettingsStore(directory: directory)
        _ = await reopened.load()
        await reopened.saveNow(.default, appVersion: "1.0.0")
        let after = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.modificationDate] as? Date
        #expect(written == after, "loading and saving identical settings leaves the file alone")
    }

    @Test func existingFileIsNotOverwrittenBeforeLoading() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var custom = DeckSettings.default
        custom.units.rateDecimals = 2
        await SettingsStore(directory: directory).saveNow(custom, appVersion: "1.0.0")
        // A new store (a new launch) that quits before loading must not write defaults over it.
        await SettingsStore(directory: directory).saveNow(.default, appVersion: "1.0.0")
        #expect(await SettingsStore(directory: directory).load().settings.units.rateDecimals == 2)
    }

    @Test func scheduledSavesCoalesce() async throws {
        let directory = CoreFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(directory: directory)
        var latest = DeckSettings.default
        for decimals in 0...2 {
            latest.units.rateDecimals = decimals
            await store.scheduleSave(latest, appVersion: "1.0.0")
        }
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))   // debounced
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: store.fileURL.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(await store.load().settings.units.rateDecimals == 2)
        // Only one write happened, so there is no backup of an intermediate state.
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.appendingPathExtension("backup").path))
    }
}
