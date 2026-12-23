import Foundation

/// The on-disk and export envelope. Exports carry the app version for diagnostics and a
/// format identifier so unrelated JSON files are rejected.
public struct SettingsEnvelope: Codable, Sendable {
    public static let formatIdentifier = "app.statdeck.settings"
    public var format: String
    public var version: Int
    public var exportedAt: Date
    public var appVersion: String
    public var settings: DeckSettings
}

public enum SettingsImportError: Error, Equatable, Sendable {
    case notStatDeckSettings
    case newerVersion(Int)
    case malformed(String)
    case tooLarge

    public var message: String {
        switch self {
        case .notStatDeckSettings: String(localized: "This file is not a StatDeck settings export.")
        case .newerVersion(let v): String(localized: "This file was made by a newer StatDeck (settings format \(v)). Update StatDeck to import it.")
        case .malformed(let reason): String(localized: "The file could not be read: \(reason)")
        case .tooLarge: String(localized: "The file is larger than any StatDeck settings export.")
        }
    }
}

/// A human-readable summary of what an import would change, shown before applying.
public struct SettingsImportPreview: Sendable {
    public var incoming: DeckSettings
    public var changes: [String]
    public var repairs: [String]
    public var appVersion: String
}

public enum SettingsCodec {
    public static let maximumImportBytes = 2_000_000

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle()) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date \(text)")
        }
        return decoder
    }

    public static func export(_ settings: DeckSettings, appVersion: String, now: Date = Date()) throws -> Data {
        let envelope = SettingsEnvelope(format: SettingsEnvelope.formatIdentifier, version: DeckSettings.currentVersion,
                                        exportedAt: now, appVersion: appVersion, settings: settings)
        return try encoder().encode(envelope)
    }

    /// Validates and decodes an export without applying it.
    public static func preview(_ data: Data, comparedTo current: DeckSettings) throws(SettingsImportError) -> SettingsImportPreview {
        guard data.count <= maximumImportBytes else { throw .tooLarge }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw .malformed(String(localized: "not valid JSON"))
        }
        guard object["format"] as? String == SettingsEnvelope.formatIdentifier else { throw .notStatDeckSettings }
        let version = object["version"] as? Int ?? 0
        guard version <= DeckSettings.currentVersion else { throw .newerVersion(version) }
        let migrated: Data
        do {
            migrated = try SettingsMigration.migrate(object, from: version)
        } catch {
            throw .malformed(String(describing: error))
        }
        let envelope: SettingsEnvelope
        do {
            envelope = try decoder().decode(SettingsEnvelope.self, from: migrated)
        } catch let DecodingError.keyNotFound(key, _) {
            throw .malformed(String(localized: "missing “\(key.stringValue)”"))
        } catch let DecodingError.typeMismatch(_, context) {
            throw .malformed(String(localized: "unexpected value at \(context.codingPath.map(\.stringValue).joined(separator: "."))"))
        } catch let DecodingError.dataCorrupted(context) {
            throw .malformed(context.debugDescription)
        } catch {
            throw .malformed(String(describing: error))
        }
        var incoming = envelope.settings
        let repairs = incoming.sanitize()
        incoming.onboardingCompleted = true
        return SettingsImportPreview(incoming: incoming, changes: SettingsDiff.describe(from: current, to: incoming),
                                     repairs: repairs, appVersion: envelope.appVersion)
    }
}

/// Upgrades older settings JSON to the current structure before decoding.
public enum SettingsMigration {
    public static func migrate(_ object: [String: Any], from version: Int) throws -> Data {
        var envelope = object
        // Version 0 files predate the envelope's "version" field; they are otherwise identical.
        envelope["version"] = DeckSettings.currentVersion
        if var settings = envelope["settings"] as? [String: Any] {
            if version < 2 { migrateToVersion2(&settings) }
            settings["version"] = DeckSettings.currentVersion
            envelope["settings"] = settings
        }
        return try JSONSerialization.data(withJSONObject: envelope)
    }

    /// Version 2: system processes are opt-in; calendar events appear once access is granted;
    /// the Time & Calendar menu no longer shows Sun and Moon until they are turned on.
    static func migrateToVersion2(_ settings: inout [String: Any]) {
        if var general = settings["general"] as? [String: Any] {
            if general["includeSystemProcesses"] == nil { general["includeSystemProcesses"] = false }
            settings["general"] = general
        }
        if var time = settings["time"] as? [String: Any] {
            time["showUpcomingEvents"] = true
            settings["time"] = time
        }
        if var instruments = settings["instruments"] as? [[String: Any]] {
            for index in instruments.indices where instruments[index]["kind"] as? String == "time" {
                guard var sections = instruments[index]["sections"] as? [[String: Any]] else { continue }
                for s in sections.indices where ["sun", "moon"].contains(sections[s]["id"] as? String ?? "") {
                    sections[s]["isVisible"] = false
                }
                instruments[index]["sections"] = sections
            }
            settings["instruments"] = instruments
        }
    }
}

public enum SettingsDiff {
    public static func describe(from a: DeckSettings, to b: DeckSettings) -> [String] {
        var changes: [String] = []
        let enabledA = Set(a.instruments.filter(\.isEnabled).map(\.kind)), enabledB = Set(b.instruments.filter(\.isEnabled).map(\.kind))
        for kind in enabledB.subtracting(enabledA) { changes.append(String(localized: "Show the \(kind.displayName) instrument")) }
        for kind in enabledA.subtracting(enabledB) { changes.append(String(localized: "Hide the \(kind.displayName) instrument")) }
        if a.instruments.map(\.kind) != b.instruments.map(\.kind) { changes.append(String(localized: "Reorder menu-bar instruments")) }
        if a.general.appearance != b.general.appearance {
            changes.append(String(localized: "Appearance: \(b.general.appearance.displayName)"))
        }
        if a.units != b.units { changes.append(String(localized: "Units and precision")) }
        if a.rules.count != b.rules.count || a.rules != b.rules {
            changes.append(String(localized: "Rules: \(b.rules.count) (currently \(a.rules.count))"))
        }
        if a.weather.locations != b.weather.locations {
            changes.append(String(localized: "Weather locations: \(b.weather.locations.count)"))
        }
        if a.time.worldClocks != b.time.worldClocks {
            changes.append(String(localized: "World clocks: \(b.time.worldClocks.count)"))
        }
        if a.network != b.network { changes.append(String(localized: "Network preferences")) }
        if a.sensors != b.sensors { changes.append(String(localized: "Sensor preferences")) }
        if a.disks != b.disks { changes.append(String(localized: "Disk preferences")) }
        if a.modules != b.modules { changes.append(String(localized: "Sampling intervals")) }
        if a.general != b.general && a.general.appearance == b.general.appearance {
            changes.append(String(localized: "General preferences"))
        }
        if changes.isEmpty { changes.append(String(localized: "No differences from your current settings")) }
        return changes
    }
}

/// Persists settings as JSON in Application Support with atomic writes and a backup copy
/// of the last good file. A corrupt file falls back to the backup, then to defaults.
public actor SettingsStore {
    private let url: URL
    private var pendingSave: Task<Void, Never>?

    public init(directory: URL) {
        self.url = directory.appendingPathComponent("Settings.json")
    }

    public nonisolated var fileURL: URL { url }

    /// The settings last read from or written to disk, encoded; saves of identical settings
    /// are skipped, so launching and quitting don't rewrite the file.
    private var savedBody: Data?
    /// An existing file is never overwritten before it has been loaded: quitting during
    /// launch must not replace the user's file with defaults.
    private var hasLoaded = false

    public func load() -> (settings: DeckSettings, recovered: Bool) {
        hasLoaded = true
        for candidate in [url, url.appendingPathExtension("backup")] {
            guard let data = try? Data(contentsOf: candidate) else { continue }
            if let preview = try? SettingsCodec.preview(data, comparedTo: .default) {
                var settings = preview.incoming
                settings.onboardingCompleted = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                    .flatMap { ($0["settings"] as? [String: Any])?["onboardingCompleted"] as? Bool } ?? true
                // Only an intact main file counts as saved; a recovered backup is written back.
                if candidate == url { savedBody = try? SettingsCodec.encoder().encode(settings) }
                return (settings, candidate != url)
            }
            DeckLog.settings.error("Settings file unreadable; trying fallback")
        }
        return (DeckSettings.default, FileManager.default.fileExists(atPath: url.path))
    }

    /// Debounced save: rapid edits (sliders) coalesce into one write.
    public func scheduleSave(_ settings: DeckSettings, appVersion: String) {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.saveNow(settings, appVersion: appVersion)
        }
    }

    public func saveNow(_ settings: DeckSettings, appVersion: String) {
        // Never overwrite an existing file this store hasn't read or written yet.
        guard hasLoaded || savedBody != nil || !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let body = try SettingsCodec.encoder().encode(settings)
            guard body != savedBody else { return }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try SettingsCodec.export(settings, appVersion: appVersion)
            // Keep the last good file as the backup; a damaged file never replaces it.
            if let current = try? Data(contentsOf: url), (try? SettingsCodec.preview(current, comparedTo: settings)) != nil {
                let backup = url.appendingPathExtension("backup")
                try? FileManager.default.removeItem(at: backup)
                try? FileManager.default.copyItem(at: url, to: backup)
            }
            try data.write(to: url, options: .atomic)
            savedBody = body
        } catch {
            DeckLog.settings.error("Saving settings failed: \(String(describing: error), privacy: .public)")
        }
    }

    public func delete() {
        pendingSave?.cancel()
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.appendingPathExtension("backup"))
    }
}
