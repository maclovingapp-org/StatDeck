import Foundation
import IOKit
import IOKit.storage
import DiskArbitration

/// Mounted volumes (getmntinfo + URL resource values + Disk Arbitration descriptions) and
/// per-physical-disk throughput from IOBlockStorageDriver statistics.
public actor DiskCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .disks
    private var rates = RateTracker<String>(maximumGap: 60)
    private let session: DASession?
    private var descriptionCache: [String: DiskDescription] = [:]
    private var physicalDiskCache: [String: String] = [:]
    private var lastVolumeScan: Double = -1
    private var cachedVolumes: [VolumeInfo] = []
    private let volumeScanInterval: Double

    public init(volumeScanInterval: Double = 30) {
        self.session = DASessionCreate(kCFAllocatorDefault)
        self.volumeScanInterval = volumeScanInterval
    }

    public func resetBaseline() {
        rates.removeAll()
        lastVolumeScan = -1
    }

    /// Forces the next sample to rescan volumes (call on mount/unmount notifications).
    public func invalidateVolumes() {
        lastVolumeScan = -1
        descriptionCache.removeAll()
        physicalDiskCache.removeAll()
    }

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        let t = instant.monotonic
        if lastVolumeScan < 0 || t - lastVolumeScan >= volumeScanInterval {
            cachedVolumes = scanVolumes()
            lastVolumeScan = t
        }
        let devices = readDeviceActivity(at: t)
        return .disks(DiskSnapshot(volumes: cachedVolumes, devices: devices))
    }

    // MARK: Volumes

    struct DiskDescription: Sendable {
        var isInternal: Bool?
        var protocolName: String?
        var isEjectable: Bool
        var isRemovable: Bool
        var model: String?
        var wholeBSD: String?
        var isNetwork: Bool
    }

    /// Network and FUSE file systems may report any block count ("unlimited" is often all
    /// ones), so the product saturates instead of trapping.
    static func bytes(blocks: UInt64, blockSize: UInt64) -> UInt64 {
        let (product, overflow) = blocks.multipliedReportingOverflow(by: blockSize)
        return overflow ? .max : product
    }

    private func scanVolumes() -> [VolumeInfo] {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&mounts, MNT_NOWAIT)   // never blocks on unreachable network mounts
        guard count > 0, let mounts else { return [] }
        var volumes: [VolumeInfo] = []
        let ignoredTypes: Set<String> = ["devfs", "autofs", "nullfs", "fdesc", "lifs"]
        for i in 0..<Int(count) {
            var fs = mounts[i]
            let type = withUnsafeBytes(of: &fs.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let mountPoint = withUnsafeBytes(of: &fs.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let from = withUnsafeBytes(of: &fs.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard !ignoredTypes.contains(type) else { continue }
            let flags = UInt32(fs.f_flags)
            let isLocal = flags & UInt32(MNT_LOCAL) != 0
            let isReadOnly = flags & UInt32(MNT_RDONLY) != 0
            let isBrowsable = flags & UInt32(MNT_DONTBROWSE) == 0
            let isRoot = flags & UInt32(MNT_ROOTFS) != 0 || mountPoint == "/"
            let bsd = from.hasPrefix("/dev/") ? String(from.dropFirst(5)) : nil
            let blockSize = UInt64(fs.f_bsize)
            var total = Self.bytes(blocks: UInt64(fs.f_blocks), blockSize: blockSize)
            var free = Self.bytes(blocks: UInt64(fs.f_bavail), blockSize: blockSize)
            var important: UInt64?
            var name = (mountPoint as NSString).lastPathComponent
            var uuid: String?
            var encrypted: Bool?

            // macOS's own volumes (VM, Preboot, Update…) are listed as system volumes and never
            // shown; their statfs figures are enough, and the purgeable-space query is slow.
            let isSystemMount = mountPoint.hasPrefix("/System/Volumes/") || (!isBrowsable && !isRoot)
            if isLocal && !isSystemMount {
                // Local volumes answer resource queries quickly and give Finder-consistent figures.
                let url = URL(fileURLWithPath: mountPoint, isDirectory: true)
                let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                                 .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey,
                                                 .volumeUUIDStringKey, .volumeIsEncryptedKey]
                if let values = try? url.resourceValues(forKeys: keys) {
                    if let v = values.volumeTotalCapacity { total = UInt64(max(0, v)) }
                    if let v = values.volumeAvailableCapacity { free = UInt64(max(0, v)) }
                    if let v = values.volumeAvailableCapacityForImportantUsage, v > 0 { important = UInt64(v) }
                    if let v = values.volumeLocalizedName, !v.isEmpty { name = v }
                    uuid = values.volumeUUIDString
                    encrypted = values.volumeIsEncrypted
                }
            }
            if isRoot, name.isEmpty || name == "/" { name = String(localized: "Startup Disk") }

            let description = bsd.flatMap { self.describe(bsd: $0) }
            let isNetwork = !isLocal || ["smbfs", "nfs", "afpfs", "webdav", "ftp"].contains(type)
            let kind: VolumeKind
            if isNetwork { kind = .network }
            else if isSystemMount { kind = .system }
            else if description?.protocolName == "Disk Image" || description?.protocolName == "Virtual Interface" {
                kind = description?.protocolName == "Disk Image" ? .diskImage : .virtual
            } else if description?.isRemovable == true { kind = .removable }
            else if description?.isInternal == false { kind = .externalDisk }
            else if description == nil && !isLocal { kind = .network }
            else { kind = .internalDisk }

            let physical = bsd.flatMap { physicalWholeDisk(for: $0) }
            volumes.append(VolumeInfo(
                id: uuid ?? mountPoint, name: name, mountPoint: mountPoint, bsdName: bsd,
                wholeDiskBSDName: physical ?? description?.wholeBSD, fileSystem: type, kind: kind,
                connection: isNetwork ? type.uppercased() : description?.protocolName,
                total: total, free: min(free, total), availableForImportantUsage: important,
                isReadOnly: isReadOnly, isEncrypted: encrypted, isEjectable: description?.isEjectable ?? false,
                isRootVolume: isRoot, isBrowsable: isBrowsable))
        }
        return volumes.sorted { lhs, rhs in
            if lhs.isRootVolume != rhs.isRootVolume { return lhs.isRootVolume }
            if lhs.kind != rhs.kind { return lhs.kind.sortOrder < rhs.kind.sortOrder }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func describe(bsd: String) -> DiskDescription? {
        if let cached = descriptionCache[bsd] { return cached }
        guard let session, let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, bsd),
              let info = DADiskCopyDescription(disk) as? [String: Any] else { return nil }
        var whole: String?
        if let wholeDisk = DADiskCopyWholeDisk(disk), let name = DADiskGetBSDName(wholeDisk) {
            whole = String(cString: name)
        }
        let result = DiskDescription(
            isInternal: info[kDADiskDescriptionDeviceInternalKey as String] as? Bool,
            protocolName: info[kDADiskDescriptionDeviceProtocolKey as String] as? String,
            isEjectable: info[kDADiskDescriptionMediaEjectableKey as String] as? Bool ?? false,
            isRemovable: info[kDADiskDescriptionMediaRemovableKey as String] as? Bool ?? false,
            model: (info[kDADiskDescriptionDeviceModelKey as String] as? String)?.trimmingCharacters(in: .whitespaces),
            wholeBSD: whole,
            isNetwork: info[kDADiskDescriptionVolumeNetworkKey as String] as? Bool ?? false)
        descriptionCache[bsd] = result
        return result
    }

    /// Walks up the service plane from a (possibly APFS) volume to the physical whole disk
    /// whose IOBlockStorageDriver carries the I/O statistics.
    private func physicalWholeDisk(for bsd: String) -> String? {
        if let cached = physicalDiskCache[bsd] { return cached }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, bsd))
        guard service != 0 else { return nil }
        var current: io_registry_entry_t = service
        IOObjectRetain(current)
        IOObjectRelease(service)
        var lastWhole: String?
        for _ in 0..<32 {
            if IOObjectConformsTo(current, "IOMedia") != 0,
               (IORegistry.property("Whole", of: current) as? Bool) == true,
               let name = IORegistry.property("BSD Name", of: current) as? String {
                lastWhole = name
            }
            if IOObjectConformsTo(current, "IOBlockStorageDriver") != 0 { break }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
            IOObjectRelease(current)
            current = parent
        }
        IOObjectRelease(current)
        if let lastWhole { physicalDiskCache[bsd] = lastWhole }
        return lastWhole
    }

    // MARK: Activity

    private func readDeviceActivity(at t: Double) -> [DiskDeviceActivity] {
        var devices: [DiskDeviceActivity] = []
        var seen = Set<String>()
        IORegistry.forEachService(className: "IOBlockStorageDriver") { driver in
            guard let stats = IORegistry.property("Statistics", of: driver) as? [String: Any] else { return }
            // The driver's direct child IOMedia is the whole disk.
            var iterator: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(driver, kIOServicePlane, &iterator) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(iterator) }
            var bsd: String?
            while case let child = IOIteratorNext(iterator), child != 0 {
                if bsd == nil, let name = IORegistry.property("BSD Name", of: child) as? String { bsd = name }
                IOObjectRelease(child)
            }
            guard let bsd, !seen.contains(bsd) else { return }
            seen.insert(bsd)

            let bytesRead = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            let bytesWritten = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            let opsRead = (stats["Operations (Read)"] as? NSNumber)?.uint64Value ?? 0
            let opsWritten = (stats["Operations (Write)"] as? NSNumber)?.uint64Value ?? 0
            let description = describe(bsd: bsd)
            devices.append(DiskDeviceActivity(
                bsdName: bsd, model: description?.model, isInternal: description?.isInternal ?? true,
                readBytesPerSecond: rates.rate(for: "\(bsd).rb", value: bytesRead, at: t) ?? 0,
                writeBytesPerSecond: rates.rate(for: "\(bsd).wb", value: bytesWritten, at: t) ?? 0,
                readOpsPerSecond: rates.rate(for: "\(bsd).ro", value: opsRead, at: t) ?? 0,
                writeOpsPerSecond: rates.rate(for: "\(bsd).wo", value: opsWritten, at: t) ?? 0,
                totalBytesRead: bytesRead, totalBytesWritten: bytesWritten))
        }
        let keys = Set(seen.flatMap { ["\($0).rb", "\($0).wb", "\($0).ro", "\($0).wo"] })
        rates.retain(only: keys)
        return devices.sorted { ($0.isInternal ? 0 : 1, $0.bsdName) < ($1.isInternal ? 0 : 1, $1.bsdName) }
    }
}

extension VolumeKind {
    var sortOrder: Int {
        switch self {
        case .internalDisk: 0
        case .externalDisk: 1
        case .removable: 2
        case .network: 3
        case .diskImage: 4
        case .virtual: 5
        case .system: 6
        }
    }
}

/// NVMe SMART health for drives that publish the log page through the public plug-in.
public actor DiskHealthCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .diskHealth
    public nonisolated var isSlow: Bool { true }

    public init() {}
    public func resetBaseline() {}

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        var disks: [DiskHealth] = []
        let matching = [kIOPropertyMatchKey: ["NVMe SMART Capable": true]] as CFDictionary
        IORegistry.forEachService(matching: matching) { service in
            var raw = SDNVMeHealthBox()
            guard raw.read(service) else { return }
            let bsd = (IORegistry.searchProperty("BSD Name", of: service) as? String) ?? "nvme\(IORegistry.entryID(of: service))"
            let model = (IORegistry.property("Model Number", of: service) as? String)?.trimmingCharacters(in: .whitespaces)
                ?? (IORegistry.property("Device Characteristics", of: service) as? [String: Any])?["Product Name"] as? String
            disks.append(DiskHealthMath.health(from: raw.value, bsdName: bsd, model: model))
        }
        let note: Availability = disks.isEmpty
            ? .unsupported(String(localized: "No drive on this Mac publishes an NVMe health log to apps. USB and Thunderbolt enclosures usually hide it."))
            : .available
        return .diskHealth(DiskHealthSnapshot(disks: disks, note: note))
    }
}
