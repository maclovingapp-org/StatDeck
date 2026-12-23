import Foundation
import Testing
@testable import StatDeckCore

@Suite("Downsampler")
struct DownsamplerTests {
    /// A smooth wave with a single sharp spike and a single dip.
    private func series(count: Int, spikeAt: Int = 437, dipAt: Int = 811) -> [ChartPoint] {
        (0..<count).map { i in
            let base = 50 + 10 * sin(Double(i) / 30)
            let value = i == spikeAt ? 400 : (i == dipAt ? -80 : base)
            return ChartPoint(time: 1_800_000_000 + Double(i) * 2, value: value)
        }
    }

    @Test func chartPointEnvelopeDefaultsToValue() {
        let p = ChartPoint(time: 1, value: 5)
        #expect(p.minimum == 5 && p.maximum == 5)
        let q = ChartPoint(time: 1, value: 5, minimum: 2, maximum: 9)
        #expect(q.minimum == 2 && q.maximum == 9)
    }

    // MARK: bucketed

    @Test func bucketedBoundsCountAndKeepsEnvelope() {
        let points = series(count: 1_000)
        let reduced = Downsampler.bucketed(points, bucketCount: 50)
        #expect(reduced.count <= 50)
        #expect(reduced.count >= 45)
        #expect(reduced.map(\.maximum).max() == 400)
        #expect(reduced.map(\.minimum).min() == -80)
        for p in reduced {
            #expect(p.minimum <= p.value && p.value <= p.maximum)
        }
        #expect(reduced.map(\.time) == reduced.map(\.time).sorted())
    }

    @Test func bucketedPreservesAnExistingEnvelope() {
        let points = (0..<100).map { ChartPoint(time: Double($0), value: 10, minimum: 5 - Double($0 % 3), maximum: 15 + Double($0 % 7)) }
        let reduced = Downsampler.bucketed(points, bucketCount: 10)
        #expect(reduced.map(\.minimum).min() == 3)
        #expect(reduced.map(\.maximum).max() == 21)
    }

    @Test func bucketedLeavesSmallInputsAlone() {
        let points = series(count: 20)
        #expect(Downsampler.bucketed(points, bucketCount: 20) == points)
        #expect(Downsampler.bucketed(points, bucketCount: 0) == points)
        #expect(Downsampler.bucketed([], bucketCount: 10).isEmpty)
    }

    @Test func bucketedSkipsNonFiniteValues() {
        var points = series(count: 200)
        points[10].value = .nan
        points[20].value = .infinity
        let reduced = Downsampler.bucketed(points, bucketCount: 10)
        #expect(reduced.allSatisfy { $0.value.isFinite && $0.minimum.isFinite && $0.maximum.isFinite })
    }

    @Test func bucketedWithZeroSpanReturnsTheLatestPoint() {
        let points = (0..<10).map { ChartPoint(time: 5, value: Double($0)) }
        #expect(Downsampler.bucketed(points, bucketCount: 3) == [points.last!])
    }

    @Test func bucketedHonoursAnExplicitRange() {
        let points = (0..<100).map { ChartPoint(time: Double($0), value: Double($0)) }
        // A 0...1000 range puts every point in the first of 10 buckets.
        let reduced = Downsampler.bucketed(points, bucketCount: 10, range: 0...1_000)
        #expect(reduced.count == 1)
        #expect(reduced[0].minimum == 0 && reduced[0].maximum == 99)
        #expect(reduced[0].value == 49.5)
    }

    // MARK: segments

    @Test func segmentsSplitOnGapsOnly() {
        let times: [Double] = [0, 2, 4, 6, 100, 102, 104, 1_000]
        let points = times.map { ChartPoint(time: $0, value: 1) }
        let segments = Downsampler.segments(points, maximumGap: 12)
        #expect(segments.map { $0.points.map(\.time) } == [[0, 2, 4, 6], [100, 102, 104], [1_000]])
        #expect(segments.flatMap(\.points) == points)
    }

    @Test func gapEqualToMaximumDoesNotSplit() {
        let points = [ChartPoint(time: 0, value: 1), ChartPoint(time: 12, value: 1)]
        #expect(Downsampler.segments(points, maximumGap: 12).count == 1)
        #expect(Downsampler.segments(points, maximumGap: 11.9).count == 2)
        #expect(Downsampler.segments([], maximumGap: 12).isEmpty)
    }

    // MARK: LTTB

    @Test func lttbKeepsEndpointsAndThresholdCount() {
        let points = series(count: 1_000)
        let reduced = Downsampler.lttb(points, threshold: 100)
        #expect(reduced.count == 100)
        #expect(reduced.first == points.first)
        #expect(reduced.last == points.last)
        #expect(reduced.map(\.time) == reduced.map(\.time).sorted())
        #expect(Set(reduced).isSubset(of: Set(points)))
    }

    @Test func lttbKeepsVisuallyImportantExtremes() {
        let points = series(count: 1_000)
        let reduced = Downsampler.lttb(points, threshold: 60)
        #expect(reduced.contains { $0.value == 400 })
        #expect(reduced.contains { $0.value == -80 })
    }

    @Test func lttbLeavesSmallInputsAndTinyThresholdsAlone() {
        let points = series(count: 50)
        #expect(Downsampler.lttb(points, threshold: 50) == points)
        #expect(Downsampler.lttb(points, threshold: 2) == points)
        #expect(Downsampler.lttb([], threshold: 10).isEmpty)
        #expect(Downsampler.lttb(points, threshold: 3).count == 3)
    }
}
