import Foundation
import SQLite3

/// Versioned schema migrations. Each runs in its own transaction and bumps
/// `PRAGMA user_version`; a failure rolls back and leaves the previous version intact.
public struct Migration: Sendable {
    public var version: Int
    public var statements: [String]
}

public enum HistorySchema {
    public static let migrations: [Migration] = [
        Migration(version: 1, statements: [
            "CREATE TABLE series (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE)",
            """
            CREATE TABLE samples (
                tier INTEGER NOT NULL, series INTEGER NOT NULL, ts INTEGER NOT NULL,
                avg REAL NOT NULL, min REAL NOT NULL, max REAL NOT NULL,
                PRIMARY KEY (tier, series, ts)) WITHOUT ROWID
            """,
        ]),
        Migration(version: 2, statements: [
            "CREATE INDEX samples_by_age ON samples (tier, ts)",
            """
            CREATE TABLE rule_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT, rule_id TEXT NOT NULL, rule_name TEXT NOT NULL,
                kind TEXT NOT NULL, message TEXT NOT NULL, fired_at REAL NOT NULL)
            """,
            "CREATE INDEX rule_events_by_time ON rule_events (fired_at)",
        ]),
    ]

    public static var currentVersion: Int { migrations.map(\.version).max() ?? 0 }
}

/// A persisted aggregate row.
public struct HistoryRow: Sendable, Hashable {
    public var tier: HistoryTier
    public var series: SeriesKey
    public var bucketStart: Int64
    public var average: Double
    public var minimum: Double
    public var maximum: Double

    public init(tier: HistoryTier, series: SeriesKey, bucketStart: Int64, average: Double, minimum: Double, maximum: Double) {
        self.tier = tier; self.series = series; self.bucketStart = bucketStart
        self.average = average; self.minimum = minimum; self.maximum = maximum
    }
}

/// SQLite-backed storage for downsampled history and rule events.
public actor HistoryDatabase {
    private let db: SQLiteDatabase
    private var seriesIDs: [SeriesKey: Int64] = [:]
    public nonisolated let url: URL?
    public static let maxRuleEvents = 500

    /// - Parameter url: nil opens an in-memory database (tests).
    public init(url: URL?) throws {
        self.url = url
        if let url {
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = directory
            try? mutable.setResourceValues(values)   // high-frequency history does not belong in Time Machine
        }
        db = try SQLiteDatabase(url: url)
        // Must come before the switch to WAL, which writes the first page: after that a new
        // file ignores it. Files made by StatDeck 1.3.1 and earlier convert in `returnFreePages`.
        try db.execute("PRAGMA auto_vacuum = INCREMENTAL")
        try db.execute("PRAGMA journal_mode = WAL")
        try db.execute("PRAGMA synchronous = NORMAL")
        try db.execute("PRAGMA foreign_keys = ON")
        try Self.migrate(db, to: HistorySchema.migrations)
    }

    /// Opens the history file. A damaged one is set aside as `history-damaged.sqlite` and a new
    /// file started: otherwise history would stay off for good, with nothing said.
    public static func openReplacingDamaged(url: URL) throws -> HistoryDatabase {
        do {
            return try HistoryDatabase(url: url)
        } catch let error as SQLiteError where [SQLITE_CORRUPT, SQLITE_NOTADB].contains(error.code & 0xff) {
            DeckLog.persistence.error("History file is damaged; starting a new one: \(error.description, privacy: .public)")
            let fm = FileManager.default
            let aside = url.deletingPathExtension().path + "-damaged." + url.pathExtension
            for suffix in ["", "-wal", "-shm"] {
                try? fm.removeItem(atPath: aside + suffix)
                if fm.fileExists(atPath: url.path + suffix) { try fm.moveItem(atPath: url.path + suffix, toPath: aside + suffix) }
            }
            return try HistoryDatabase(url: url)
        }
    }

    /// Exposed for migration tests.
    static func migrate(_ db: SQLiteDatabase, to migrations: [Migration]) throws {
        let current = db.userVersion
        for migration in migrations.sorted(by: { $0.version < $1.version }) where migration.version > current {
            try db.transaction {
                for statement in migration.statements { try db.execute(statement) }
                try db.setUserVersion(migration.version)
            }
        }
    }

    public func schemaVersion() -> Int { db.userVersion }

    private func seriesID(for key: SeriesKey) throws -> Int64 {
        if let id = seriesIDs[key] { return id }
        try db.run("INSERT OR IGNORE INTO series (key) VALUES (?)", [.text(key.rawValue)])
        guard let id = try db.scalarInt("SELECT id FROM series WHERE key = ?", [.text(key.rawValue)]) else {
            throw SQLiteError(code: SQLITE_ERROR, message: "series lookup failed")
        }
        seriesIDs[key] = id
        return id
    }

    /// Writes rows in a single transaction. Existing buckets are replaced (a bucket can be
    /// re-flushed after an app restart).
    public func insert(_ rows: [HistoryRow]) throws {
        guard !rows.isEmpty else { return }
        try db.transaction {
            for row in rows {
                let id = try seriesID(for: row.series)
                try db.run("INSERT OR REPLACE INTO samples (tier, series, ts, avg, min, max) VALUES (?, ?, ?, ?, ?, ?)",
                           [.int(Int64(row.tier.rawValue)), .int(id), .int(row.bucketStart),
                            .double(row.average), .double(row.minimum), .double(row.maximum)])
            }
        }
    }

    public func points(series: SeriesKey, tier: HistoryTier, from start: Date, to end: Date) throws -> [ChartPoint] {
        guard let id = try db.scalarInt("SELECT id FROM series WHERE key = ?", [.text(series.rawValue)]) else { return [] }
        let half = tier.bucketSeconds / 2
        return try db.query(
            "SELECT ts, avg, min, max FROM samples WHERE tier = ? AND series = ? AND ts >= ? AND ts <= ? ORDER BY ts",
            [.int(Int64(tier.rawValue)), .int(id), .int(Int64(start.timeIntervalSince1970 - tier.bucketSeconds)),
             .int(Int64(end.timeIntervalSince1970))]) { row in
            ChartPoint(time: Double(row.int64(0)) + half, value: row.double(1), minimum: row.double(2), maximum: row.double(3))
        }
    }

    /// Deletes rows older than each tier's retention and trims rule events.
    @discardableResult
    public func enforceRetention(now: Date) throws -> Int {
        var removed = 0
        try db.transaction {
            for tier in HistoryTier.allCases {
                let cutoff = Int64(now.timeIntervalSince1970 - tier.retention)
                try db.run("DELETE FROM samples WHERE tier = ? AND ts < ?", [.int(Int64(tier.rawValue)), .int(cutoff)])
                removed += db.changes
            }
            try db.run("DELETE FROM rule_events WHERE id NOT IN (SELECT id FROM rule_events ORDER BY fired_at DESC LIMIT ?)",
                       [.int(Int64(Self.maxRuleEvents))])
            // One primary-key lookup per tier and series, instead of scanning every sample.
            let unused = HistoryTier.allCases
                .map { "NOT EXISTS (SELECT 1 FROM samples WHERE tier = \($0.rawValue) AND series = series.id)" }
                .joined(separator: " AND ")
            try db.run("DELETE FROM series WHERE \(unused)")
        }
        seriesIDs.removeAll()
        try reclaimSpaceIfWorthwhile()
        return removed
    }

    /// Returns free pages to the file system only when more than a tenth of the file is free.
    /// Vacuuming every hour would shrink the file only for it to grow back within the hour.
    func reclaimSpaceIfWorthwhile() throws {
        guard let pages = try db.scalarInt("PRAGMA page_count", []), let free = try db.scalarInt("PRAGMA freelist_count", []),
              pages > 0, free * 10 > pages else { return }
        try returnFreePages()
    }

    private func returnFreePages() throws {
        if try db.scalarInt("PRAGMA auto_vacuum", []) == 0 {
            // Older files have no page map for incremental vacuuming; one full vacuum adds it.
            try db.execute("PRAGMA auto_vacuum = INCREMENTAL")
            try db.execute("VACUUM")
        } else {
            try db.execute("PRAGMA incremental_vacuum")
        }
    }

    public func clearHistory() throws {
        try db.transaction {
            try db.run("DELETE FROM samples")
            try db.run("DELETE FROM series")
        }
        seriesIDs.removeAll()
        try? returnFreePages()
        try? db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    public func clearRuleEvents() throws {
        try db.run("DELETE FROM rule_events")
    }

    public func appendRuleEvent(ruleID: UUID, ruleName: String, kind: String, message: String, date: Date) throws {
        try db.run("INSERT INTO rule_events (rule_id, rule_name, kind, message, fired_at) VALUES (?, ?, ?, ?, ?)",
                   [.text(ruleID.uuidString), .text(ruleName), .text(kind), .text(message), .double(date.timeIntervalSince1970)])
    }

    public func ruleEvents(limit: Int = 100) throws -> [RuleEventRecord] {
        try db.query("SELECT id, rule_id, rule_name, kind, message, fired_at FROM rule_events ORDER BY fired_at DESC LIMIT ?",
                     [.int(Int64(limit))]) { row in
            RuleEventRecord(id: row.int64(0), ruleID: UUID(uuidString: row.text(1) ?? "") ?? UUID(),
                            ruleName: row.text(2) ?? "", kind: row.text(3) ?? "", message: row.text(4) ?? "",
                            date: Date(timeIntervalSince1970: row.double(5)))
        }
    }

    public func statistics(droppedRows: Int) throws -> HistoryStatistics {
        let series = Int(try db.scalarInt("SELECT COUNT(*) FROM series") ?? 0)
        let rows = Int(try db.scalarInt("SELECT COUNT(*) FROM samples") ?? 0)
        let oldest = try db.scalarInt("SELECT MIN(ts) FROM samples").map { Date(timeIntervalSince1970: Double($0)) }
        var size: UInt64 = 0
        if let url {
            for suffix in ["", "-wal", "-shm"] {
                let path = url.path + suffix
                size += (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0
            }
        }
        return HistoryStatistics(seriesCount: series, rowCount: rows, fileSizeBytes: size, droppedRows: droppedRows, oldestSample: oldest)
    }

    public func checkpoint() {
        try? db.execute("PRAGMA wal_checkpoint(PASSIVE)")
    }
}
