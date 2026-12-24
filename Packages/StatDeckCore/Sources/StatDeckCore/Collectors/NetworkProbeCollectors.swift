import Foundation
import CoreWLAN
import SystemConfiguration
import CStatDeckNative

// MARK: - Wi-Fi

/// Wi-Fi link details from CoreWLAN. macOS withholds the network name (SSID) and BSSID
/// unless the app has Location Services authorization; that is reported as restricted.
public actor WiFiCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .wifi
    /// CoreWLAN asks the Wi-Fi daemon and waits for it (tens of milliseconds, longer while it is busy).
    public nonisolated var isSlow: Bool { true }
    private let client = CWWiFiClient.shared()
    private let locationAuthorized: @Sendable () -> Bool

    public init(locationAuthorized: @escaping @Sendable () -> Bool) {
        self.locationAuthorized = locationAuthorized
    }

    public func resetBaseline() {}

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        guard let interface = client.interface(), let name = interface.interfaceName else { return .wifi(nil) }
        let powered = interface.powerOn()
        let ssidValue = interface.ssid()
        let bssidValue = interface.bssid()
        let restricted = String(localized: "macOS only reveals Wi-Fi network names to apps with Location access. Grant it in Permissions & Privacy to show this.")
        // Asked lazily and once: each check can create a location manager.
        lazy var authorized = locationAuthorized()
        let ssid: Measured<String>
        let bssid: Measured<String>
        if let ssidValue {
            ssid = Measured(ssidValue)
        } else if !powered {
            ssid = .unavailable(String(localized: "Wi-Fi is off."))
        } else if !authorized {
            ssid = .restricted(restricted)
        } else {
            ssid = .unavailable(String(localized: "Not connected to a Wi-Fi network."))
        }
        if let bssidValue { bssid = Measured(bssidValue) }
        else { bssid = authorized ? .unavailable(String(localized: "Not reported.")) : .restricted(restricted) }

        let channel = interface.wlanChannel()
        let rssi = interface.rssiValue()
        let connected = rssi != 0
        return .wifi(WiFiSnapshot(
            interfaceName: name, isPoweredOn: powered, ssid: ssid, bssid: bssid,
            rssi: connected ? rssi : nil,
            noise: connected ? interface.noiseMeasurement() : nil,
            channel: channel.map { $0.channelNumber },
            channelBand: channel.map { Self.band($0.channelBand) },
            channelWidth: channel.map { Self.width($0.channelWidth) },
            phyMode: connected ? Self.phy(interface.activePHYMode()) : nil,
            transmitRateMbps: connected ? interface.transmitRate() : nil,
            security: connected ? Self.security(interface.security()) : nil,
            countryCode: interface.countryCode()))
    }

    static func band(_ band: CWChannelBand) -> String {
        switch band {
        case .band2GHz: "2.4 GHz"
        case .band5GHz: "5 GHz"
        case .band6GHz: "6 GHz"
        default: String(localized: "Unknown band")
        }
    }

    static func width(_ width: CWChannelWidth) -> String {
        switch width {
        case .width20MHz: "20 MHz"
        case .width40MHz: "40 MHz"
        case .width80MHz: "80 MHz"
        case .width160MHz: "160 MHz"
        default: String(localized: "Unknown width")
        }
    }

    static func phy(_ mode: CWPHYMode) -> String {
        switch mode {
        case .mode11a: "802.11a"
        case .mode11b: "802.11b"
        case .mode11g: "802.11g"
        case .mode11n: "802.11n (Wi-Fi 4)"
        case .mode11ac: "802.11ac (Wi-Fi 5)"
        case .mode11ax: "802.11ax (Wi-Fi 6/6E)"
        case .modeNone: String(localized: "None")
        default: String(localized: "Newer standard")
        }
    }

    static func security(_ security: CWSecurity) -> String {
        switch security {
        case .none: String(localized: "Open")
        case .WEP: "WEP"
        case .wpaPersonal, .wpaPersonalMixed: "WPA Personal"
        case .wpa2Personal: "WPA2 Personal"
        case .wpa3Personal: "WPA3 Personal"
        case .wpa3Transition: "WPA2/WPA3 Personal"
        case .wpaEnterprise, .wpaEnterpriseMixed: "WPA Enterprise"
        case .wpa2Enterprise: "WPA2 Enterprise"
        case .wpa3Enterprise: "WPA3 Enterprise"
        case .OWE, .oweTransition: "Enhanced Open"
        case .dynamicWEP: "Dynamic WEP"
        case .unknown: String(localized: "Unknown")
        default: String(localized: "Unknown")
        }
    }
}

// MARK: - Latency

/// ICMP echo round-trip times to user-chosen targets using an unprivileged datagram socket.
/// The special target "router" means the current default gateway (a local-only probe).
public actor LatencyCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .latency
    public nonisolated var isSlow: Bool { true }
    public static let routerTarget = "router"

    private var targets: [String]
    private var history: [String: RingBuffer<Bool>] = [:]
    private var sequence: UInt16 = 0
    private let identifier = UInt16(truncatingIfNeeded: getpid())

    public init(targets: [String]) { self.targets = targets }

    public func setTargets(_ targets: [String]) {
        self.targets = targets
        history = history.filter { targets.contains($0.key) }
    }

    public func resetBaseline() { history.removeAll() }

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        guard !targets.isEmpty else { return .latency(LatencySnapshot(results: [])) }
        var results: [LatencyResult] = []
        for target in targets {
            sequence &+= 1
            let result = await probe(target: target, sequence: sequence)
            var ring = history[target] ?? RingBuffer<Bool>(capacity: 10)
            ring.append(result.roundTripMs != nil)
            history[target] = ring
            let losses = ring.filter { !$0 }.count
            results.append(LatencyResult(target: target, resolvedAddress: result.resolvedAddress,
                                         roundTripMs: result.roundTripMs,
                                         lossFraction: Double(losses) / Double(ring.count), error: result.error))
        }
        return .latency(LatencySnapshot(results: results))
    }

    private func probe(target: String, sequence: UInt16) async -> LatencyResult {
        let host: String
        if target == Self.routerTarget {
            guard let router = NetworkCollector.readGlobalState().router else {
                return LatencyResult(target: target, resolvedAddress: nil, roundTripMs: nil, lossFraction: 1,
                                     error: String(localized: "No router on the current network."))
            }
            host = router
        } else {
            host = target
        }
        let identifier = self.identifier
        return await withCheckedContinuation { continuation in
            // getaddrinfo and poll() block, so keep them off the cooperative thread pool.
            DispatchQueue.global(qos: .utility).async {
                guard let address = LatencyCollector.resolve(host) else {
                    continuation.resume(returning: LatencyResult(target: target, resolvedAddress: nil, roundTripMs: nil,
                                                                 lossFraction: 1, error: String(localized: "Could not resolve \(host).")))
                    return
                }
                var rtt = 0.0
                let status = sd_icmp_echo(address, 1500, identifier, sequence, &rtt)
                let error: String? = switch status {
                case 0: nil
                case 1: String(localized: "No reply within 1.5 seconds.")
                default: String(localized: "The echo request could not be sent (code \(status)).")
                }
                continuation.resume(returning: LatencyResult(target: target, resolvedAddress: address,
                                                             roundTripMs: status == 0 ? rtt : nil,
                                                             lossFraction: status == 0 ? 0 : 1, error: error))
            }
        }
    }

    nonisolated static func resolve(_ host: String) -> String? {
        var hints = addrinfo(ai_flags: AI_ADDRCONFIG, ai_family: AF_UNSPEC, ai_socktype: SOCK_DGRAM,
                             ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(result) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        var v6: String?
        while let entry = cursor {
            defer { cursor = entry.pointee.ai_next }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(cBuffer: buffer)
            if entry.pointee.ai_family == AF_INET { return text }   // prefer IPv4
            if v6 == nil, !text.contains("%") { v6 = text }
        }
        return v6
    }
}

// MARK: - Public IP

/// Opt-in public address lookup. The only request made is an HTTPS GET to ipify.org, which
/// sees your public IP address (as any web server would). No interface names, local
/// addresses or identifiers are sent.
public actor PublicIPCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .publicIP
    public nonisolated var isSlow: Bool { true }
    public static let endpointV4 = URL(string: "https://api.ipify.org?format=json")!
    public static let endpointV6 = URL(string: "https://api6.ipify.org?format=json")!

    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration)
    }

    public func resetBaseline() {}

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        async let v4 = fetch(Self.endpointV4)
        async let v6 = fetch(Self.endpointV6)
        let (a, b) = await (v4, v6)
        let error: String? = (a == nil && b == nil) ? String(localized: "The lookup service could not be reached.") : nil
        return .publicIP(PublicIPSnapshot(ipv4: a, ipv6: b, fetchedAt: instant.wall, error: error))
    }

    private func fetch(_ url: URL) async -> String? {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ip = object["ip"] as? String, Self.isValidAddress(ip) else { return nil }
        return ip
    }

    static func isValidAddress(_ text: String) -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        return inet_pton(AF_INET, text, &v4) == 1 || inet_pton(AF_INET6, text, &v6) == 1
    }
}
