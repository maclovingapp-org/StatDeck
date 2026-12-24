import Foundation

/// Running aggregate for one open bucket.
struct BucketAccumulator: Sendable {
    var start: Int64
    var sum: Double = 0
    var count: Double = 0
    var minimum: Double = .infinity
    var maximum: Double = -.infinity

    mutating func add(_ value: Double) {
        sum += value; count += 1
        minimum = min(minimum, value); maximum = max(maximum, value)
    }

    func row(tier: HistoryTier, series: SeriesKey) -> HistoryRow? {
        guard count > 0 else { return nil }
        return HistoryRow(tier: tier, series: series, bucketStart: start, average: sum / count, minimum: minimum, maximum: maximum)
    }
}

/// Pure tier aggregation, separated for testing.
public struct TierAggregator: Sendable {
    private var open: [HistoryTier: [SeriesKey: BucketAccumulator]] = [:]

    public init() {}

    /// Adds a value and returns rows for buckets that closed because time moved on.
    public mutating func add(_ value: Double, series: SeriesKey, at time: Date) -> [HistoryRow] {
        guard value.isFinite else { return [] }
        var closed: [HistoryRow] = []
        for tier in HistoryTier.allCases {
            let width = tier.bucketSeconds
            let start = Int64((time.timeIntervalSince1970 / width).rounded(.down) * width)
            var bucket = open[tier]?[series] ?? BucketAccumulator(start: start)
            if bucket.start != start {
                if let row = bucket.row(tier: tier, series: series) { closed.append(row) }
                bucket = BucketAccumulator(start: start)
            }
            bucket.add(value)
            open[tier, default: [:]][series] = bucket
        }
        return closed
    }

    /// Rows for every open bucket (used when flushing at quit so nothing is lost).
    public func openRows() -> [HistoryRow] {
        open.flatMap { tier, buckets in buckets.compactMap { $0.value.row(tier: tier, series: $0.key) } }
    }

    public func openPoint(series: SeriesKey, tier: HistoryTier) -> ChartPoint? {
        guard let row = open[tier]?[series]?.row(tier: tier, series: series) else { return nil }
        return ChartPoint(time: Double(row.bucketStart) + tier.bucketSeconds / 2, value: row.average,
                          minimum: row.minimum, maximum: row.maximum)
    }

    /// Closes every open bucket of one series and returns their rows.
    mutating func close(series: SeriesKey) -> [HistoryRow] {
        HistoryTier.allCases.compactMap { tier in open[tier]?.removeValue(forKey: series)?.row(tier: tier, series: series) }
    }

    public mutating func removeAll() { open.removeAll() }
}

/// Receives sample batches, keeps a bounded live buffer per series, aggregates into tiers
/// and writes to SQLite in coalesced transactions. Persistence failures or slowness never
/// block collection: pending rows are bounded and the oldest are dropped (and counted).
public actor HistoryStore {
    public static let liveCapacity = 900
    public static let maxPendingRows = 40_000
    public static let maxSeries = 256

    private let database: HistoryDatabase?
    private var live: [SeriesKey: RingBuffer<ChartPoint>] = [:]
    private var aggregator = TierAggregator()
    private var pending: [HistoryRow] = []
    private var dropped = 0
    private var lastFlush = Date.distantPast
    private var lastRetention = Date.distantPast
    /// Set when a write fails (full disk, locked file). Until then batches only collect: retrying
    /// thousands of rows on every sample would burn CPU for as long as the problem lasts.
    private var retryAfter: Date?
    static let retryDelay: TimeInterval = 60
    private(set) var failedWrites = 0
    /// Rows are written every 5 minutes (and before sleep and quit). Each flush touches about
    /// one database page per series, so writing every minute cost ~200 KB of SSD writes per minute.
    public var flushInterval: TimeInterval = 300
    public var favoriteSensorIDs: Set<String> = []
    private var isRecording = true

    public init(database: HistoryDatabase?) {
        self.database = database
    }

    public func setFavoriteSensors(_ ids: Set<String>) { favoriteSensorIDs = ids }
    public func setRecording(_ enabled: Bool) { isRecording = enabled }

    public func record(_ batch: SampleBatch) async {
        guard isRecording else { return }
        let time = batch.instant.wall
        for sample in batch.samples {
            for (key, value) in SeriesExtractor.values(from: sample, favoriteSensors: favoriteSensorIDs) {
                append(value, series: key, at: time)
            }
        }
        if let retryAfter, time < retryAfter, retryAfter.timeIntervalSince(time) <= Self.retryDelay { return }
        if time.timeIntervalSince(lastFlush) >= flushInterval || pending.count >= 4_000 {
            await flush(now: time)
        }
    }

    /// Appends one value. Exposed for tests and for synthetic long-run database checks.
    public func append(_ value: Double, series: SeriesKey, at time: Date) {
        guard value.isFinite else { return }
        if live[series] == nil {
            guard live.count < Self.maxSeries || retireEndedSeries(before: time) else { return }
            live[series] = RingBuffer(capacity: Self.liveCapacity)
        }
        live[series]!.append(ChartPoint(time: time.timeIntervalSince1970, value: value))
        let closed = aggregator.add(value, series: series, at: time)
        guard !closed.isEmpty else { return }
        pending.append(contentsOf: closed)
        if pending.count > Self.maxPendingRows {
            let overflow = pending.count - Self.maxPendingRows
            pending.removeFirst(overflow)
            dropped += overflow
        }
    }

    /// Makes room for a new series by dropping the one that ended longest ago (an ejected disk
    /// image, a removed sensor). Its rows stay in the database. False if every series is current.
    private func retireEndedSeries(before now: Date) -> Bool {
        let ended = live.compactMapValues { $0.last?.time }.min { $0.value < $1.value }
        guard let ended, now.timeIntervalSince1970 - ended.value > HistoryRange.tenMinutes.duration else { return false }
        live[ended.key] = nil
        pending.append(contentsOf: aggregator.close(series: ended.key))
        return true
    }

    public func flush(now: Date, includeOpenBuckets: Bool = false) async {
        lastFlush = now
        guard let database else { pending.removeAll(); return }
        // Take the rows out before the write: `append` can run while this actor is suspended
        // in the await, and those rows must stay pending rather than be cleared with these.
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        var rows = batch
        if includeOpenBuckets { rows += aggregator.openRows() }
        if !rows.isEmpty {
            do {
                try await database.insert(rows)
                retryAfter = nil
            } catch {
                DeckLog.persistence.error("History flush failed: \(String(describing: error), privacy: .public)")
                failedWrites += 1
                retryAfter = now.addingTimeInterval(Self.retryDelay)
                // Keep the batch for the next attempt, oldest first, within the usual bound.
                pending.insert(contentsOf: batch, at: 0)
                if pending.count > Self.maxPendingRows {
                    let overflow = pending.count - Self.maxPendingRows
                    pending.removeFirst(overflow)
                    dropped += overflow
                }
            }
        }
        if now.timeIntervalSince(lastRetention) > 3600 {
            lastRetention = now
            do {
                try await database.enforceRetention(now: now)
            } catch {
                DeckLog.persistence.error("History retention failed: \(String(describing: error), privacy: .public)")
            }
            await database.checkpoint()
        }
    }

    /// Points for a chart, including not-yet-flushed buckets so the newest data shows.
    public func points(series: SeriesKey, range: HistoryRange, now: Date = Date()) async -> [ChartPoint] {
        let start = now.addingTimeInterval(-range.duration)
        guard let tier = range.tier else {
            let cutoff = start.timeIntervalSince1970
            return live[series]?.filter { $0.time >= cutoff } ?? []
        }
        var points = (try? await database?.points(series: series, tier: tier, from: start, to: now)) ?? []
        let pendingPoints = pending.lazy.filter { $0.tier == tier && $0.series == series }
            .map { ChartPoint(time: Double($0.bucketStart) + tier.bucketSeconds / 2, value: $0.average,
                              minimum: $0.minimum, maximum: $0.maximum) }
        let existing = Set(points.map(\.time))
        points += pendingPoints.filter { !existing.contains($0.time) }
        if let open = aggregator.openPoint(series: series, tier: tier), !existing.contains(open.time) {
            points.append(open)
        }
        return points.filter { $0.time >= start.timeIntervalSince1970 }.sorted { $0.time < $1.time }
    }

    public func latest(series: SeriesKey) -> ChartPoint? { live[series]?.last }

    public func liveSeriesKeys() -> [SeriesKey] { Array(live.keys) }

    /// Clears memory and the database. Throws if the database couldn't be cleared, so the
    /// user isn't told their history is gone when it isn't.
    public func clear() async throws {
        live.removeAll()
        aggregator.removeAll()
        pending.removeAll()
        dropped = 0
        try await database?.clearHistory()
    }

    public func statistics() async -> HistoryStatistics? {
        try? await database?.statistics(droppedRows: dropped)
    }

    public var droppedRowCount: Int { dropped }
}

/// Maps domain samples to history series. Only a bounded, meaningful subset is recorded:
/// no per-process history is ever stored.
public enum SeriesExtractor {
    public static func values(from sample: DomainSample, favoriteSensors: Set<String>) -> [(SeriesKey, Double)] {
        switch sample {
        case .cpu(let cpu):
            var values: [(SeriesKey, Double)] = [(.cpuTotal, cpu.total), (.cpuUser, cpu.user), (.cpuSystem, cpu.system + cpu.nice)]
            if let load = cpu.loadAverage.first { values.append((.cpuLoad1, load)) }
            for cluster in cpu.clusters { values.append((.cpuCluster(cluster.id), cluster.usage)) }
            return values
        case .gpu(let gpu):
            var values: [(SeriesKey, Double)] = []
            if let util = gpu.primary?.utilization.value { values.append((.gpuUtilization, util)) }
            if let power = gpu.primary?.powerWatts.value { values.append((.gpuPower, power)) }
            return values
        case .memory(let m):
            return [(.memoryUsed, m.usedFraction), (.memoryPressure, m.pressureLevel),
                    (.memorySwap, Double(m.swapUsed)), (.memoryCompressed, Double(m.compressed))]
        case .disks(let d):
            var values: [(SeriesKey, Double)] = [(.diskRead, d.readBytesPerSecond), (.diskWrite, d.writeBytesPerSecond)]
            for volume in d.volumes.prefix(12) where volume.kind != .system && volume.kind != .network {
                values.append((.diskFree(volume.id), volume.freeFraction))
            }
            return values
        case .network(let n):
            return [(.networkIn, n.inBytesPerSecond), (.networkOut, n.outBytesPerSecond)]
        case .latency(let l):
            return l.results.compactMap { r in r.roundTripMs.map { (.latency(r.target), $0) } }
        case .sensors(let s):
            var values: [(SeriesKey, Double)] = []
            if let hot = s.socHotspot.value { values.append((.socTemperature, hot)) }
            if let system = s.systemPowerWatts.value { values.append((.systemPower, system)) }
            for fan in s.fans { values.append((.fan(fan.id), fan.rpm)) }
            for reading in s.readings where favoriteSensors.contains(reading.id) {
                values.append((.sensor(reading.id), reading.value))
            }
            return values
        case .power(let p):
            guard let battery = p.battery else { return [] }
            var values: [(SeriesKey, Double)] = [(.batteryLevel, battery.percentage)]
            if let watts = battery.watts { values.append((.batteryWatts, watts)) }
            return values
        case .processes, .diskHealth, .publicIP, .wifi, .accessories, .weather:
            return []
        }
    }
}
