import Foundation

/// On-disk cache of the last good report per location, so the UI has something to show at launch
/// and while offline. Stored as a single JSON file; excluded from backups (it is regenerable).
public actor WeatherCache {
    private struct Envelope: Codable {
        var version: Int
        var reports: [WeatherReport]
    }

    private static let formatVersion = 1

    public nonisolated let directory: URL
    public nonisolated let fileURL: URL
    private var entries: [UUID: WeatherReport]?

    public init(directory: URL, fileName: String = "weather-cache.json") {
        self.directory = directory
        self.fileURL = directory.appending(path: fileName, directoryHint: .notDirectory)
    }

    /// Returns the cached reports. A missing file is empty; an unreadable/corrupt file is deleted and treated as empty.
    public func load() -> [UUID: WeatherReport] {
        if let entries { return entries }
        let loaded = readFromDisk()
        entries = loaded
        return loaded
    }

    public func store(_ report: WeatherReport) {
        var current = load()
        current[report.locationID] = report
        entries = current
        persist()
    }

    public func remove(locationID: UUID) {
        var current = load()
        guard current.removeValue(forKey: locationID) != nil else { return }
        entries = current
        persist()
    }

    public func clear() {
        entries = [:]
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - Disk

    private func readFromDisk() -> [UUID: WeatherReport] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.version == Self.formatVersion else {
            try? FileManager.default.removeItem(at: fileURL)
            return [:]
        }
        var result: [UUID: WeatherReport] = [:]
        for report in envelope.reports { result[report.locationID] = report }
        return result
    }

    /// Best effort: a failed write only costs a cold start next launch.
    private func persist() {
        let reports = (entries ?? [:]).values.sorted { $0.locationID.uuidString < $1.locationID.uuidString }
        do {
            try prepareDirectory()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(Envelope(version: Self.formatVersion, reports: reports))
            try data.write(to: fileURL, options: [.atomic])
            var fileURL = self.fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? fileURL.setResourceValues(values)
        } catch {
            // Intentionally ignored; see doc comment.
        }
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var directory = self.directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
    }
}
