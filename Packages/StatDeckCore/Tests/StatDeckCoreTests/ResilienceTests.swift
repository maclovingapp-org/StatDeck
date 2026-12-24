import Darwin
import Foundation
import Testing
@testable import StatDeckCore
import CStatDeckNative
import os

/// Regressions found in the December 2026 audit: leaks, odd input and failures that must not
/// stop monitoring or lose history.
@Suite("Resilience") struct ResilienceTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("StatDeckResilience-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func hostPortReferences() -> UInt32 {
        let port = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, port) }
        var references: mach_port_urefs_t = 0
        mach_port_get_refs(mach_task_self_, port, MACH_PORT_RIGHT_SEND, &references)
        return references
    }

    @Test func samplingDoesNotLeakHostPortReferences() {
        _ = CPUCollector.readTicks(); _ = MemoryCollector.readVMStatistics()
        let before = hostPortReferences()
        for _ in 0..<500 { _ = CPUCollector.readTicks(); _ = MemoryCollector.readVMStatistics() }
        #expect(hostPortReferences() < before + 100)
    }

    /// Every ICMP socket on the Mac receives every echo reply, so a reply to another program's
    /// ping with the same sequence number must not count as ours. Loopback only.
    @Test func echoIgnoresRepliesToOtherPings() async {
        let stop = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            var rtt = 0.0
            while stop.wait(timeout: .now() + .milliseconds(2)) == .timedOut { _ = sd_icmp_echo("127.0.0.1", 50, 0x1111, 7, &rtt) }
            done.signal()
        }
        let status = await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                var rtt = 0.0
                // Nothing answers on 127.0.0.2: macOS configures only 127.0.0.1.
                continuation.resume(returning: sd_icmp_echo("127.0.0.2", 400, 0x2222, 7, &rtt))
                stop.signal()
            }
        }
        #expect(status == 1)
        var rtt = 0.0
        #expect(sd_icmp_echo("127.0.0.1", 1000, 0x3333, 9, &rtt) == 0)
    }

    @Test func clearingHistoryGivesTheSpaceBack() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        let database = try HistoryDatabase(url: url)
        let rows = (0..<20_000).map { HistoryRow(tier: .fine, series: "cpu.total", bucketStart: Int64($0) * 10, average: 1, minimum: 0, maximum: 2) }
        try await database.insert(rows)
        await database.checkpoint()
        let full = try await database.statistics(droppedRows: 0).fileSizeBytes
        try await database.clearHistory()
        let cleared = try await database.statistics(droppedRows: 0).fileSizeBytes
        #expect(cleared < full / 4, "\(full) bytes before, \(cleared) after")
    }

    @Test func newSeriesAreRecordedAfterManyOldOnesEnded() async {
        let store = HistoryStore(database: nil)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<HistoryStore.maxSeries { await store.append(1, series: SeriesKey("disk.free.\(i)"), at: start) }
        await store.append(0.5, series: "disk.free.new", at: start.addingTimeInterval(3600))
        #expect(await store.latest(series: "disk.free.new")?.value == 0.5)
        #expect(await store.liveSeriesKeys().count <= HistoryStore.maxSeries)
    }

    /// History files made before the fix have no incremental-vacuum page map.
    @Test func olderHistoryFilesShrinkToo() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        do {
            let old = try SQLiteDatabase(url: url)
            try old.execute("PRAGMA journal_mode = WAL")
            try HistoryDatabase.migrate(old, to: HistorySchema.migrations)
        }
        let database = try HistoryDatabase(url: url)
        let rows = (0..<20_000).map { HistoryRow(tier: .fine, series: "cpu.total", bucketStart: Int64($0) * 10, average: 1, minimum: 0, maximum: 2) }
        try await database.insert(rows)
        // Everything but the newest 1,000 rows is past its retention.
        try await database.enforceRetention(now: Date(timeIntervalSince1970: 190_000 + HistoryTier.fine.retention))
        await database.checkpoint()
        let points = try await database.points(series: "cpu.total", tier: .fine, from: .distantPast, to: Date(timeIntervalSince1970: 300_000))
        #expect(points.count == 1_000)
        let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        #expect(size < 200_000, "\(size) bytes for 1,000 rows")
    }

    @Test func damagedHistoryFileIsReplaced() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        try Data(repeating: 0x41, count: 40_000).write(to: url)
        #expect(throws: SQLiteError.self) { try HistoryDatabase(url: url) }
        let database = try HistoryDatabase.openReplacingDamaged(url: url)
        try await database.insert([HistoryRow(tier: .fine, series: "cpu.total", bucketStart: 10, average: 1, minimum: 1, maximum: 1)])
        #expect(try await database.statistics(droppedRows: 0).rowCount == 1)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("history-damaged.sqlite").path))
    }

    /// A write that keeps failing is retried once a minute, and nothing is lost meanwhile.
    @Test func failedWritesBackOff() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        let store = HistoryStore(database: try HistoryDatabase(url: url))
        let other = try SQLiteDatabase(url: url)
        try other.execute("ALTER TABLE samples RENAME TO hidden")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<4_200 { await store.append(1, series: "cpu.total", at: start.addingTimeInterval(Double(i) * 10)) }
        var now = start.addingTimeInterval(42_000)
        func sample() -> SampleBatch {
            SampleBatch(instant: SampleInstant(monotonic: 0, wall: now), samples: [.latency(LatencySnapshot(results: []))], isBaseline: false)
        }
        for _ in 0..<20 { await store.record(sample()); now.addTimeInterval(2) }
        #expect(await store.failedWrites == 1)
        try other.execute("ALTER TABLE hidden RENAME TO samples")
        now.addTimeInterval(60)
        await store.record(sample())
        #expect(await store.failedWrites == 1)
        #expect(await store.statistics()?.rowCount ?? 0 >= 4_199)
        #expect(await store.droppedRowCount == 0)
    }

    @Test func absurdVolumeSizesDoNotCrash() {
        #expect(DiskCollector.bytes(blocks: .max, blockSize: 4096) == .max)
        #expect(DiskCollector.bytes(blocks: 1_000, blockSize: 4096) == 4_096_000)
    }

    @Test func reusedProcessIDStartsAgain() async {
        let me = getpid()
        let call = OSAllocatedUnfairLock(initialState: 0)
        let none: @Sendable () -> [ProcessGPUTime] = { [] }
        let collector = ProcessCollector(logicalCores: 1, listLength: 5, systemReadInterval: 1, readSystemTable: { nil },
                                         readNetworkTable: { nil }, readGPUTable: none) { pid in
            guard pid == me else { return nil }
            var info = rusage_info_v6()
            let step = call.withLock { $0 += 1; return UInt64($0) }
            info.ri_user_time = step * 24_000_000
            info.ri_proc_start_abstime = step < 3 ? 100 : 900   // the third reading is a new process
            return info
        }
        func cpuNames(_ time: Double) async -> [Int32] {
            guard case .processes(let snapshot)? = await collector.collect(at: SampleInstant(monotonic: time, wall: Date())) else { return [] }
            return snapshot.byCPU.map(\.pid)
        }
        #expect(await cpuNames(10).isEmpty)
        #expect(await cpuNames(12) == [me])
        #expect(await cpuNames(14).isEmpty, "a new process has no rate against the old one")
        #expect(await cpuNames(16) == [me])
    }

    @Test func aStuckToolIsEnded() async {
        let clock = ContinuousClock()
        let start = clock.now
        let output = await SystemTool.output(of: "/bin/sleep", arguments: ["20"], timeout: 0.3)
        #expect(output == nil)
        #expect(clock.now - start < .seconds(10))
    }

    /// A process table that never answers must not hold up the other measurements.
    @Test func slowProcessToolsDoNotStallOtherDomains() async {
        let processes = ProcessCollector(readSystemTable: { try? await Task.sleep(for: .seconds(8)); return nil })
        await processes.setIncludeSystemProcesses(true)
        var schedules: [MetricDomain: DomainSchedule] = [:]
        for domain in [MetricDomain.memory, .processes] { schedules[domain] = DomainSchedule(enabled: true, backgroundInterval: 1, visibleInterval: 1) }
        let coordinator = SamplingCoordinator(schedules: schedules)
        await coordinator.register(processes)
        await coordinator.register(MemoryCollector())
        let clock = ContinuousClock(), start = clock.now
        var batches = 0
        let stream = await coordinator.subscribe()
        await coordinator.start()
        for await _ in stream { batches += 1; if batches == 3 { break } }
        await coordinator.stop()
        #expect(clock.now - start < .seconds(7))
    }
}
