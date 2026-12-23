import Foundation
import Observation
import StatDeckCore

/// The latest snapshot of every domain, observed by views. Observation tracks each stored
/// property separately, so a view that reads only `cpu` is not invalidated by network
/// updates. Updates arrive in batches at most once per coordinator tick.
@MainActor
@Observable
final class LiveData {
    var cpu: CPUSnapshot?
    var gpu: GPUSnapshot?
    var processes: ProcessSnapshot?
    var memory: MemorySnapshot?
    var disks: DiskSnapshot?
    var diskHealth: DiskHealthSnapshot?
    var network: NetworkSnapshot?
    var latency: LatencySnapshot?
    var publicIP: PublicIPSnapshot?
    var wifi: WiFiSnapshot?
    var sensors: SensorSnapshot?
    var power: PowerSnapshot?
    var accessories: AccessorySnapshot?
    var weather: WeatherSnapshot?

    /// When each domain last delivered a sample (for stale-state detection).
    /// Monotonically increasing tick counter; views that must follow every tick observe it.
    private(set) var tick: UInt64 = 0

    /// Session network totals (resettable), integrated from rates.
    private(set) var sessionIn: Double = 0
    private(set) var sessionOut: Double = 0
    private(set) var sessionStarted = Date()
    @ObservationIgnored private var lastNetworkTime: Date?

    func apply(_ batch: SampleBatch) {
        for sample in batch.samples {
            switch sample {
            case .cpu(let s): cpu = s
            case .gpu(let s): gpu = s
            case .processes(let s): processes = s
            case .memory(let s): memory = s
            case .disks(let s): disks = s
            case .diskHealth(let s): diskHealth = s
            case .network(let s):
                if let last = lastNetworkTime, !batch.isBaseline {
                    let elapsed = min(10, max(0, batch.instant.wall.timeIntervalSince(last)))
                    sessionIn += s.inBytesPerSecond * elapsed
                    sessionOut += s.outBytesPerSecond * elapsed
                }
                lastNetworkTime = batch.instant.wall
                network = s
            case .latency(let s): latency = s
            case .publicIP(let s): publicIP = s
            case .wifi(let s): wifi = s
            case .sensors(let s): sensors = s
            case .power(let s): power = s
            case .accessories(let s): accessories = s
            case .weather(let s): weather = s
            }
        }
        tick &+= 1
    }

    func resetSessionTotals() {
        sessionIn = 0
        sessionOut = 0
        sessionStarted = Date()
    }

    func clearAccessories() { accessories = nil }
    func clearPublicIP() { publicIP = nil }
}
