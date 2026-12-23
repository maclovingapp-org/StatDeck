import Foundation

/// A point on a time-series chart. `min`/`max` carry the envelope of an aggregated bucket so
/// peaks survive downsampling.
public struct ChartPoint: Sendable, Hashable {
    public var time: Double        // seconds since 1970
    public var value: Double
    public var minimum: Double
    public var maximum: Double

    public init(time: Double, value: Double, minimum: Double? = nil, maximum: Double? = nil) {
        self.time = time
        self.value = value
        self.minimum = minimum ?? value
        self.maximum = maximum ?? value
    }
}

/// A contiguous run of points. Charts draw each segment separately so sleep periods and
/// collector outages appear as honest gaps instead of interpolated lines.
public struct ChartSegment: Sendable, Hashable {
    public var points: [ChartPoint]
    public init(points: [ChartPoint]) { self.points = points }
}

public enum Downsampler {
    /// Reduces `points` to at most `bucketCount` points by averaging into equal-width time
    /// buckets while keeping each bucket's min/max envelope.
    public static func bucketed(_ points: [ChartPoint], bucketCount: Int, range: ClosedRange<Double>? = nil) -> [ChartPoint] {
        guard bucketCount > 0, points.count > bucketCount else { return points }
        let lower = range?.lowerBound ?? points.first!.time
        let upper = range?.upperBound ?? points.last!.time
        let span = upper - lower
        guard span > 0 else { return [points.last!] }
        let width = span / Double(bucketCount)

        var result: [ChartPoint] = []
        result.reserveCapacity(bucketCount)
        var bucketIndex = -1
        var sum = 0.0, n = 0.0, lo = Double.infinity, hi = -Double.infinity, timeSum = 0.0

        func flush() {
            guard n > 0 else { return }
            result.append(ChartPoint(time: timeSum / n, value: sum / n, minimum: lo, maximum: hi))
        }

        for p in points where p.value.isFinite {
            let index = min(bucketCount - 1, max(0, Int((p.time - lower) / width)))
            if index != bucketIndex {
                flush()
                bucketIndex = index
                sum = 0; n = 0; lo = .infinity; hi = -.infinity; timeSum = 0
            }
            sum += p.value; n += 1; timeSum += p.time
            lo = Swift.min(lo, p.minimum); hi = Swift.max(hi, p.maximum)
        }
        flush()
        return result
    }

    /// Splits points wherever consecutive samples are further apart than `maximumGap`.
    public static func segments(_ points: [ChartPoint], maximumGap: Double) -> [ChartSegment] {
        guard !points.isEmpty else { return [] }
        var segments: [ChartSegment] = []
        var current: [ChartPoint] = [points[0]]
        for p in points.dropFirst() {
            if p.time - current.last!.time > maximumGap {
                segments.append(ChartSegment(points: current))
                current = [p]
            } else {
                current.append(p)
            }
        }
        segments.append(ChartSegment(points: current))
        return segments
    }

    /// Largest-Triangle-Three-Buckets: visually faithful reduction for line charts.
    public static func lttb(_ points: [ChartPoint], threshold: Int) -> [ChartPoint] {
        guard threshold >= 3, points.count > threshold else { return points }
        var sampled: [ChartPoint] = [points[0]]
        sampled.reserveCapacity(threshold)
        let every = Double(points.count - 2) / Double(threshold - 2)
        var a = 0
        for i in 0..<(threshold - 2) {
            let avgStart = Int(Double(i + 1) * every) + 1
            let avgEnd = min(Int(Double(i + 2) * every) + 1, points.count)
            var avgX = 0.0, avgY = 0.0
            let avgLength = Double(max(1, avgEnd - avgStart))
            for j in avgStart..<max(avgStart, avgEnd) { avgX += points[j].time; avgY += points[j].value }
            avgX /= avgLength; avgY /= avgLength

            let rangeStart = Int(Double(i) * every) + 1
            let rangeEnd = Int(Double(i + 1) * every) + 1
            let pa = points[a]
            var maxArea = -1.0
            var next = rangeStart
            for j in rangeStart..<min(rangeEnd, points.count) {
                let area = abs((pa.time - avgX) * (points[j].value - pa.value) - (pa.time - points[j].time) * (avgY - pa.value))
                if area > maxArea { maxArea = area; next = j }
            }
            sampled.append(points[next])
            a = next
        }
        sampled.append(points[points.count - 1])
        return sampled
    }
}
