import Foundation
import Testing
@testable import StatDeckCore

@Suite("Disk space semantics")
struct DiskSemanticsTests {
    private let gb: UInt64 = 1_000_000_000

    @Test func purgeableIsTheSurplusOfImportantUsageOverFree() {
        let v = CoreFixtures.volume(total: 1_000 * gb, free: 200 * gb, important: 260 * gb)
        #expect(v.purgeable == 60 * gb)
        // The three figures stay distinct: free is not replaced by the Finder-style figure.
        #expect(v.free == 200 * gb)
        #expect(v.availableForImportantUsage == 260 * gb)
        #expect(v.free + v.purgeable! == v.availableForImportantUsage!)
    }

    @Test(arguments: [nil, 0, 150, 200] as [UInt64?])
    func purgeableIsNilUnlessImportantExceedsFree(importantGB: UInt64?) {
        let v = CoreFixtures.volume(total: 1_000 * gb, free: 200 * gb, important: importantGB.map { $0 * gb })
        #expect(v.purgeable == nil)
    }

    @Test func usedIsComputedFromFreeNotFromImportantUsage() {
        let v = CoreFixtures.volume(total: 1_000 * gb, free: 250 * gb, important: 400 * gb)
        #expect(v.used == 750 * gb)
        #expect(abs(v.usedFraction - 0.75) < 1e-12)
        #expect(abs(v.freeFraction - 0.25) < 1e-12)
        #expect(abs(v.usedFraction + v.freeFraction - 1) < 1e-12)
    }

    @Test func freeLargerThanTotalNeverUnderflows() {
        let v = CoreFixtures.volume(total: 100, free: 150, important: nil)
        #expect(v.used == 0)
        #expect(v.usedFraction == 0)
    }

    @Test func zeroSizedVolumeHasZeroFractions() {
        let v = CoreFixtures.volume(total: 0, free: 0, important: nil)
        #expect(v.usedFraction == 0)
        #expect(v.freeFraction == 0)
    }

    @Test func snapshotSumsDeviceThroughput() {
        let devices = [
            DiskDeviceActivity(bsdName: "disk0", model: "APPLE SSD", isInternal: true, readBytesPerSecond: 1_000,
                               writeBytesPerSecond: 500, readOpsPerSecond: 1, writeOpsPerSecond: 1, totalBytesRead: 0,
                               totalBytesWritten: 0),
            DiskDeviceActivity(bsdName: "disk4", model: nil, isInternal: false, readBytesPerSecond: 250,
                               writeBytesPerSecond: 0, readOpsPerSecond: 0, writeOpsPerSecond: 0, totalBytesRead: 0,
                               totalBytesWritten: 0),
        ]
        let snapshot = DiskSnapshot(volumes: [], devices: devices)
        #expect(snapshot.readBytesPerSecond == 1_250)
        #expect(snapshot.writeBytesPerSecond == 500)
        #expect(DiskSnapshot(volumes: [], devices: []).readBytesPerSecond == 0)
    }

    @Test func volumeKindsSortInternalFirstAndSystemLast() {
        let kinds: [VolumeKind] = [.system, .network, .externalDisk, .virtual, .internalDisk, .diskImage, .removable]
        let sorted = kinds.sorted { $0.sortOrder < $1.sortOrder }
        #expect(sorted == [.internalDisk, .externalDisk, .removable, .network, .diskImage, .virtual, .system])
    }

    @Test func diskFreeRuleUsesFreeBytesNotImportantUsage() {
        var context = RuleContext()
        context.disks = DiskSnapshot(volumes: [CoreFixtures.volume(id: "root", total: 1_000 * gb, free: 100 * gb,
                                                                   important: 300 * gb)], devices: [])
        #expect(context.value(for: .diskFreeBytes(volumeID: "root"), now: Date()) == .number(100))
        #expect(context.value(for: .diskFreePercent(volumeID: "root"), now: Date()) == .number(10))
        #expect(context.value(for: .diskFreePercent(volumeID: "missing"), now: Date()) == .unavailable)
    }
}
