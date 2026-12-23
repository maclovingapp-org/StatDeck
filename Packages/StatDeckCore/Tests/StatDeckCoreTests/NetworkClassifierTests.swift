import Foundation
import SystemConfiguration
import Testing
@testable import StatDeckCore

@Suite("Network classification")
struct NetworkClassifierTests {
    @Test func systemConfigurationTypesWin() {
        #expect(NetworkClassifier.kind(bsdName: "en0", scType: String(kSCNetworkInterfaceTypeIEEE80211)) == .wifi)
        #expect(NetworkClassifier.kind(bsdName: "en7", scType: String(kSCNetworkInterfaceTypeEthernet)) == .ethernet)
        #expect(NetworkClassifier.kind(bsdName: "bridge0", scType: String(kSCNetworkInterfaceTypeEthernet)) == .thunderbolt)
        #expect(NetworkClassifier.kind(bsdName: "bond0", scType: String(kSCNetworkInterfaceTypeBond)) == .bond)
        #expect(NetworkClassifier.kind(bsdName: "bridge100", scType: "Bridge") == .bridge)
        #expect(NetworkClassifier.kind(bsdName: "en9", scType: String(kSCNetworkInterfaceTypeWWAN)) == .cellular)
        for vpn in [kSCNetworkInterfaceTypePPP, kSCNetworkInterfaceTypeIPSec, kSCNetworkInterfaceTypeL2TP] {
            #expect(NetworkClassifier.kind(bsdName: "ppp0", scType: String(vpn)) == .vpn)
        }
    }

    @Test(arguments: [("lo0", InterfaceKind.loopback), ("utun3", .vpn), ("ipsec0", .vpn), ("ppp0", .vpn), ("tun1", .vpn),
                      ("tap0", .vpn), ("bridge100", .bridge), ("bond1", .bond), ("awdl0", .virtual), ("llw0", .virtual),
                      ("anpi0", .virtual), ("ap1", .virtual), ("gif0", .virtual), ("stf0", .virtual), ("vmenet0", .virtual),
                      ("vlan2", .virtual), ("en5", .ethernet), ("xyz0", .other)])
    func fallsBackToBSDNames(name: String, expected: InterfaceKind) {
        #expect(NetworkClassifier.kind(bsdName: name, scType: nil) == expected)
        #expect(NetworkClassifier.kind(bsdName: name, scType: "SomethingNew") == expected)
    }

    @Test func aggregateCountsPhysicalLinksOnly() {
        let included: Set<InterfaceKind> = [.wifi, .ethernet, .cellular, .thunderbolt, .bond]
        for kind in [InterfaceKind.wifi, .ethernet, .vpn, .bridge, .bond, .cellular, .loopback, .virtual, .thunderbolt, .other] {
            #expect(NetworkClassifier.countsTowardAggregate(kind) == included.contains(kind), "\(kind)")
        }
    }

    @Test func aggregateDoesNotDoubleCountTunnelledTraffic() {
        let interfaces = [
            CoreFixtures.interface("en0", kind: .wifi, inRate: 1_000, outRate: 100),
            CoreFixtures.interface("en7", kind: .ethernet, inRate: 500, outRate: 50),
            CoreFixtures.interface("utun4", kind: .vpn, inRate: 900, outRate: 90),        // same bytes, tunnelled
            CoreFixtures.interface("lo0", kind: .loopback, inRate: 10_000, outRate: 10_000),
            CoreFixtures.interface("awdl0", kind: .virtual, inRate: 30, outRate: 30),
        ]
        let physical = interfaces.filter { NetworkClassifier.countsTowardAggregate($0.kind) }
        #expect(physical.reduce(0) { $0 + $1.inBytesPerSecond } == 1_500)
        #expect(physical.reduce(0) { $0 + $1.outBytesPerSecond } == 150)
    }

    @Test func displayOrderPutsPrimaryFirstThenKindThenName() {
        let interfaces = [
            CoreFixtures.interface("lo0", kind: .loopback),
            CoreFixtures.interface("en10", kind: .ethernet),
            CoreFixtures.interface("utun0", kind: .vpn),
            CoreFixtures.interface("en2", kind: .ethernet),
            CoreFixtures.interface("en0", kind: .wifi, primary: true),
            CoreFixtures.interface("awdl0", kind: .virtual),
        ]
        let ordered = interfaces.sorted(by: NetworkClassifier.displayOrder).map(\.bsdName)
        #expect(ordered == ["en0", "en2", "en10", "utun0", "awdl0", "lo0"])
    }

    @Test func fallbackNames() {
        #expect(NetworkClassifier.fallbackName(bsdName: "utun2", kind: .vpn).contains("utun2"))
        #expect(NetworkClassifier.fallbackName(bsdName: "lo0", kind: .loopback) == "Loopback")
        #expect(NetworkClassifier.fallbackName(bsdName: "awdl0", kind: .virtual) == "Apple Wireless Direct Link")
        #expect(NetworkClassifier.fallbackName(bsdName: "llw0", kind: .virtual) == "Low-latency WLAN")
        #expect(NetworkClassifier.fallbackName(bsdName: "gif0", kind: .virtual).contains("gif0"))
        #expect(NetworkClassifier.fallbackName(bsdName: "en3", kind: .ethernet) == "en3")
    }

    @Test(arguments: [(24, "255.255.255.0"), (0, "0.0.0.0"), (32, "255.255.255.255"), (20, "255.255.240.0"),
                      (16, "255.255.0.0"), (1, "128.0.0.0"), (31, "255.255.255.254")])
    func subnetMaskFromPrefixLength(prefix: Int, mask: String) {
        let info = IPAddressInfo(address: "10.1.2.3", family: .v4, prefixLength: prefix, isLinkLocal: false)
        #expect(info.subnetMask == mask)
    }

    @Test func subnetMaskOnlyForValidIPv4Prefixes() {
        #expect(IPAddressInfo(address: "10.0.0.1", family: .v4, prefixLength: 33, isLinkLocal: false).subnetMask == nil)
        #expect(IPAddressInfo(address: "10.0.0.1", family: .v4, prefixLength: -1, isLinkLocal: false).subnetMask == nil)
        #expect(IPAddressInfo(address: "10.0.0.1", family: .v4, prefixLength: nil, isLinkLocal: false).subnetMask == nil)
        #expect(IPAddressInfo(address: "fe80::1", family: .v6, prefixLength: 64, isLinkLocal: true).subnetMask == nil)
    }

    @Test func prefixLengthFromSocketMasks() {
        var v4 = sockaddr_in()
        v4.sin_family = sa_family_t(AF_INET)
        v4.sin_addr.s_addr = inet_addr("255.255.252.0")
        let v4Prefix = withUnsafeMutablePointer(to: &v4) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { NetworkClassifier.prefixLength(mask: $0, family: AF_INET) }
        }
        #expect(v4Prefix == 22)

        var v6 = sockaddr_in6()
        v6.sin6_family = sa_family_t(AF_INET6)
        _ = inet_pton(AF_INET6, "ffff:ffff:ffff:ffff::", &v6.sin6_addr)
        let v6Prefix = withUnsafeMutablePointer(to: &v6) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { NetworkClassifier.prefixLength(mask: $0, family: AF_INET6) }
        }
        #expect(v6Prefix == 64)
    }

    @Test func snapshotHelpers() {
        let snapshot = CoreFixtures.network(interfaces: [CoreFixtures.interface("en0", kind: .wifi),
                                                         CoreFixtures.interface("en1", kind: .ethernet)], primary: "en1")
        #expect(snapshot.primary?.bsdName == "en1")
        #expect(CoreFixtures.network(interfaces: [], primary: "en0").primary == nil)

        var wifi = WiFiSnapshot(interfaceName: "en0", isPoweredOn: true, ssid: Measured("x"), bssid: Measured("y"), rssi: -60,
                                noise: -95, channel: 36, channelBand: nil, channelWidth: nil, phyMode: nil,
                                transmitRateMbps: nil, security: nil, countryCode: nil)
        #expect(wifi.signalToNoise == 35)
        wifi.noise = nil
        #expect(wifi.signalToNoise == nil)
    }
}
