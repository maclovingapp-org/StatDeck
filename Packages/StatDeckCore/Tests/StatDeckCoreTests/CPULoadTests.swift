import Foundation
import Testing
@testable import StatDeckCore

/// Tick order in every array: [user, system, idle, nice].
@Suite("CPU load math")
struct CPULoadTests {
    @Test func coreLoadFromTickDeltas() throws {
        let loads = CPULoadMath.coreLoads(previous: [[100, 50, 850, 0]], current: [[200, 100, 1_650, 50]],
                                          clusterForCore: [0: 1])
        let core = try #require(loads.first)
        #expect(loads.count == 1)
        #expect(core.id == 0)
        #expect(core.clusterID == 1)
        #expect(abs(core.user - 0.10) < 1e-12)
        #expect(abs(core.system - 0.05) < 1e-12)
        #expect(abs(core.nice - 0.05) < 1e-12)
        #expect(abs(core.total - 0.20) < 1e-12)
    }

    @Test func thirtyTwoBitTickWrapIsCountedNotDropped() throws {
        let nearTop = UInt32.max - 9
        let loads = CPULoadMath.coreLoads(previous: [[nearTop, 0, 0, 0]], current: [[90, 0, 100, 0]], clusterForCore: [:])
        let core = try #require(loads.first)
        // user delta = 10 to top + 1 wrap + 90 = 100 of 200 total ticks.
        #expect(abs(core.user - 0.5) < 1e-12)
    }

    @Test func implausibleBackwardsTicksSkipTheCore() {
        let loads = CPULoadMath.coreLoads(previous: [[5_000, 0, 0, 0], [0, 0, 0, 0]],
                                          current: [[10, 0, 0, 0], [10, 10, 80, 0]], clusterForCore: [:])
        #expect(loads.map(\.id) == [1])
    }

    @Test func zeroDeltaCoreReportsIdleInsteadOfDividingByZero() throws {
        let loads = CPULoadMath.coreLoads(previous: [[10, 10, 10, 10]], current: [[10, 10, 10, 10]], clusterForCore: [0: 2])
        let core = try #require(loads.first)
        #expect(core.user == 0 && core.system == 0 && core.nice == 0)
        #expect(core.total == 0)
        #expect(core.clusterID == 2)
        #expect(!core.user.isNaN)
    }

    @Test func malformedTickArraysAreIgnored() {
        let loads = CPULoadMath.coreLoads(previous: [[1, 2, 3], [0, 0, 0, 0]], current: [[2, 3, 4], [1, 1, 2, 0]],
                                          clusterForCore: [:])
        #expect(loads.map(\.id) == [1])
    }

    @Test func mismatchedCoreCountsUseTheCommonPrefix() {
        let loads = CPULoadMath.coreLoads(previous: [[0, 0, 0, 0]], current: [[1, 0, 1, 0], [5, 5, 5, 5]], clusterForCore: [:])
        #expect(loads.count == 1)
    }

    @Test func unknownCoresDefaultToClusterZero() {
        let loads = CPULoadMath.coreLoads(previous: [[0, 0, 0, 0], [0, 0, 0, 0]], current: [[1, 0, 1, 0], [1, 0, 1, 0]],
                                          clusterForCore: [0: 1])
        #expect(loads.map(\.clusterID) == [1, 0])
    }

    @Test func aggregateAveragesCores() {
        let loads = [CoreLoad(id: 0, clusterID: 0, user: 0.5, system: 0.1, nice: 0),
                     CoreLoad(id: 1, clusterID: 0, user: 0.1, system: 0.1, nice: 0.2)]
        let a = CPULoadMath.aggregate(loads)
        #expect(abs(a.user - 0.3) < 1e-12)
        #expect(abs(a.system - 0.1) < 1e-12)
        #expect(abs(a.nice - 0.1) < 1e-12)
        #expect(abs(a.idle - 0.5) < 1e-12)
    }

    @Test func aggregateOfNothingIsFullyIdle() {
        let a = CPULoadMath.aggregate([])
        #expect(a.user == 0 && a.system == 0 && a.nice == 0 && a.idle == 1)
    }

    @Test func totalsAreClampedToUnitRange() {
        #expect(CoreLoad(id: 0, clusterID: 0, user: 0.8, system: 0.4, nice: 0.1).total == 1)
        #expect(CoreLoad(id: 0, clusterID: 0, user: -0.2, system: 0, nice: 0).total == 0)
        let snapshot = CPUSnapshot(user: 0.9, system: 0.3, nice: 0, idle: 0, cores: [], clusters: [], loadAverage: [],
                                   uptime: 0, logicalCoreCount: 1)
        #expect(snapshot.total == 1)
        #expect(CPULoadMath.aggregate([CoreLoad(id: 0, clusterID: 0, user: 0.9, system: 0.3, nice: 0)]).idle == 0)
    }

    // MARK: Clusters

    /// Mirrors how the collector groups per-core loads into clusters: average of member totals.
    private func clusterUsage(_ loads: [CoreLoad], cluster: CoreCluster) -> Double {
        let members = loads.filter { $0.clusterID == cluster.id }
        return members.isEmpty ? 0 : members.reduce(0) { $0 + $1.total } / Double(members.count)
    }

    @Test func coresGroupIntoTheirClusters() {
        let topology = CPUTopology(
            clusters: [CoreCluster(id: 0, name: "Performance", kind: .performance, coreIDs: [2, 3]),
                       CoreCluster(id: 1, name: "Efficiency", kind: .efficiency, coreIDs: [0, 1])],
            clusterForCore: [0: 1, 1: 1, 2: 0, 3: 0], letterForCluster: [0: "P", 1: "E"],
            logicalCoreCount: 4, brandString: "Test chip")
        // E cores idle, P cores at 50 % and 100 %.
        let previous: [[UInt32]] = Array(repeating: [0, 0, 0, 0], count: 4)
        let current: [[UInt32]] = [[0, 0, 100, 0], [0, 0, 100, 0], [50, 0, 50, 0], [100, 0, 0, 0]]
        let loads = CPULoadMath.coreLoads(previous: previous, current: current, clusterForCore: topology.clusterForCore)
        #expect(loads.count == 4)
        let performance = topology.clusters[0], efficiency = topology.clusters[1]
        #expect(abs(clusterUsage(loads, cluster: performance) - 0.75) < 1e-12)
        #expect(clusterUsage(loads, cluster: efficiency) == 0)
        // Every logical core belongs to exactly one cluster.
        #expect(Set(topology.clusters.flatMap(\.coreIDs)) == Set(0..<topology.logicalCoreCount))
        #expect(topology.clusters.flatMap(\.coreIDs).count == topology.logicalCoreCount)
    }

    @Test func clusterKindsRoundTripThroughCodable() throws {
        let clusters = [CoreCluster(id: 0, name: "Super", kind: .highest, coreIDs: [4, 5]),
                        CoreCluster(id: 1, name: "Performance", kind: .performance, coreIDs: [2, 3]),
                        CoreCluster(id: 2, name: "Efficiency", kind: .efficiency, coreIDs: [0, 1]),
                        CoreCluster(id: 0, name: "Cores", kind: .uniform, coreIDs: [0])]
        let decoded = try JSONDecoder().decode([CoreCluster].self, from: JSONEncoder().encode(clusters))
        #expect(decoded == clusters)
        #expect(CoreCluster.Kind(rawValue: "efficiency") == .efficiency)
        #expect(CoreCluster.Kind(rawValue: "turbo") == nil)
    }
}
