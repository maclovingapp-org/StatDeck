import Foundation
import Testing
@testable import StatDeckCore

@Suite("Counter math")
struct CounterMathTests {
    // MARK: delta

    @Test func deltaOfIncreasingCounter() {
        #expect(CounterMath.delta(previous: 100, current: 150) == 50)
        #expect(CounterMath.delta(previous: 7, current: 7) == 0)
        #expect(CounterMath.delta(previous: 0, current: UInt64.max) == UInt64.max)
    }

    @Test func sixtyFourBitCounterGoingBackwardsIsAReset() {
        // 64-bit counters never plausibly wrap; going backwards means the source was recreated.
        #expect(CounterMath.delta(previous: 1_000, current: 10) == nil)
        #expect(CounterMath.delta(previous: UInt64.max, current: 0) == nil)
    }

    @Test func thirtyTwoBitWrapNearTheTopIsCounted() {
        let previous = UInt64(UInt32.max) - 10
        // 10 steps to the top, one step to wrap to zero, 5 more.
        #expect(CounterMath.delta(previous: previous, current: 5, width: .bits32) == 16)
        #expect(CounterMath.delta(previous: UInt64(UInt32.max), current: 0, width: .bits32) == 1)
    }

    @Test func thirtyTwoBitBackwardsFarFromTheTopIsAReset() {
        #expect(CounterMath.delta(previous: 1_000, current: 10, width: .bits32) == nil)
        #expect(CounterMath.delta(previous: UInt64(UInt32.max) / 2, current: 0, width: .bits32) == nil)
    }

    @Test func thirtyTwoBitWrapThresholdIsThreeQuartersOfTheRange() {
        let threshold = UInt64(UInt32.max) / 4 * 3
        #expect(CounterMath.delta(previous: threshold, current: 0, width: .bits32) == UInt64(UInt32.max) - threshold + 1)
        #expect(CounterMath.delta(previous: threshold - 1, current: 0, width: .bits32) == nil)
    }

    // MARK: rate

    @Test func rateDividesByElapsedTime() {
        #expect(CounterMath.rate(delta: 100, elapsed: 2) == 50)
        #expect(CounterMath.rate(delta: 0, elapsed: 1) == 0)
        #expect(CounterMath.rate(delta: 100, elapsed: 0.05) == 2_000)
    }

    @Test(arguments: [
        (100.0, 0.01),            // implausibly short interval
        (100.0, 0.0),
        (100.0, -1.0),
        (-5.0, 1.0),              // negative delta
        (Double.nan, 1.0),
        (Double.infinity, 1.0),
    ])
    func rateRejectsImplausibleInputs(delta: Double, elapsed: Double) {
        #expect(CounterMath.rate(delta: delta, elapsed: elapsed) == nil)
    }

    @Test func rateHonoursCustomMinimumElapsed() {
        #expect(CounterMath.rate(delta: 10, elapsed: 0.5, minimumElapsed: 1) == nil)
        #expect(CounterMath.rate(delta: 10, elapsed: 1, minimumElapsed: 1) == 10)
    }

    // MARK: RateTracker

    @Test func firstSampleOnlyEstablishesABaseline() {
        var tracker = RateTracker<String>()
        #expect(tracker.rate(for: "en0", value: 1_000, at: 10) == nil)
        #expect(tracker.count == 1)
        #expect(tracker.rate(for: "en0", value: 3_000, at: 12) == 1_000)
    }

    @Test func keysAreTrackedIndependently() {
        var tracker = RateTracker<String>()
        _ = tracker.rate(for: "in", value: 0, at: 0)
        _ = tracker.rate(for: "out", value: 0, at: 0)
        #expect(tracker.rate(for: "in", value: 400, at: 2) == 200)
        #expect(tracker.rate(for: "out", value: 50, at: 2) == 25)
    }

    @Test func gapLongerThanMaximumRebaselinesWithoutASpike() {
        var tracker = RateTracker<String>(maximumGap: 30)
        _ = tracker.rate(for: "k", value: 0, at: 0)
        #expect(tracker.rate(for: "k", value: 100, at: 1) == 100)
        // The Mac slept: a huge burst accumulated over 1 hour must not be averaged into a rate.
        #expect(tracker.rate(for: "k", value: 50_000_000, at: 3_601) == nil)
        // The next sample measures only post-wake traffic.
        #expect(tracker.rate(for: "k", value: 50_000_200, at: 3_603) == 100)
    }

    @Test func gapExactlyAtMaximumIsStillMeasured() {
        var tracker = RateTracker<Int>(maximumGap: 30)
        _ = tracker.rate(for: 1, value: 0, at: 0)
        #expect(tracker.rate(for: 1, value: 300, at: 30) == 10)
    }

    @Test func nonAdvancingTimeYieldsNoRate() {
        var tracker = RateTracker<Int>()
        _ = tracker.rate(for: 1, value: 0, at: 5)
        #expect(tracker.rate(for: 1, value: 10, at: 5) == nil)
        #expect(tracker.rate(for: 1, value: 20, at: 4) == nil)
    }

    @Test func counterResetRebaselines() {
        var tracker = RateTracker<String>()
        _ = tracker.rate(for: "en5", value: 9_000_000, at: 0)
        // Interface re-created: counters restart near zero.
        #expect(tracker.rate(for: "en5", value: 100, at: 1) == nil)
        #expect(tracker.rate(for: "en5", value: 600, at: 2) == 500)
    }

    @Test func thirtyTwoBitTrackerHandlesWrap() {
        var tracker = RateTracker<String>(width: .bits32)
        _ = tracker.rate(for: "k", value: UInt64(UInt32.max) - 99, at: 0)
        #expect(tracker.rate(for: "k", value: 100, at: 2) == 100)
    }

    @Test func retainOnlyPrunesStaleKeys() {
        var tracker = RateTracker<String>()
        for key in ["a", "b", "c"] { _ = tracker.rate(for: key, value: 0, at: 0) }
        #expect(tracker.count == 3)
        tracker.retain(only: ["a", "c", "unknown"])
        #expect(tracker.count == 2)
        // A pruned key that comes back starts from a fresh baseline.
        #expect(tracker.rate(for: "b", value: 1_000, at: 1) == nil)
        #expect(tracker.rate(for: "a", value: 1_000, at: 1) == 1_000)
    }

    @Test func removeAllForgetsEveryBaseline() {
        var tracker = RateTracker<String>()
        _ = tracker.rate(for: "a", value: 0, at: 0)
        tracker.removeAll()
        #expect(tracker.count == 0)
        #expect(tracker.rate(for: "a", value: 10, at: 1) == nil)
    }

    // MARK: Clocks

    @Test func sampleInstantStoresBothClocks() {
        let wall = Date(timeIntervalSince1970: 1_800_000_000)
        let instant = SampleInstant(monotonic: 12.5, wall: wall)
        #expect(instant.monotonic == 12.5)
        #expect(instant.wall == wall)
    }

    @Test func monotonicClocksNeverGoBackwards() {
        let a = MonotonicClock.uptimeSeconds(), b = MonotonicClock.uptimeSeconds()
        #expect(b >= a)
        let c = MonotonicClock.continuousSeconds(), d = MonotonicClock.continuousSeconds()
        #expect(d >= c)
    }
}
