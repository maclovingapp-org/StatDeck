import Foundation
import Testing
@testable import StatDeckCore

/// A deterministic collector that counts calls and baseline resets.
private actor FakeCollector: MetricCollector {
    nonisolated let domain: MetricDomain
    private(set) var collectCount = 0
    private(set) var resetCount = 0
    init(domain: MetricDomain) { self.domain = domain }
    func resetBaseline() { resetCount += 1 }
    func collect(at instant: SampleInstant) async -> DomainSample? {
        collectCount += 1
        return .memory(MemorySnapshot(physical: 1, app: 0, wired: 0, compressed: 0, compressedOriginal: 0, cachedFiles: 0, free: 1,
                                      active: 0, inactive: 0, speculative: 0, purgeable: 0, pressure: .normal, pressureLevel: 0,
                                      swapUsed: 0, swapTotal: 0, pageInsPerSecond: 0, pageOutsPerSecond: 0, swapInsPerSecond: 0,
                                      swapOutsPerSecond: 0, compressionsPerSecond: 0, decompressionsPerSecond: 0))
    }
}

@Suite(.serialized) struct SamplingCoordinatorTests {
    private func schedules() -> [MetricDomain: DomainSchedule] {
        var result: [MetricDomain: DomainSchedule] = [:]
        for domain in MetricDomain.allCases { result[domain] = DomainSchedule(enabled: domain == .memory, backgroundInterval: 1, visibleInterval: 1) }
        return result
    }

    @Test func publishesBaselineThenRegularBatches() async throws {
        let coordinator = SamplingCoordinator(schedules: schedules())
        let collector = FakeCollector(domain: .memory)
        await coordinator.register(collector)
        let stream = await coordinator.subscribe(bufferingNewest: 8)
        await coordinator.start()
        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        let second = await iterator.next()
        await coordinator.stop()
        #expect(first?.isBaseline == true)
        #expect(second?.isBaseline == false)
        #expect(await collector.collectCount >= 2)
    }

    @Test func sleepStopsCollectionAndWakeRebaselines() async throws {
        let coordinator = SamplingCoordinator(schedules: schedules())
        let collector = FakeCollector(domain: .memory)
        await coordinator.register(collector)
        let stream = await coordinator.subscribe(bufferingNewest: 16)
        await coordinator.start()
        var iterator = stream.makeAsyncIterator()
        _ = await iterator.next()

        await coordinator.systemWillSleep()
        try await Task.sleep(for: .milliseconds(200))
        let countAtSleep = await collector.collectCount
        try await Task.sleep(for: .milliseconds(2200))
        #expect(await collector.collectCount == countAtSleep, "nothing is collected while asleep")

        await coordinator.systemDidWake()
        var sawBaseline = false
        for _ in 0..<3 {
            if let batch = await iterator.next(), batch.isBaseline { sawBaseline = true; break }
        }
        await coordinator.stop()
        #expect(sawBaseline, "the first batch after wake is marked as a baseline")
        #expect(await collector.resetCount >= 1, "collectors re-baseline after wake")
        #expect(await collector.collectCount > countAtSleep, "sampling resumes after wake")
    }

    @Test func pauseAndResume() async throws {
        let coordinator = SamplingCoordinator(schedules: schedules())
        let collector = FakeCollector(domain: .memory)
        await coordinator.register(collector)
        await coordinator.start()
        try await Task.sleep(for: .milliseconds(300))
        await coordinator.setPaused(true)
        #expect(await coordinator.paused)
        let paused = await collector.collectCount
        try await Task.sleep(for: .milliseconds(1500))
        #expect(await collector.collectCount == paused)
        await coordinator.setPaused(false)
        try await Task.sleep(for: .milliseconds(500))
        #expect(await collector.collectCount > paused)
        await coordinator.stop()
    }

    @Test func wakeDoesNotResumeAUserPause() async throws {
        let coordinator = SamplingCoordinator(schedules: schedules())
        let collector = FakeCollector(domain: .memory)
        await coordinator.register(collector)
        await coordinator.start()
        try await Task.sleep(for: .milliseconds(300))
        await coordinator.setPaused(true)
        await coordinator.systemWillSleep()
        await coordinator.systemDidWake()
        let paused = await collector.collectCount
        try await Task.sleep(for: .milliseconds(1500))
        #expect(await coordinator.paused)
        #expect(await collector.collectCount == paused, "still paused after wake")
        await coordinator.stop()
    }

    @Test func disabledDomainIsNeverCollected() async throws {
        var s = schedules()
        s[.memory]?.enabled = false
        let coordinator = SamplingCoordinator(schedules: s)
        let collector = FakeCollector(domain: .memory)
        await coordinator.register(collector)
        await coordinator.start()
        try await Task.sleep(for: .milliseconds(1200))
        await coordinator.stop()
        #expect(await collector.collectCount == 0)
    }
}

@Suite struct VisibleOnlyScheduleTests {
    @Test func visibleOnlyDomainsSampleOnlyWhileVisible() {
        var plan = SamplingPlan(schedules: [.processes: DomainSchedule(enabled: true, backgroundInterval: 3, visibleInterval: 2, visibleOnly: true)])
        #expect(plan.interval(for: .processes) == nil)
        plan.visible = [.processes]
        #expect(plan.interval(for: .processes) == 2)
    }

    @Test func processesAreVisibleOnlyByDefault() {
        #expect(DeckSettings.default.schedules[.processes]?.visibleOnly == true)
        #expect(DeckSettings.default.schedules[.cpu]?.visibleOnly == false)
    }
}
