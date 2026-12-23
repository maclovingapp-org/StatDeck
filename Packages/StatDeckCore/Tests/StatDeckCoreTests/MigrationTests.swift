import Foundation
import Testing
@testable import StatDeckCore

@Suite("History database migrations")
struct MigrationTests {
    private func tableExists(_ db: SQLiteDatabase, _ name: String) throws -> Bool {
        try db.scalarInt("SELECT COUNT(*) FROM sqlite_master WHERE name = ?", [.text(name)]) == 1
    }

    @Test func schemaVersionsAreUniqueAndAscending() {
        let versions = HistorySchema.migrations.map(\.version)
        #expect(versions == versions.sorted())
        #expect(Set(versions).count == versions.count)
        #expect(HistorySchema.currentVersion == versions.max())
        #expect(HistorySchema.currentVersion >= 2)
    }

    @Test func freshDatabaseReachesTheCurrentVersion() async throws {
        let db = try HistoryDatabase(url: nil)
        #expect(await db.schemaVersion() == HistorySchema.currentVersion)
    }

    @Test func migratingFromVersionOnePreservesRows() async throws {
        let directory = CoreFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("History.sqlite")

        do {
            let v1 = try SQLiteDatabase(url: url)
            try HistoryDatabase.migrate(v1, to: HistorySchema.migrations.filter { $0.version == 1 })
            #expect(v1.userVersion == 1)
            #expect(try !tableExists(v1, "rule_events"))
            try v1.run("INSERT INTO series (id, key) VALUES (1, 'cpu.total')")
            for i in 0..<5 {
                try v1.run("INSERT INTO samples (tier, series, ts, avg, min, max) VALUES (?, 1, ?, ?, 0, 1)",
                           [.int(Int64(HistoryTier.fine.rawValue)), .int(1_800_000_000 + Int64(i) * 10), .double(Double(i) / 10)])
            }
        }   // the v1 connection closes here

        let upgraded = try HistoryDatabase(url: url)
        #expect(await upgraded.schemaVersion() == HistorySchema.currentVersion)
        let points = try await upgraded.points(series: .cpuTotal, tier: .fine,
                                               from: Date(timeIntervalSince1970: 1_800_000_000),
                                               to: Date(timeIntervalSince1970: 1_800_000_100))
        #expect(points.map(\.value) == [0, 0.1, 0.2, 0.3, 0.4])
        #expect(points.first?.time == 1_800_000_005)
        // Version 2 objects exist and work.
        try await upgraded.appendRuleEvent(ruleID: UUID(), ruleName: "r", kind: "fired", message: "m", date: Date())
        #expect(try await upgraded.ruleEvents().count == 1)
    }

    @Test func migrationIsIdempotent() throws {
        let db = try SQLiteDatabase(url: nil)
        try HistoryDatabase.migrate(db, to: HistorySchema.migrations)
        try HistoryDatabase.migrate(db, to: HistorySchema.migrations)   // would fail on CREATE TABLE if re-run
        #expect(db.userVersion == HistorySchema.currentVersion)
    }

    @Test func migrationsApplyInVersionOrderWhateverTheListOrder() throws {
        let db = try SQLiteDatabase(url: nil)
        try HistoryDatabase.migrate(db, to: HistorySchema.migrations.reversed())
        #expect(db.userVersion == HistorySchema.currentVersion)
        #expect(try tableExists(db, "samples_by_age"))
    }

    @Test func failingMigrationRollsBackAndKeepsThePreviousVersion() throws {
        let db = try SQLiteDatabase(url: nil)
        try HistoryDatabase.migrate(db, to: HistorySchema.migrations.filter { $0.version == 1 })
        try db.run("INSERT INTO series (key) VALUES ('kept')")

        let broken = Migration(version: 2, statements: [
            "CREATE TABLE half_done (x INTEGER)",
            "DELETE FROM series",
            "THIS IS NOT VALID SQL",
        ])
        #expect(throws: SQLiteError.self) {
            try HistoryDatabase.migrate(db, to: HistorySchema.migrations.filter { $0.version == 1 } + [broken])
        }
        #expect(db.userVersion == 1)
        #expect(try !tableExists(db, "half_done"))
        #expect(try db.scalarInt("SELECT COUNT(*) FROM series") == 1)

        // The real migration still applies cleanly afterwards.
        try HistoryDatabase.migrate(db, to: HistorySchema.migrations)
        #expect(db.userVersion == HistorySchema.currentVersion)
    }

    @Test func laterMigrationFailureKeepsEarlierCommittedSteps() throws {
        let db = try SQLiteDatabase(url: nil)
        let broken = Migration(version: HistorySchema.currentVersion + 1, statements: ["CREATE TABLE nope ("])
        #expect(throws: SQLiteError.self) {
            try HistoryDatabase.migrate(db, to: HistorySchema.migrations + [broken])
        }
        #expect(db.userVersion == HistorySchema.currentVersion)
        #expect(try tableExists(db, "rule_events"))
    }
}
