import Foundation
import os

/// Scheduling policy for one domain.
public struct DomainSchedule: Sendable, Hashable {
    public var enabled: Bool
    public var backgroundInterval: Double
    public var visibleInterval: Double
    /// Sampled only while something showing it is on screen (e.g. process lists, which
    /// feed no rules or history).
    public var visibleOnly: Bool

    public init(enabled: Bool, backgroundInterval: Double, visibleInterval: Double, visibleOnly: Bool = false) {
        self.enabled = enabled
        self.backgroundInterval = backgroundInterval
        self.visibleInterval = visibleInterval
        self.visibleOnly = visibleOnly
    }

    public static func `default`(for domain: MetricDomain, enabled: Bool = true) -> DomainSchedule {
        DomainSchedule(enabled: enabled, backgroundInterval: domain.defaultInterval, visibleInterval: domain.visibleInterval)
    }
}

/// Pure scheduling logic, separated from the actor for testing.
public struct SamplingPlan: Sendable {
    public var schedules: [MetricDomain: DomainSchedule]
    public var visible: Set<MetricDomain> = []
    public var lowPowerMode = false
    public var nextDue: [MetricDomain: Double] = [:]

    public init(schedules: [MetricDomain: DomainSchedule]) { self.schedules = schedules }

    /// Effective interval: visible domains sample faster; Low Power Mode doubles background
    /// intervals (never the visible ones, so an open menu still feels live).
    public func interval(for domain: MetricDomain) -> Double? {
        guard let schedule = schedules[domain], schedule.enabled else { return nil }
        if visible.contains(domain) { return max(domain.minimumInterval, schedule.visibleInterval) }
        if schedule.visibleOnly { return nil }
        let base = max(domain.minimumInterval, schedule.backgroundInterval)
        return lowPowerMode ? base * 2 : base
    }

    /// Domains due at `now`. Intervals are aligned to whole seconds so domains that share a
    /// cadence are collected in the same tick (fewer wake-ups).
    public mutating func takeDue(now: Double) -> [MetricDomain] {
        var due: [MetricDomain] = []
        // Slower domains land on the fastest domain's grid, so they share its wake-ups:
        // with 3 s and 5 s domains, the 5 s ones run every 6 s and the process wakes 10
        // times per 30 s instead of 14.
        let base = MetricDomain.allCases.compactMap { interval(for: $0) }.min()
        for domain in MetricDomain.allCases {
            guard let interval = interval(for: domain) else { nextDue[domain] = nil; continue }
            let next = nextDue[domain] ?? now
            if next <= now + 0.05 {
                due.append(domain)
                var aligned = (now / interval).rounded(.down) * interval + interval
                if let base, interval > base {
                    aligned = (aligned / base - 1e-9).rounded(.up) * base
                }
                nextDue[domain] = max(aligned, now + interval * 0.5)
            }
        }
        return due
    }

    /// Seconds until the next due domain (nil when nothing is enabled).
    public func timeUntilNext(now: Double) -> Double? {
        let candidates = MetricDomain.allCases.compactMap { domain -> Double? in
            guard interval(for: domain) != nil else { return nil }
            return (nextDue[domain] ?? now) - now
        }
        return candidates.min().map { max(0, $0) }
    }

    /// Make a domain due immediately (it just became visible or was re-enabled).
    public mutating func expedite(_ domain: MetricDomain, now: Double) {
        if let due = nextDue[domain], due > now { nextDue[domain] = now }
    }
}

/// The single scheduler for every collector. One task sleeps until the next due domain,
/// collects fast domains concurrently, runs slow domains out-of-band, and publishes
/// `SampleBatch` values to every subscriber.
public actor SamplingCoordinator {
    private var collectors: [MetricDomain: any MetricCollector] = [:]
    private var plan: SamplingPlan
    private var loop: Task<Void, Never>?
    private var slowInFlight: Set<MetricDomain> = []
    private var continuations: [UUID: AsyncStream<SampleBatch>.Continuation] = [:]
    /// The user's pause and system sleep are separate: waking must not resume monitoring
    /// the user paused.
    private var userPaused = false
    private var isAsleep = false
    private var isPaused: Bool { userPaused || isAsleep }
    private var needsBaseline = true
    private var sleeper: (token: UUID, continuation: CheckedContinuation<Void, Never>)?
    private var sleepTimer: Task<Void, Never>?
    private let clock = ContinuousClock()
    public private(set) var lastTickDuration: Duration = .zero

    static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    public init(schedules: [MetricDomain: DomainSchedule]) {
        self.plan = SamplingPlan(schedules: schedules)
    }

    public func register(_ collector: any MetricCollector) {
        collectors[collector.domain] = collector
    }

    public func collector(for domain: MetricDomain) -> (any MetricCollector)? { collectors[domain] }

    /// A new independent stream of batches. Buffering keeps only the newest few batches so
    /// a slow consumer (for example persistence) never delays collection.
    public func subscribe(bufferingNewest limit: Int = 4) -> AsyncStream<SampleBatch> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<SampleBatch>.makeStream(bufferingPolicy: .bufferingNewest(limit))
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        continuations[id] = continuation
        return stream
    }

    private func removeSubscriber(_ id: UUID) { continuations[id] = nil }

    public func start() {
        guard loop == nil else { return }
        needsBaseline = true
        loop = Task(priority: .utility) { [weak self] in
            await self?.run()
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        wake(token: nil)
    }

    public var paused: Bool { userPaused }

    public func setPaused(_ paused: Bool) {
        guard paused != userPaused else { return }
        userPaused = paused
        if !paused { rebaseline() }
        poke()
    }

    public func updateSchedules(_ schedules: [MetricDomain: DomainSchedule]) {
        let now = MonotonicClock.uptimeSeconds()
        for (domain, schedule) in schedules where plan.schedules[domain]?.enabled != true && schedule.enabled {
            plan.nextDue[domain] = now
        }
        plan.schedules = schedules
        poke()
    }

    public func setVisible(_ domains: Set<MetricDomain>) {
        let now = MonotonicClock.uptimeSeconds()
        let added = domains.subtracting(plan.visible)
        plan.visible = domains
        added.forEach { plan.expedite($0, now: now) }
        poke()
    }

    public func setLowPowerMode(_ enabled: Bool) {
        plan.lowPowerMode = enabled
    }

    /// Call before the Mac sleeps: nothing is collected until `systemDidWake()`.
    public func systemWillSleep() { isAsleep = true }

    /// Call after wake: every collector re-baselines so the first post-wake rate is not a
    /// spike averaged over the sleep period.
    public func systemDidWake() {
        isAsleep = false
        rebaseline()
        poke()
    }

    /// Request an immediate sample of one domain (for example after changing a setting).
    public func refresh(_ domain: MetricDomain) {
        plan.nextDue[domain] = MonotonicClock.uptimeSeconds()
        poke()
    }

    private func rebaseline() {
        needsBaseline = true
        for collector in collectors.values {
            Task { await collector.resetBaseline() }
        }
        let now = MonotonicClock.uptimeSeconds()
        for domain in MetricDomain.allCases { plan.nextDue[domain] = now }
    }

    private func poke() { wake(token: nil) }

    private func wake(token: UUID?) {
        guard let sleeper, token == nil || sleeper.token == token else { return }
        self.sleeper = nil
        // Woken early: stop the pending timer so it doesn't wake the process later for nothing.
        sleepTimer?.cancel()
        sleepTimer = nil
        sleeper.continuation.resume()
    }

    private func run() async {
        while !Task.isCancelled {
            let now = MonotonicClock.uptimeSeconds()
            if !isPaused {
                let due = plan.takeDue(now: now)
                if !due.isEmpty { await collect(due) }
            }
            let wait = isPaused ? 3600 : (plan.timeUntilNext(now: MonotonicClock.uptimeSeconds()) ?? 3600)
            await sleep(seconds: max(0.05, wait))
        }
    }

    /// Sleeps until the deadline or until `poke()` is called, whichever comes first.
    private func sleep(seconds: Double) async {
        let token = UUID()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sleeper = (token, continuation)
            let tolerance = Duration.milliseconds(Int(min(250, seconds * 100)))
            sleepTimer = Task(priority: .utility) { [weak self] in
                do { try await Task.sleep(for: .seconds(seconds), tolerance: tolerance) } catch { return }
                await self?.wake(token: token)
            }
        }
    }

    private func collect(_ domains: [MetricDomain]) async {
        let instant = SampleInstant.now()
        let baseline = needsBaseline
        needsBaseline = false

        var fast: [any MetricCollector] = []
        for domain in domains {
            guard let collector = collectors[domain] else { continue }
            if collector.isSlow {
                guard !slowInFlight.contains(domain) else { continue }
                slowInFlight.insert(domain)
                Task(priority: .utility) { [weak self] in
                    let sample = await collector.collect(at: instant)
                    await self?.finishSlow(domain, sample: sample, instant: instant)
                }
            } else {
                fast.append(collector)
            }
        }
        guard !fast.isEmpty else { return }

        let started = clock.now
        let timed = await withTaskGroup(of: (DomainSample?, MetricDomain, Duration).self) { group in
            for collector in fast {
                group.addTask {
                    let clock = ContinuousClock()
                    let start = clock.now
                    let sample = await collector.collect(at: instant)
                    return (sample, collector.domain, clock.now - start)
                }
            }
            var results: [(DomainSample?, MetricDomain, Duration)] = []
            for await result in group { results.append(result) }
            return results
        }
        let samples = timed.compactMap(\.0)
        let elapsed = clock.now - started
        lastTickDuration = elapsed
        if elapsed > .milliseconds(250), let slowest = timed.max(by: { $0.2 < $1.2 }) {
            DeckLog.sampling.notice("Slow tick: \(fast.count, privacy: .public) collectors took \(Self.milliseconds(elapsed), privacy: .public) ms; slowest \(slowest.1.rawValue, privacy: .public) \(Self.milliseconds(slowest.2), privacy: .public) ms")
        }
        publish(SampleBatch(instant: instant, samples: samples, isBaseline: baseline))
    }

    private func finishSlow(_ domain: MetricDomain, sample: DomainSample?, instant: SampleInstant) {
        slowInFlight.remove(domain)
        guard let sample, !isPaused else { return }
        publish(SampleBatch(instant: instant, samples: [sample], isBaseline: false))
    }

    private func publish(_ batch: SampleBatch) {
        guard !batch.samples.isEmpty else { return }
        for continuation in continuations.values { continuation.yield(batch) }
    }
}
