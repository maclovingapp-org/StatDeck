import Foundation

/// One domain's result for one tick. Collectors never return partially-fabricated values:
/// anything they cannot measure is carried as `Measured`/`Availability`.
public enum DomainSample: Sendable {
    case cpu(CPUSnapshot)
    case gpu(GPUSnapshot)
    case processes(ProcessSnapshot)
    case memory(MemorySnapshot)
    case disks(DiskSnapshot)
    case diskHealth(DiskHealthSnapshot)
    case network(NetworkSnapshot)
    case latency(LatencySnapshot)
    case publicIP(PublicIPSnapshot)
    case wifi(WiFiSnapshot?)
    case sensors(SensorSnapshot)
    case power(PowerSnapshot)
    case accessories(AccessorySnapshot)
    case weather(WeatherSnapshot)

    public var domain: MetricDomain {
        switch self {
        case .cpu: .cpu
        case .gpu: .gpu
        case .processes: .processes
        case .memory: .memory
        case .disks: .disks
        case .diskHealth: .diskHealth
        case .network: .network
        case .latency: .latency
        case .publicIP: .publicIP
        case .wifi: .wifi
        case .sensors: .sensors
        case .power: .power
        case .accessories: .accessories
        case .weather: .weather
        }
    }
}

/// A batch of samples produced by one coordinator tick (or one slow domain finishing).
public struct SampleBatch: Sendable {
    public var instant: SampleInstant
    public var samples: [DomainSample]
    /// True for the first batch after launch, resume, or wake; consumers should not treat
    /// differences against earlier data as changes.
    public var isBaseline: Bool

    public init(instant: SampleInstant, samples: [DomainSample], isBaseline: Bool) {
        self.instant = instant; self.samples = samples; self.isBaseline = isBaseline
    }
}

/// A metric provider owned by the sampling coordinator.
///
/// Implementations are actors so their mutable baselines are isolated. `collect` must be
/// cheap relative to the domain's interval and must not block on the network; slow
/// collectors declare `isSlow` so the coordinator runs them without delaying fast ones.
public protocol MetricCollector: Actor {
    nonisolated var domain: MetricDomain { get }
    /// Slow collectors (network I/O, SMART) are awaited out-of-band.
    nonisolated var isSlow: Bool { get }
    func collect(at instant: SampleInstant) async -> DomainSample?
    /// Forget counter baselines (after sleep/wake or resume) so the next sample re-baselines.
    func resetBaseline()
}

extension MetricCollector {
    public nonisolated var isSlow: Bool { false }
}
