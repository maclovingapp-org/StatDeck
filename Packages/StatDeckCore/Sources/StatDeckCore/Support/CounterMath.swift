import Foundation

/// Width of a hardware or kernel counter, used to tell a wrap-around from a reset.
public enum CounterWidth: Sendable {
    case bits32
    case bits64

    var maxValue: UInt64 {
        switch self {
        case .bits32: UInt64(UInt32.max)
        case .bits64: UInt64.max
        }
    }
}

public enum CounterMath {
    /// Difference between two readings of a monotonically increasing counter.
    ///
    /// - Returns `nil` when the counter went backwards for a reason other than a plausible
    ///   wrap (interface re-created, process restarted, driver reset). Callers treat `nil`
    ///   as "re-baseline and skip this sample" so a reset never produces a false spike.
    public static func delta(previous: UInt64, current: UInt64, width: CounterWidth = .bits64) -> UInt64? {
        if current >= previous { return current - previous }
        switch width {
        case .bits64:
            return nil
        case .bits32:
            // A genuine wrap happens only when the previous value was near the top of the range.
            let threshold = width.maxValue / 4 * 3
            guard previous >= threshold else { return nil }
            return (width.maxValue - previous) + current + 1
        }
    }

    /// Per-second rate. Returns nil for non-positive or implausibly short intervals.
    public static func rate(delta: Double, elapsed: Double, minimumElapsed: Double = 0.05) -> Double? {
        guard elapsed >= minimumElapsed, delta.isFinite, delta >= 0 else { return nil }
        return delta / elapsed
    }
}

/// Tracks cumulative counters per key and returns per-second rates.
///
/// A gap longer than `maximumGap` (sleep, suspended process, long stall) re-baselines the
/// key instead of averaging a burst over the gap.
public struct RateTracker<Key: Hashable & Sendable>: Sendable {
    private struct Entry: Sendable { var value: UInt64; var time: Double }
    private var entries: [Key: Entry] = [:]
    public var maximumGap: Double
    public var width: CounterWidth

    public init(maximumGap: Double = 30, width: CounterWidth = .bits64) {
        self.maximumGap = maximumGap
        self.width = width
    }

    /// - Parameters:
    ///   - time: monotonic seconds (must not advance during sleep, see `MonotonicClock`).
    public mutating func rate(for key: Key, value: UInt64, at time: Double) -> Double? {
        defer { entries[key] = Entry(value: value, time: time) }
        guard let previous = entries[key] else { return nil }
        let elapsed = time - previous.time
        guard elapsed > 0, elapsed <= maximumGap else { return nil }
        guard let delta = CounterMath.delta(previous: previous.value, current: value, width: width) else { return nil }
        return CounterMath.rate(delta: Double(delta), elapsed: elapsed)
    }

    public mutating func removeAll() { entries.removeAll(keepingCapacity: true) }

    /// Drops keys that were not seen in the latest pass (exited processes, removed interfaces).
    public mutating func retain(only keys: Set<Key>) {
        entries = entries.filter { keys.contains($0.key) }
    }

    public var count: Int { entries.count }
}

/// Monotonic time sources. `uptime` excludes sleep so rates never span a sleep period;
/// `continuous` includes sleep and is used for uptime display and gap detection.
public enum MonotonicClock {
    public static func uptimeSeconds() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }

    public static func continuousSeconds() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }
}

/// The time stamp every collector receives for a tick.
public struct SampleInstant: Sendable, Hashable {
    /// Monotonic seconds excluding sleep. Use for rates.
    public var monotonic: Double
    /// Wall-clock time. Use for history and display only.
    public var wall: Date

    public init(monotonic: Double, wall: Date) {
        self.monotonic = monotonic
        self.wall = wall
    }

    public static func now() -> SampleInstant {
        SampleInstant(monotonic: MonotonicClock.uptimeSeconds(), wall: Date())
    }
}
