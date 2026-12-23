import Foundation
import Testing
@testable import StatDeckCore

@Suite("Memory math")
struct MemoryMathTests {
    private let pageSize: UInt64 = 16_384
    private let physical: UInt64 = 16 << 30

    private func counters(internalPages: UInt64 = 1_000, purgeable: UInt64 = 100, external: UInt64 = 500, wired: UInt64 = 200,
                          compressor: UInt64 = 300, free: UInt64 = 50) -> VMCounters {
        VMCounters(free: free, active: 700, inactive: 400, wired: wired, speculative: 25, purgeable: purgeable,
                   externalPages: external, internalPages: internalPages, compressor: compressor, compressedLogical: 900,
                   throttled: 0, pageins: 0, pageouts: 0, swapins: 0, swapouts: 0, compressions: 0, decompressions: 0)
    }

    @Test func activityMonitorDefinitions() {
        let f = MemoryMath.figures(vm: counters(), pageSize: pageSize, physical: physical)
        #expect(f.app == 900 * pageSize)                  // internal − purgeable
        #expect(f.cachedFiles == 600 * pageSize)          // external + purgeable
        #expect(f.wired == 200 * pageSize)
        #expect(f.compressed == 300 * pageSize)
        #expect(f.compressedOriginal == 900 * pageSize)
        #expect(f.free == 50 * pageSize)
        #expect(f.purgeable == 100 * pageSize)
        #expect(f.speculative == 25 * pageSize)
        #expect(f.active == 700 * pageSize && f.inactive == 400 * pageSize)
    }

    @Test func usedIsAppPlusWiredPlusCompressed() {
        let f = MemoryMath.figures(vm: counters(), pageSize: pageSize, physical: physical)
        let snapshot = CoreFixtures.memory(physical: physical, app: f.app, wired: f.wired, compressed: f.compressed)
        #expect(snapshot.used == (900 + 200 + 300) * pageSize)
        #expect(snapshot.available == physical - snapshot.used)
        #expect(abs(snapshot.usedFraction - Double(snapshot.used) / Double(physical)) < 1e-12)
    }

    @Test func appNeverUnderflowsWhenPurgeableExceedsInternal() {
        let f = MemoryMath.figures(vm: counters(internalPages: 10, purgeable: 50), pageSize: pageSize, physical: physical)
        #expect(f.app == 0)
        #expect(f.cachedFiles == 550 * pageSize)
    }

    @Test func availableClampsAndZeroPhysicalIsSafe() {
        let over = CoreFixtures.memory(physical: 1_000, app: 900, wired: 200, compressed: 0)
        #expect(over.available == 0)
        let empty = CoreFixtures.memory(physical: 0, app: 0, wired: 0, compressed: 0)
        #expect(empty.usedFraction == 0)
    }

    @Test(arguments: [(0, MemoryPressure.normal), (1, .normal), (2, .warning), (3, .warning), (4, .critical), (5, .critical)])
    func kernelLevelMapping(level: Int, expected: MemoryPressure) {
        #expect(MemoryMath.pressure(kernelLevel: level) == expected)
    }

    private func figures(fractionUsed: Double) -> MemoryMath.Figures {
        let used = UInt64(Double(physical) * fractionUsed)
        return MemoryMath.Figures(app: used / 2, wired: used / 4, compressed: used - used / 2 - used / 4,
                                  compressedOriginal: 0, cachedFiles: 0, free: 0, active: 0, inactive: 0,
                                  speculative: 0, purgeable: 0)
    }

    /// The continuous indicator must stay inside the band of the kernel's own level, for
    /// any mix of load and swap, so a graph never contradicts the pressure label.
    @Test(arguments: [1, 2, 4])
    func pressureLevelStaysInsideTheKernelBand(kernelLevel: Int) {
        let band: ClosedRange<Double> = switch MemoryMath.pressure(kernelLevel: kernelLevel) {
        case .normal: 0...0.49
        case .warning: 0.5...0.8
        case .critical: 0.8...1.0
        }
        for used in stride(from: 0.0, through: 1.5, by: 0.1) {
            for swap in [0, physical / 2, physical, physical * 4] {
                let level = MemoryMath.pressureLevel(kernelLevel: kernelLevel, figures: figures(fractionUsed: used),
                                                     physical: physical, swapUsed: swap)
                #expect(band.contains(level), "level \(level) outside \(band) for used \(used) swap \(swap)")
            }
        }
    }

    @Test func pressureLevelRisesWithUnreclaimableMemory() {
        let low = MemoryMath.pressureLevel(kernelLevel: 1, figures: figures(fractionUsed: 0.2), physical: physical, swapUsed: 0)
        let high = MemoryMath.pressureLevel(kernelLevel: 1, figures: figures(fractionUsed: 0.9), physical: physical, swapUsed: 0)
        let swapping = MemoryMath.pressureLevel(kernelLevel: 1, figures: figures(fractionUsed: 0.9), physical: physical,
                                                swapUsed: physical)
        #expect(low < high)
        #expect(high < swapping)
        #expect(swapping < 0.5)
    }

    @Test func normalBandNeverReachesWarningEvenWhenFull() {
        let level = MemoryMath.pressureLevel(kernelLevel: 1, figures: figures(fractionUsed: 1), physical: physical,
                                             swapUsed: physical * 10)
        #expect(abs(level - 0.49) < 1e-12)
        let warningFloor = MemoryMath.pressureLevel(kernelLevel: 2, figures: figures(fractionUsed: 0), physical: physical, swapUsed: 0)
        #expect(warningFloor == 0.5)
    }

    @Test func zeroPhysicalMemoryGivesZeroLevel() {
        #expect(MemoryMath.pressureLevel(kernelLevel: 4, figures: figures(fractionUsed: 0.5), physical: 0, swapUsed: 0) == 0)
    }
}
