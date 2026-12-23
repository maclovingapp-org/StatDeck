import Foundation
import Testing
@testable import StatDeckCore

/// A fixed epoch aligned to every tier's bucket width (10 s, 120 s and 900 s).
private let t0: Double = 1_800_000_000

private func at(_ offset: Double) -> Date { Date(timeIntervalSince1970: t0 + offset) }

@Suite("Ring buffer")
struct RingBufferTests {
    @Test func overwritesOldestWhenFull() {
        var ring = RingBuffer<Int>(capacity: 3)
        #expect(ring.isEmpty && ring.first == nil && ring.last == nil)
        for i in 1...5 { ring.append(i) }
        #expect(ring.isFull)
        #expect(ring.count == 3)
        #expect(ring.elements == [3, 4, 5])
        #expect(ring.first == 3 && ring.last == 5 && ring[1] == 4)
        ring.removeAll()
        #expect(ring.isEmpty && ring.elements.isEmpty)
    }
}

@Suite("Tier aggregation")
struct TierAggregatorTests {
    @Test func tierWidthsAndRetentionPolicy() {
        #expect(HistoryTier.fine.bucketSeconds == 10 && HistoryTier.fine.retention == 12 * 3_600)
        #expect(HistoryTier.medium.bucketSeconds == 120 && HistoryTier.medium.retention == 3 * 86_400)
        #expect(HistoryTier.coarse.bucketSeconds == 900 && HistoryTier.coarse.retention == 28 * 86_400)
    }

    @Test func valuesInsideOneBucketCloseNothing() {
        var aggregator = TierAggregator()
        for offset in stride(from: 0.0, to: 10, by: 2) {
            #expect(aggregator.add(offset, series: "s", at: at(offset)).isEmpty)
        }
        #expect(aggregator.openRows().count == 3)   // one open bucket per tier
    }

    @Test func crossingTheFineBoundaryClosesOnlyTheFineBucket() throws {
        var aggregator = TierAggregator()
        _ = aggregator.add(1, series: "s", at: at(0))
        _ = aggregator.add(5, series: "s", at: at(4))
        _ = aggregator.add(3, series: "s", at: at(8))
        let closed = aggregator.add(100, series: "s", at: at(10))
        let row = try #require(closed.first)
        #expect(closed.count == 1)
        #expect(row.tier == .fine && row.series == "s")
        #expect(row.bucketStart == Int64(t0))
        #expect(row.average == 3 && row.minimum == 1 && row.maximum == 5)
    }

    @Test func crossingLargerBoundariesClosesEachTier() {
        var aggregator = TierAggregator()
        _ = aggregator.add(1, series: "s", at: at(0))
        let at120 = aggregator.add(2, series: "s", at: at(120))
        #expect(Set(at120.map(\.tier)) == [.fine, .medium])
        let at900 = aggregator.add(3, series: "s", at: at(900))
        #expect(Set(at900.map(\.tier)) == [.fine, .medium, .coarse])
        let coarse = at900.first { $0.tier == .coarse }!
        #expect(coarse.bucketStart == Int64(t0))
        #expect(coarse.average == 1.5 && coarse.minimum == 1 && coarse.maximum == 2)
    }

    @Test func seriesAreIndependentAndNonFiniteValuesIgnored() {
        var aggregator = TierAggregator()
        _ = aggregator.add(1, series: "a", at: at(0))
        #expect(aggregator.add(.nan, series: "a", at: at(50)).isEmpty)
        #expect(aggregator.add(.infinity, series: "b", at: at(50)).isEmpty)
        #expect(aggregator.add(2, series: "b", at: at(10)).isEmpty)       // first value of "b"
        #expect(aggregator.add(3, series: "a", at: at(10)).count == 1)   // closes "a" only
    }

    @Test func openPointIsCentredInItsBucket() throws {
        var aggregator = TierAggregator()
        _ = aggregator.add(4, series: "s", at: at(122))
        _ = aggregator.add(8, series: "s", at: at(125))
        let fine = try #require(aggregator.openPoint(series: "s", tier: .fine))
        #expect(fine.time == t0 + 120 + 5)
        #expect(fine.value == 6 && fine.minimum == 4 && fine.maximum == 8)
        let medium = try #require(aggregator.openPoint(series: "s", tier: .medium))
        #expect(medium.time == t0 + 120 + 60)
        #expect(aggregator.openPoint(series: "other", tier: .fine) == nil)
        aggregator.removeAll()
        #expect(aggregator.openRows().isEmpty)
    }
}

@Suite("History store and database")
struct HistoryStoreTests {
    /// 12 minutes of 2-second samples cycling 0…9.
    private func fill(_ store: HistoryStore, series: SeriesKey = .cpuTotal, from start: Double = 0, seconds: Double = 720) async {
        var i = 0
        for offset in stride(from: start, to: start + seconds, by: 2) {
            await store.append(Double(i % 10), series: series, at: at(offset))
            i += 1
        }
    }

    @Test func freshInMemoryDatabaseIsEmpty() async throws {
        let db = try HistoryDatabase(url: nil)
        let stats = try await db.statistics(droppedRows: 0)
        #expect(stats.rowCount == 0 && stats.seriesCount == 0 && stats.oldestSample == nil && stats.fileSizeBytes == 0)
    }

    @Test func queriesIncludeUnflushedAndOpenBuckets() async throws {
        let db = try HistoryDatabase(url: nil)
        let store = HistoryStore(database: db)
        await fill(store)
        let now = at(720)

        // Nothing has been written yet: 71 closed fine buckets are pending plus 1 open bucket.
        let pendingPoints = await store.points(series: .cpuTotal, range: .oneHour, now: now)
        #expect(pendingPoints.count == 72)
        #expect(try await db.statistics(droppedRows: 0).rowCount == 0)
        #expect(pendingPoints.first?.time == t0 + 5)
        #expect(pendingPoints.last?.time == t0 + 715)
        #expect(Set(pendingPoints.map(\.value)) == [2, 7])

        await store.flush(now: now)
        let flushedPoints = await store.points(series: .cpuTotal, range: .oneHour, now: now)
        #expect(flushedPoints == pendingPoints)
        let stats = try #require(await store.statistics())
        #expect(stats.seriesCount == 1)
        #expect(stats.rowCount == 71 + 5 + 0)   // fine 71, medium 5, coarse 0 closed

        // Flushing open buckets must not create duplicate chart points.
        await store.flush(now: now, includeOpenBuckets: true)
        let withOpen = await store.points(series: .cpuTotal, range: .oneHour, now: now)
        #expect(withOpen.count == 72)
        #expect(Set(withOpen.map(\.time)).count == withOpen.count)

        let medium = await store.points(series: .cpuTotal, range: .oneDay, now: now)
        #expect(medium.count == 6)
        #expect(medium.map(\.time) == (0..<6).map { t0 + Double($0) * 120 + 60 })
        #expect(medium.allSatisfy { $0.minimum == 0 && $0.maximum == 9 })
    }

    @Test func liveRangeComesFromTheRingBuffer() async throws {
        let store = HistoryStore(database: nil)
        await fill(store)
        let points = await store.points(series: .cpuTotal, range: .tenMinutes, now: at(720))
        #expect(points.count == 300)
        #expect(points.first?.time == t0 + 120)
        #expect(await store.latest(series: .cpuTotal)?.time == t0 + 718)
        #expect(await store.points(series: "unknown", range: .tenMinutes, now: at(720)).isEmpty)
    }

    @Test func rangesOutsideTheQueryWindowAreExcluded() async throws {
        let db = try HistoryDatabase(url: nil)
        let store = HistoryStore(database: db)
        await fill(store, seconds: 3 * 3_600)
        await store.flush(now: at(3 * 3_600))
        let lastHour = await store.points(series: .cpuTotal, range: .oneHour, now: at(3 * 3_600))
        #expect(!lastHour.isEmpty)
        #expect(lastHour.allSatisfy { $0.time >= t0 + 2 * 3_600 })
        #expect(lastHour.count <= 361)
    }

    @Test func sleepGapsProduceSeparateSegments() async throws {
        let db = try HistoryDatabase(url: nil)
        let store = HistoryStore(database: db)
        await fill(store, from: 0, seconds: 600)
        await fill(store, from: 600 + 3_600, seconds: 600)   // an hour asleep
        let now = at(600 + 3_600 + 600)
        await store.flush(now: now)

        let fine = await store.points(series: .cpuTotal, range: .threeHours, now: now)
        let fineSegments = Downsampler.segments(fine, maximumGap: HistoryRange.threeHours.maximumGap)
        #expect(fineSegments.count == 2)
        #expect(fineSegments.map { $0.points.count } == [60, 60])

        // The live buffer splits on its own shorter threshold.
        let live = HistoryStore(database: nil)
        await fill(live, from: 0, seconds: 60)
        await fill(live, from: 60 + 45, seconds: 60)   // 45 s pause
        let livePoints = await live.points(series: .cpuTotal, range: .tenMinutes, now: at(200))
        #expect(Downsampler.segments(livePoints, maximumGap: HistoryRange.tenMinutes.maximumGap).count == 2)
    }

    @Test func rangeTiersAndGapThresholds() {
        #expect(HistoryRange.tenMinutes.tier == nil && HistoryRange.tenMinutes.maximumGap == 12)
        #expect(HistoryRange.twelveHours.tier == .fine && HistoryRange.twelveHours.maximumGap == 35)
        #expect(HistoryRange.threeDays.tier == .medium && HistoryRange.threeDays.maximumGap == 420)
        #expect(HistoryRange.twentyEightDays.tier == .coarse && HistoryRange.twentyEightDays.maximumGap == 3_150)
        // Every persisted range fits inside its tier's retention.
        for range in HistoryRange.allCases {
            if let tier = range.tier { #expect(range.duration <= tier.retention, "\(range)") }
        }
    }

    @Test func retentionDeletesRowsOlderThanEachTier() async throws {
        let db = try HistoryDatabase(url: nil)
        let now = at(0)
        func row(_ tier: HistoryTier, _ series: SeriesKey, ageHours: Double) -> HistoryRow {
            HistoryRow(tier: tier, series: series, bucketStart: Int64(t0 - ageHours * 3_600), average: 1, minimum: 1, maximum: 1)
        }
        try await db.insert([
            row(.fine, "keep", ageHours: 11), row(.fine, "old.only", ageHours: 13),
            row(.medium, "keep", ageHours: 2 * 24), row(.medium, "old.only", ageHours: 4 * 24),
            row(.coarse, "keep", ageHours: 27 * 24), row(.coarse, "old.only", ageHours: 29 * 24),
        ])
        #expect(try await db.statistics(droppedRows: 0).seriesCount == 2)
        let removed = try await db.enforceRetention(now: now)
        #expect(removed == 3)
        let stats = try await db.statistics(droppedRows: 0)
        #expect(stats.rowCount == 3)
        #expect(stats.seriesCount == 1)   // a series with no remaining rows is dropped
        #expect(try await db.points(series: "old.only", tier: .fine, from: at(-100 * 86_400), to: now).isEmpty)
        #expect(try await db.points(series: "keep", tier: .coarse, from: at(-28 * 86_400), to: now).count == 1)

        // Series ids are re-resolved after cleanup.
        try await db.insert([row(.fine, "old.only", ageHours: 1)])
        #expect(try await db.points(series: "old.only", tier: .fine, from: at(-86_400), to: now).count == 1)
    }

    @Test func retentionTrimsRuleEventsToTheNewest() async throws {
        let db = try HistoryDatabase(url: nil)
        let id = UUID()
        let extra = 10
        for i in 0..<(HistoryDatabase.maxRuleEvents + extra) {
            try await db.appendRuleEvent(ruleID: id, ruleName: "CPU", kind: "fired", message: "m\(i)", date: at(Double(i)))
        }
        try await db.enforceRetention(now: at(10_000))
        let events = try await db.ruleEvents(limit: 10_000)
        #expect(events.count == HistoryDatabase.maxRuleEvents)
        #expect(events.first?.message == "m\(HistoryDatabase.maxRuleEvents + extra - 1)")   // newest first
        #expect(events.last?.date == at(Double(extra)))
        #expect(events.allSatisfy { $0.ruleID == id && $0.kind == "fired" })
        try await db.clearRuleEvents()
        #expect(try await db.ruleEvents().isEmpty)
    }

    @Test func clearRemovesLiveAndPersistedHistory() async throws {
        let db = try HistoryDatabase(url: nil)
        let store = HistoryStore(database: db)
        await fill(store)
        await store.flush(now: at(720), includeOpenBuckets: true)
        #expect(try #require(await store.statistics()).rowCount > 0)
        try await store.clear()
        #expect(await store.liveSeriesKeys().isEmpty)
        #expect(await store.points(series: .cpuTotal, range: .oneHour, now: at(720)).isEmpty)
        #expect(await store.points(series: .cpuTotal, range: .tenMinutes, now: at(720)).isEmpty)
        let stats = try #require(await store.statistics())
        #expect(stats.rowCount == 0 && stats.seriesCount == 0)
        #expect(await store.droppedRowCount == 0)
    }

    @Test func pendingRowsAreBoundedAndDropsAreCounted() async {
        let store = HistoryStore(database: nil)
        var reference = TierAggregator()
        var closed = 0
        let seriesCount = 200, steps = 250
        for step in 0..<steps {
            let time = at(Double(step) * 10)
            for s in 0..<seriesCount {
                let key = SeriesKey("synthetic.\(s)")
                await store.append(Double(step), series: key, at: time)
                closed += reference.add(Double(step), series: key, at: time).count
            }
        }
        #expect(closed > HistoryStore.maxPendingRows)
        #expect(await store.droppedRowCount == closed - HistoryStore.maxPendingRows)
    }

    @Test func liveSeriesCountIsBounded() async {
        let store = HistoryStore(database: nil)
        for s in 0..<(HistoryStore.maxSeries + 44) {
            await store.append(1, series: SeriesKey("s.\(s)"), at: at(0))
        }
        #expect(await store.liveSeriesKeys().count == HistoryStore.maxSeries)
        #expect(await store.latest(series: SeriesKey("s.\(HistoryStore.maxSeries + 10)")) == nil)
    }

    @Test func nonFiniteValuesAreNeverRecorded() async {
        let store = HistoryStore(database: nil)
        await store.append(.nan, series: "x", at: at(0))
        await store.append(.infinity, series: "x", at: at(1))
        #expect(await store.liveSeriesKeys().isEmpty)
    }

    @Test func recordExtractsSeriesAndRespectsThePauseSwitch() async {
        let store = HistoryStore(database: nil)
        let batch = SampleBatch(instant: SampleInstant(monotonic: 1, wall: at(0)),
                                samples: [.cpu(CoreFixtures.cpu(total: 0.25, load1: 2.5))], isBaseline: false)
        await store.record(batch)
        #expect(await store.latest(series: .cpuTotal)?.value == 0.25)
        #expect(await store.latest(series: .cpuLoad1)?.value == 2.5)

        await store.setRecording(false)
        let later = SampleBatch(instant: SampleInstant(monotonic: 2, wall: at(2)),
                                samples: [.cpu(CoreFixtures.cpu(total: 0.9))], isBaseline: false)
        await store.record(later)
        #expect(await store.latest(series: .cpuTotal)?.value == 0.25)
    }

    // MARK: Series extraction

    @Test func seriesExtractionIsBoundedAndSkipsUnusableValues() {
        func keys(_ sample: DomainSample, favorites: Set<String> = []) -> [String] {
            SeriesExtractor.values(from: sample, favoriteSensors: favorites).map(\.0.rawValue)
        }
        var cpu = CoreFixtures.cpu(total: 0.5)
        cpu.clusters = [ClusterLoad(cluster: CoreCluster(id: 1, name: "E", kind: .efficiency, coreIDs: [0]), usage: 0.1,
                                    frequencyMHz: .unsupported("n/a"))]
        #expect(keys(.cpu(cpu)) == ["cpu.total", "cpu.user", "cpu.system", "cpu.load1", "cpu.cluster.1"])
        #expect(keys(.memory(CoreFixtures.memory())) == ["mem.used", "mem.pressure", "mem.swap", "mem.compressed"])

        let volumes = [CoreFixtures.volume(id: "root", total: 100, free: 50, important: nil),
                       CoreFixtures.volume(id: "vm", kind: .system, total: 100, free: 50, important: nil, root: false),
                       CoreFixtures.volume(id: "nas", kind: .network, total: 100, free: 50, important: nil, root: false),
                       CoreFixtures.volume(id: "ext", kind: .externalDisk, total: 100, free: 50, important: nil, root: false)]
        #expect(keys(.disks(DiskSnapshot(volumes: volumes, devices: []))) ==
                ["disk.read", "disk.write", "disk.free.root", "disk.free.ext"])

        let reading = SensorReading(id: "hid:PMU tdie1", name: "PMU tdie1", rawKey: "PMU tdie1", kind: .temperature,
                                    group: .soc, source: .hidEventSystem, value: 48, isLabelValidated: true)
        let fan = FanReading(id: 0, name: "Left", rpm: 1_800, minimumRPM: 1_200, maximumRPM: 5_000, targetRPM: nil,
                             isSystemControlled: true)
        let sensors = CoreFixtures.sensors(fans: [fan], readings: [reading])
        #expect(keys(.sensors(sensors)) == ["sensor.soc", "sensor.fan.0"])
        #expect(keys(.sensors(sensors), favorites: ["hid:PMU tdie1"]) == ["sensor.soc", "sensor.fan.0", "sensor.id.hid:PMU tdie1"])

        let latency = LatencySnapshot(results: [
            LatencyResult(target: "router", resolvedAddress: nil, roundTripMs: 3.2, lossFraction: 0, error: nil),
            LatencyResult(target: "example.com", resolvedAddress: nil, roundTripMs: nil, lossFraction: 1, error: "timeout"),
        ])
        #expect(keys(.latency(latency)) == ["latency.router"])

        #expect(keys(.power(CoreFixtures.power(source: .ac))).isEmpty)
        #expect(keys(.power(CoreFixtures.power(source: .battery, battery: CoreFixtures.battery(percentage: 0.5, state: .discharging))))
                == ["power.battery", "power.battery.watts"])
        #expect(keys(.processes(.empty)).isEmpty)
    }
}

/// Writes four weeks of synthetic history the way the app does (aggregate, flush hourly,
/// enforce retention periodically) and checks that the database stays bounded.
@Suite("Long-term history simulation")
struct LongTermHistoryTests {
    @Test func twentyEightDaysOfTwentySeriesStayBounded() async throws {
        let directory = CoreFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try HistoryDatabase(url: directory.appendingPathComponent("History.sqlite"))

        let seriesCount = 20
        let sampleInterval = 60.0            // one sample per minute keeps the run fast
        let days = 28.0
        let start = t0 - days * 86_400
        let keys = (0..<seriesCount).map { SeriesKey("sim.\($0)") }
        var aggregator = TierAggregator()
        var pending: [HistoryRow] = []
        var time = start
        var inserted = 0
        var nextRetention = start + 6 * 3_600

        while time <= t0 {
            let date = Date(timeIntervalSince1970: time)
            for (index, key) in keys.enumerated() {
                let value = 50 + 40 * sin(time / 3_600 + Double(index))
                pending += aggregator.add(value, series: key, at: date)
            }
            time += sampleInterval
            if time.truncatingRemainder(dividingBy: 3_600) == 0 {
                inserted += pending.count
                try await db.insert(pending)
                pending.removeAll(keepingCapacity: true)
            }
            if time >= nextRetention {
                try await db.enforceRetention(now: Date(timeIntervalSince1970: time))
                nextRetention += 6 * 3_600
            }
        }
        inserted += pending.count
        try await db.insert(pending)
        let end = Date(timeIntervalSince1970: t0)
        try await db.enforceRetention(now: end)
        await db.checkpoint()

        let stats = try await db.statistics(droppedRows: 0)
        // Upper bound: every bucket start in [now − retention, now] for every tier and series.
        let perSeriesBound = HistoryTier.allCases.reduce(0) { $0 + Int($1.retention / $1.bucketSeconds) + 1 }
        let bound = seriesCount * perSeriesBound
        print("Long-term simulation: inserted \(inserted) rows, kept \(stats.rowCount) (bound \(bound)), "
              + "series \(stats.seriesCount), database size \(stats.fileSizeBytes) bytes "
              + "(\(DeckFormat.bytes(Double(stats.fileSizeBytes)))), oldest \(stats.oldestSample.map { "\($0)" } ?? "none")")

        #expect(inserted > bound)                      // retention actually had work to do
        #expect(stats.rowCount <= bound)
        #expect(stats.seriesCount == seriesCount)
        let coarsePerSeries = Int(HistoryTier.coarse.retention / HistoryTier.coarse.bucketSeconds)
        #expect(stats.rowCount >= seriesCount * (coarsePerSeries - 2))
        let oldest = try #require(stats.oldestSample)
        #expect(oldest >= end.addingTimeInterval(-HistoryTier.coarse.retention))
        #expect(stats.fileSizeBytes > 0)
        #expect(stats.fileSizeBytes < 64 * 1_024 * 1_024)

        let fine = try await db.points(series: keys[0], tier: .fine, from: end.addingTimeInterval(-86_400), to: end)
        #expect(fine.allSatisfy { $0.time >= end.timeIntervalSince1970 - HistoryTier.fine.retention })
        let coarse = try await db.points(series: keys[0], tier: .coarse, from: end.addingTimeInterval(-28 * 86_400), to: end)
        #expect(coarse.count <= coarsePerSeries + 1)
        #expect(coarse.count >= coarsePerSeries - 2)
    }
}
