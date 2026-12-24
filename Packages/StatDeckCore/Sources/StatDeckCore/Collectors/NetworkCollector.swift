import Foundation
import Network
import SystemConfiguration
import Synchronization
import CStatDeckNative

/// Interface counters (64-bit, NET_RT_IFLIST2), addresses (getifaddrs), interface metadata
/// (SystemConfiguration) and reachability (NWPathMonitor). Nothing leaves the Mac.
public actor NetworkCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .network
    private var rates = RateTracker<String>(maximumGap: 60)
    private let path = PathObserver()
    private var interfaceMetadata: [String: (name: String, kind: InterfaceKind, mac: String?)] = [:]
    private var metadataAge: Double = -1
    private var addressCache: [String: [IPAddressInfo]] = [:]
    private var globalCache: (primary: String?, router: String?, dns: [String]) = (nil, nil, [])
    private var stateAge: Double = -1
    private var lastInterfaceCount = -1

    public init() {}

    public func resetBaseline() {
        rates.removeAll()
        stateAge = -1
    }

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        let t = instant.monotonic
        var buffer = [SDNetCounters](repeating: SDNetCounters(), count: 128)
        let count = Int(sd_net_read_counters(&buffer, Int32(buffer.count)))
        guard count >= 0 else { return nil }
        if metadataAge < 0 || t - metadataAge > 30 {
            interfaceMetadata = Self.readInterfaceMetadata()
            metadataAge = t
        }
        // Addresses and routing change rarely: refresh every 10 s, or at once when the set of
        // interfaces changes. Counters are still read every tick.
        if stateAge < 0 || t - stateAge > 10 || count != lastInterfaceCount {
            addressCache = Self.readAddresses()
            globalCache = Self.readGlobalState()
            stateAge = t
            lastInterfaceCount = count
        }
        let addresses = addressCache
        let global = globalCache
        let pathState = path.current

        var interfaces: [NetworkInterfaceInfo] = []
        var seenKeys = Set<String>()
        for i in 0..<count {
            var c = buffer[i]
            let name = withUnsafeBytes(of: &c.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard !name.isEmpty else { continue }
            let inKey = "\(name).in", outKey = "\(name).out"
            seenKeys.formUnion([inKey, outKey])
            let inRate = rates.rate(for: inKey, value: c.inBytes, at: t) ?? 0
            let outRate = rates.rate(for: outKey, value: c.outBytes, at: t) ?? 0
            let meta: (name: String, kind: InterfaceKind, mac: String?)
            if let known = interfaceMetadata[name] {
                meta = known
            } else {
                // Kept with the rest until the next refresh: building the localized name on
                // every sample was a tenth of this collector's cost.
                let kind = NetworkClassifier.kind(bsdName: name, scType: nil)
                meta = (NetworkClassifier.fallbackName(bsdName: name, kind: kind), kind, nil)
                interfaceMetadata[name] = meta
            }
            let flags = c.flags
            interfaces.append(NetworkInterfaceInfo(
                bsdName: name, displayName: meta.name,
                kind: meta.kind, isUp: flags & UInt32(IFF_UP) != 0, isRunning: flags & UInt32(IFF_RUNNING) != 0,
                hardwareAddress: meta.mac, linkSpeedBitsPerSecond: c.baudrate > 0 ? c.baudrate : nil, mtu: nil,
                addresses: addresses[name] ?? [], inBytesPerSecond: inRate, outBytesPerSecond: outRate,
                totalInBytes: c.inBytes, totalOutBytes: c.outBytes, isPrimary: name == global.primary))
        }
        rates.retain(only: seenKeys)

        let physical = interfaces.filter { NetworkClassifier.countsTowardAggregate($0.kind) }
        let isVPN = interfaces.contains { $0.kind == .vpn && $0.isUp && $0.addresses.contains { !$0.isLinkLocal } }
        return .network(NetworkSnapshot(
            interfaces: interfaces.sorted(by: NetworkClassifier.displayOrder),
            primaryInterface: global.primary, router: global.router, dnsServers: global.dns,
            reachability: pathState.reachability, isVPNActive: isVPN, isExpensive: pathState.isExpensive,
            inBytesPerSecond: physical.reduce(0) { $0 + $1.inBytesPerSecond },
            outBytesPerSecond: physical.reduce(0) { $0 + $1.outBytesPerSecond }))
    }

    // MARK: Metadata

    static func readInterfaceMetadata() -> [String: (name: String, kind: InterfaceKind, mac: String?)] {
        var result: [String: (name: String, kind: InterfaceKind, mac: String?)] = [:]
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return result }
        for interface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
            let type = SCNetworkInterfaceGetInterfaceType(interface) as String?
            let name = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? ?? bsd
            let mac = SCNetworkInterfaceGetHardwareAddressString(interface) as String?
            result[bsd] = (name, NetworkClassifier.kind(bsdName: bsd, scType: type), mac)
        }
        return result
    }

    static func readGlobalState() -> (primary: String?, router: String?, dns: [String]) {
        guard let store = SCDynamicStoreCreate(nil, "StatDeck" as CFString, nil, nil) else { return (nil, nil, []) }
        let ipv4 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let ipv6 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv6" as CFString) as? [String: Any]
        let dns = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any]
        let primary = ipv4?["PrimaryInterface"] as? String ?? ipv6?["PrimaryInterface"] as? String
        let router = ipv4?["Router"] as? String ?? ipv6?["Router"] as? String
        return (primary, router, dns?["ServerAddresses"] as? [String] ?? [])
    }

    static func readAddresses() -> [String: [IPAddressInfo]] {
        var result: [String: [IPAddressInfo]] = [:]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return result }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let addr = entry.pointee.ifa_addr else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(addr, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            var address = String(cBuffer: host)
            if let percent = address.firstIndex(of: "%") { address = String(address[..<percent]) }
            var prefix: Int?
            if let mask = entry.pointee.ifa_netmask {
                prefix = NetworkClassifier.prefixLength(mask: mask, family: family)
            }
            let linkLocal = family == AF_INET6 ? address.lowercased().hasPrefix("fe80") : address.hasPrefix("169.254.")
            result[name, default: []].append(IPAddressInfo(address: address, family: family == AF_INET ? .v4 : .v6,
                                                           prefixLength: prefix, isLinkLocal: linkLocal))
        }
        return result
    }
}

/// Classification and ordering rules for network interfaces.
public enum NetworkClassifier {
    public static func kind(bsdName: String, scType: String?) -> InterfaceKind {
        if let scType {
            switch scType {
            case String(kSCNetworkInterfaceTypeIEEE80211): return .wifi
            case String(kSCNetworkInterfaceTypeEthernet):
                return bsdName.hasPrefix("bridge") ? .thunderbolt : .ethernet
            case String(kSCNetworkInterfaceTypeBond): return .bond
            case "Bridge": return .bridge
            case String(kSCNetworkInterfaceTypeWWAN): return .cellular
            case String(kSCNetworkInterfaceTypePPP), String(kSCNetworkInterfaceTypeIPSec), String(kSCNetworkInterfaceTypeL2TP):
                return .vpn
            default: break
            }
        }
        if bsdName == "lo0" { return .loopback }
        if bsdName.hasPrefix("utun") || bsdName.hasPrefix("ipsec") || bsdName.hasPrefix("ppp") || bsdName.hasPrefix("tun") || bsdName.hasPrefix("tap") { return .vpn }
        if bsdName.hasPrefix("bridge") { return .bridge }
        if bsdName.hasPrefix("bond") { return .bond }
        if bsdName.hasPrefix("awdl") || bsdName.hasPrefix("llw") || bsdName.hasPrefix("anpi") || bsdName.hasPrefix("ap")
            || bsdName.hasPrefix("gif") || bsdName.hasPrefix("stf") || bsdName.hasPrefix("vmenet") || bsdName.hasPrefix("vlan") {
            return .virtual
        }
        if bsdName.hasPrefix("en") { return .ethernet }
        return .other
    }

    public static func fallbackName(bsdName: String, kind: InterfaceKind) -> String {
        switch kind {
        case .vpn: String(localized: "VPN tunnel (\(bsdName))")
        case .loopback: String(localized: "Loopback")
        case .virtual:
            if bsdName.hasPrefix("awdl") { String(localized: "Apple Wireless Direct Link") }
            else if bsdName.hasPrefix("llw") { String(localized: "Low-latency WLAN") }
            else { String(localized: "Virtual (\(bsdName))") }
        default: bsdName
        }
    }

    /// Aggregate mode sums physical links only, so tunnelled VPN traffic is not counted twice.
    public static func countsTowardAggregate(_ kind: InterfaceKind) -> Bool {
        switch kind {
        case .wifi, .ethernet, .cellular, .thunderbolt, .bond: true
        default: false
        }
    }

    public static func displayOrder(_ a: NetworkInterfaceInfo, _ b: NetworkInterfaceInfo) -> Bool {
        if a.isPrimary != b.isPrimary { return a.isPrimary }
        let rank: (InterfaceKind) -> Int = {
            switch $0 {
            case .ethernet: 0
            case .wifi: 1
            case .thunderbolt: 2
            case .bond: 3
            case .bridge: 4
            case .vpn: 5
            case .cellular: 6
            case .virtual: 7
            case .other: 8
            case .loopback: 9
            }
        }
        if rank(a.kind) != rank(b.kind) { return rank(a.kind) < rank(b.kind) }
        return a.bsdName.localizedStandardCompare(b.bsdName) == .orderedAscending
    }

    static func prefixLength(mask: UnsafeMutablePointer<sockaddr>, family: Int32) -> Int? {
        if family == AF_INET {
            return mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr).nonzeroBitCount
            }
        }
        return mask.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
            withUnsafeBytes(of: pointer.pointee.sin6_addr) { $0.reduce(0) { $0 + $1.nonzeroBitCount } }
        }
    }
}

/// Observes the system network path without generating any traffic.
final class PathObserver: Sendable {
    struct State: Sendable { var reachability: Reachability = .unknown; var isExpensive = false }
    private let state = Mutex(State())
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let reachability: Reachability = switch path.status {
            case .satisfied: path.isConstrained ? .constrained : .online
            case .unsatisfied: .offline
            case .requiresConnection: .constrained
            @unknown default: .unknown
            }
            self?.state.withLock { $0 = State(reachability: reachability, isExpensive: path.isExpensive) }
        }
        monitor.start(queue: DispatchQueue(label: "app.statdeck.path", qos: .utility))
    }

    deinit { monitor.cancel() }

    var current: State { state.withLock { $0 } }
}
