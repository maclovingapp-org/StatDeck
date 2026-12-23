import StatDeckCore
import SwiftUI

struct NetworkView: View {
    @Environment(AppModel.self) private var model
    @State private var newTarget = ""
    @State private var targetError: String?
    @State private var confirmPublicIP = false

    var body: some View {
        let range = model.settings.general.chartRange
        let f = UnitFormatter(units: model.settings.units)
        DetailScroll {
            if let network = model.live.network {
                rates(network, f)
                DeckPanel(String(localized: "Traffic history"), subtitle: String(localized: "Download is solid blue, upload is dashed orange."),
                          accessory: { ModuleIntervalMenu(domain: .network) }) {
                    HistoryChart(specs: [
                        SeriesSpec(key: .networkIn, label: String(localized: "Download"), color: Palette.blue),
                        SeriesSpec(key: .networkOut, label: String(localized: "Upload"), color: Palette.orange, dashed: true, filled: false),
                    ], range: range, yDomain: .automatic(minimumMax: 10_000), format: { f.rate($0) })
                }
                DeckPanel(String(localized: "Top apps"), subtitle: String(localized: "Current download plus upload, with each app's helpers counted toward it.")) {
                    NetworkAppsView(count: 10)
                }
                interfaces(network, f)
                wifi
                HStack(alignment: .top, spacing: 20) {
                    latency.frame(maxWidth: .infinity, alignment: .topLeading)
                    publicIP.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                preferences
            } else {
                DeckStateView(state: model.isPaused ? .paused : .loading)
            }
        }
        .alert(String(localized: "Look up your public IP address?"), isPresented: $confirmPublicIP) {
            Button(String(localized: "Turn On")) {
                model.update { $0.network.publicIPEnabled = true; $0.modules[.publicIP]?.enabled = true }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "StatDeck will make an HTTPS request to api.ipify.org (and api6.ipify.org for IPv6) about every 15 minutes. That service sees your public IP address, as any website would. No interface names, local addresses or identifiers are sent."))
        }
    }

    private func rates(_ network: NetworkSnapshot, _ f: UnitFormatter) -> some View {
        let current = StatusValueResolver.networkRates(network, settings: model.settings.network)
        return HStack(alignment: .top, spacing: 28) {
            MetricReadout(title: String(localized: "Download"), value: f.rateParts(current.in), tint: Palette.blue, symbol: "arrow.down")
            MetricReadout(title: String(localized: "Upload"), value: f.rateParts(current.out), tint: Palette.orange, symbol: "arrow.up")
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "Session")).font(.subheadline).foregroundStyle(.secondary).textCase(.uppercase)
                Text(String(localized: "↓ \(f.bytes(model.live.sessionIn))  ↑ \(f.bytes(model.live.sessionOut))")).font(.body.monospacedDigit())
                HStack(spacing: 6) {
                    Text(String(localized: "since \(model.live.sessionStarted.formatted(date: .omitted, time: .shortened))"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(String(localized: "Reset")) { model.live.resetSessionTotals() }
                        .buttonStyle(.link).font(.subheadline)
                        .accessibilityIdentifier("network.resetSession")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "Connectivity")).font(.subheadline).foregroundStyle(.secondary).textCase(.uppercase)
                Label(network.reachability.displayName, systemImage: network.reachability == .online ? "checkmark.circle" : "xmark.circle")
                    .foregroundStyle(network.reachability == .online ? Palette.green : Palette.red)
                if network.isVPNActive { Label(String(localized: "VPN active"), systemImage: "lock.shield").font(.subheadline) }
                if network.isExpensive { Label(String(localized: "Metered connection"), systemImage: "dollarsign.circle").font(.subheadline) }
            }
            Spacer()
        }
    }

    private func visibleInterfaces(_ network: NetworkSnapshot) -> [NetworkInterfaceInfo] {
        network.interfaces.filter { interface in
            guard !model.settings.network.hiddenInterfaces.contains(interface.bsdName) else { return false }
            if model.settings.network.showInactiveInterfaces { return interface.kind != .loopback }
            return interface.isUp && interface.kind != .loopback
                && (interface.addresses.contains { !$0.isLinkLocal } || interface.totalInBytes > 0 && interface.kind != .virtual && interface.kind != .vpn)
        }
    }

    private func interfaces(_ network: NetworkSnapshot, _ f: UnitFormatter) -> some View {
        let visible = visibleInterfaces(network)
        let hidden = model.settings.network.hiddenInterfaces.count
        return DeckPanel(String(localized: "Interfaces"), accessory: {
            HStack {
                Picker(String(localized: "Addresses"), selection: Binding(get: { model.settings.network.addressFilter },
                                                                          set: { v in model.update { $0.network.addressFilter = v } })) {
                    ForEach(NetworkSettings.AddressFilter.allCases) { Text($0.displayName).tag($0) }
                }
                .fixedSize()
                Toggle(String(localized: "Inactive"), isOn: Binding(get: { model.settings.network.showInactiveInterfaces },
                                                                    set: { v in model.update { $0.network.showInactiveInterfaces = v } }))
                    .toggleStyle(.checkbox)
                if hidden > 0 {
                    Button(String(localized: "Show \(hidden) hidden")) { model.update { $0.network.hiddenInterfaces = [] } }
                }
            }
        }) {
            VStack(alignment: .leading, spacing: 14) {
                if visible.isEmpty {
                    DeckStateView(state: .disconnected(String(localized: "No active network interfaces. Connect to Wi-Fi or Ethernet to see details.")))
                }
                ForEach(visible) { interface in
                    InterfaceRow(interface: interface, network: network, formatter: f, filter: model.settings.network.addressFilter) {
                        model.update { $0.network.hiddenInterfaces.append(interface.bsdName) }
                    }
                    if interface.id != visible.last?.id { Divider() }
                }
                DetailRow(label: String(localized: "Router"), value: network.router ?? "–", copyable: network.router != nil)
                DetailRow(label: String(localized: "DNS servers"), value: network.dnsServers.isEmpty ? "–" : network.dnsServers.joined(separator: ", "),
                          copyable: !network.dnsServers.isEmpty)
            }
        }
    }

    private var wifi: some View {
        DeckPanel(String(localized: "Wi-Fi"), accessory: { ModuleIntervalMenu(domain: .wifi) }) {
            if let wifi = model.live.wifi {
                VStack(alignment: .leading, spacing: 8) {
                    if !wifi.isPoweredOn {
                        DeckStateView(state: .disconnected(String(localized: "Wi-Fi is turned off.")))
                    } else {
                        Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
                            GridRow {
                                measured(String(localized: "Network"), wifi.ssid)
                                measured(String(localized: "BSSID"), wifi.bssid)
                            }
                            GridRow {
                                DetailRow(label: String(localized: "Signal"), value: wifi.rssi.map { "\($0) dBm" } ?? "–")
                                DetailRow(label: String(localized: "Noise"), value: wifi.noise.map { "\($0) dBm" } ?? "–")
                            }
                            GridRow {
                                DetailRow(label: String(localized: "Signal-to-noise"), value: wifi.signalToNoise.map { "\($0) dB" } ?? "–")
                                DetailRow(label: String(localized: "Transmit rate"), value: wifi.transmitRateMbps.map { "\(Int($0)) Mb/s" } ?? "–")
                            }
                            GridRow {
                                DetailRow(label: String(localized: "Channel"), value: [wifi.channel.map(String.init), wifi.channelBand, wifi.channelWidth].compactMap { $0 }.joined(separator: " · "))
                                DetailRow(label: String(localized: "Standard"), value: wifi.phyMode ?? "–", monospaced: false)
                            }
                            GridRow {
                                DetailRow(label: String(localized: "Security"), value: wifi.security ?? "–", monospaced: false)
                                DetailRow(label: String(localized: "Interface"), value: wifi.interfaceName)
                            }
                        }
                        if case .restricted = wifi.ssid.availability {
                            HStack {
                                AvailabilityNote(availability: wifi.ssid.availability)
                                Spacer()
                                Button(String(localized: "Allow Location Access…")) { AppDelegate.current?.open(.privacy) }
                                    .buttonStyle(.glass)
                            }
                        }
                    }
                }
            } else {
                DeckStateView(state: .empty(String(localized: "This Mac has no Wi-Fi interface, or it hasn't reported yet.")))
            }
        }
    }

    private func measured(_ label: String, _ value: Measured<String>) -> some View {
        DetailRow(label: label, value: value.value ?? value.availability.label, monospaced: value.value != nil, copyable: value.value != nil,
                  note: value.availability.explanation)
    }

    private var latency: some View {
        DeckPanel(String(localized: "Latency"), subtitle: String(localized: "ICMP echo, one probe per interval. “router” stays on your local network."),
                  accessory: { ModuleIntervalMenu(domain: .latency) }) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.settings.network.latencyTargets, id: \.self) { target in
                    let result = model.live.latency?.results.first { $0.target == target }
                    HStack {
                        Circle().fill(color(result)).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(target == LatencyCollector.routerTarget ? String(localized: "Router") : target)
                        if let address = result?.resolvedAddress, address != target {
                            Text(verbatim: address).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let ms = result?.roundTripMs {
                            Text(DeckFormat.milliseconds(ms)).font(.body.monospacedDigit())
                        } else {
                            Text(result?.error ?? String(localized: "Waiting…")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let loss = result?.lossFraction, loss > 0 {
                            Text(String(localized: "\(DeckFormat.percent(loss)) loss")).font(.subheadline.monospacedDigit()).foregroundStyle(Palette.orange)
                        }
                        Button {
                            model.update { $0.network.latencyTargets.removeAll { $0 == target } }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(String(localized: "Remove \(target)"))
                    }
                    .accessibilityElement(children: .combine)
                }
                if let first = model.settings.network.latencyTargets.first {
                    HistoryChart(specs: [SeriesSpec(key: .latency(first), label: first, color: Palette.green)],
                                 range: model.settings.general.chartRange, yDomain: .automatic(minimumMax: 20), height: 80,
                                 format: { DeckFormat.milliseconds($0) })
                }
                HStack {
                    TextField(String(localized: "Add host or IP address"), text: $newTarget)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addTarget)
                    Button(String(localized: "Add"), action: addTarget).disabled(newTarget.isEmpty)
                }
                if let targetError { Text(targetError).font(.subheadline).foregroundStyle(Palette.red) }
                Text(String(localized: "External hosts receive ICMP echo packets from your Mac. Nothing else is sent."))
                    .font(.subheadline).foregroundStyle(.tertiary)
            }
        }
    }

    private func color(_ result: LatencyResult?) -> Color {
        guard let ms = result?.roundTripMs else { return result == nil ? .secondary : Palette.red }
        return ms < 50 ? Palette.green : (ms < 150 ? Palette.orange : Palette.red)
    }

    private func addTarget() {
        let trimmed = newTarget.trimmingCharacters(in: .whitespaces)
        guard NetworkTargetValidator.isValid(trimmed) else {
            targetError = String(localized: "Enter a host name such as example.com, an IP address, or “router”.")
            return
        }
        guard !model.settings.network.latencyTargets.contains(trimmed) else { newTarget = ""; return }
        guard model.settings.network.latencyTargets.count < 8 else { targetError = String(localized: "Up to 8 targets."); return }
        model.update { $0.network.latencyTargets.append(trimmed) }
        newTarget = ""
        targetError = nil
    }

    private var publicIP: some View {
        DeckPanel(String(localized: "Public address"), subtitle: String(localized: "Off by default. Requires contacting an external service.")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(String(localized: "Look up my public IP address"), isOn: Binding(
                    get: { model.settings.network.publicIPEnabled },
                    set: { enabled in
                        if enabled { confirmPublicIP = true } else { model.update { $0.network.publicIPEnabled = false } }
                    }))
                    .accessibilityIdentifier("network.publicIPToggle")
                if model.settings.network.publicIPEnabled {
                    if let snapshot = model.live.publicIP {
                        DetailRow(label: "IPv4", value: snapshot.ipv4 ?? "–", copyable: snapshot.ipv4 != nil)
                        DetailRow(label: "IPv6", value: snapshot.ipv6 ?? String(localized: "No IPv6 route"), copyable: snapshot.ipv6 != nil)
                        Text(String(localized: "Checked \(snapshot.fetchedAt.relativeDescription)")).font(.subheadline).foregroundStyle(.secondary)
                        if let error = snapshot.error { Text(error).font(.subheadline).foregroundStyle(Palette.red) }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Button(String(localized: "Check Now")) { model.refresh(.publicIP) }
                }
                Text(String(localized: "Service: ipify.org over HTTPS. It sees only your public IP address."))
                    .font(.subheadline).foregroundStyle(.tertiary)
            }
        }
    }

    private var preferences: some View {
        DeckPanel(String(localized: "Rates and units")) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    Text(String(localized: "Measure")).foregroundStyle(.secondary)
                    Picker(String(localized: "Measure"), selection: Binding(get: { model.settings.network.rateSource },
                                                                            set: { v in model.update { $0.network.rateSource = v } })) {
                        ForEach(NetworkSettings.RateSource.allCases) { Text($0.displayName).tag($0) }
                    }.labelsHidden().fixedSize()
                    if model.settings.network.rateSource == .specific {
                        Picker(String(localized: "Interface"), selection: Binding(get: { model.settings.network.specificInterface ?? "" },
                                                                                  set: { v in model.update { $0.network.specificInterface = v } })) {
                            ForEach(model.live.network?.interfaces.filter(\.isUp) ?? []) { Text("\($0.displayName) (\($0.bsdName))").tag($0.bsdName) }
                        }.labelsHidden().fixedSize()
                    }
                }
                GridRow {
                    Text(String(localized: "Units")).foregroundStyle(.secondary)
                    Picker(String(localized: "Units"), selection: Binding(get: { model.settings.units.networkRate },
                                                                          set: { v in model.update { $0.units.networkRate = v } })) {
                        ForEach(NetworkRateUnit.allCases) { Text($0.displayName).tag($0) }
                    }.labelsHidden().fixedSize()
                    Picker(String(localized: "Standard"), selection: Binding(get: { model.settings.units.networkStandard },
                                                                             set: { v in model.update { $0.units.networkStandard = v } })) {
                        ForEach(StorageStandard.allCases) { Text($0.displayName).tag($0) }
                    }.labelsHidden().fixedSize()
                }
                GridRow {
                    Text(String(localized: "Decimals")).foregroundStyle(.secondary)
                    Picker(String(localized: "Decimals"), selection: Binding(get: { model.settings.units.rateDecimals },
                                                                             set: { v in model.update { $0.units.rateDecimals = v } })) {
                        Text("0").tag(0); Text("1").tag(1); Text("2").tag(2)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            Text(String(localized: "“All physical interfaces” adds Wi-Fi, Ethernet and similar links and leaves out VPN tunnels, so traffic isn't counted twice."))
                .font(.subheadline).foregroundStyle(.tertiary)
        }
    }
}

struct InterfaceRow: View {
    var interface: NetworkInterfaceInfo
    var network: NetworkSnapshot
    var formatter: UnitFormatter
    var filter: NetworkSettings.AddressFilter
    var onHide: (() -> Void)?
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: symbol).foregroundStyle(interface.isRunning ? Palette.blue : .secondary).frame(width: 18)
                Text(interface.displayName).fontWeight(.medium).lineLimit(1).layoutPriority(1)
                if !compact {
                    Text(verbatim: interface.bsdName).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                if interface.isPrimary { Text(String(localized: "Primary")).font(.subheadline.weight(.semibold)).fixedSize().padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Palette.accent.opacity(0.15), in: Capsule()) }
                Spacer()
                Text("↓ \(formatter.rate(interface.inBytesPerSecond))  ↑ \(formatter.rate(interface.outBytesPerSecond))")
                    .font(.body.monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
                if !compact, let onHide {
                    Menu {
                        Button(String(localized: "Hide from StatDeck"), action: onHide)
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(String(localized: "Actions for \(interface.displayName)"))
                }
            }
            if !compact {
                let addresses = interface.addresses.filter { filter == .all || (filter == .ipv4 ? $0.family == .v4 : $0.family == .v6) }
                ForEach(addresses, id: \.address) { address in
                    HStack(spacing: 8) {
                        Text(address.family == .v4 ? "IPv4" : "IPv6").font(.subheadline).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                        Text(verbatim: address.address).font(.subheadline.monospacedDigit()).textSelection(.enabled)
                        if let mask = address.subnetMask { Text(String(localized: "mask \(mask)")).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                        else if let prefix = address.prefixLength { Text(verbatim: "/\(prefix)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                        if address.isLinkLocal { Text(String(localized: "link-local")).font(.subheadline).foregroundStyle(.tertiary) }
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(address.address, forType: .string)
                        } label: { Image(systemName: "doc.on.doc").font(.subheadline) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(String(localized: "Copy address"))
                    }
                }
                HStack(spacing: 16) {
                    if let mac = interface.hardwareAddress { Text(String(localized: "Hardware \(mac)")).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).textSelection(.enabled) }
                    if let speed = interface.linkSpeedBitsPerSecond { Text(String(localized: "Link \(DeckFormat.rate(Double(speed) / 8, unit: .bits, decimals: 0))")).font(.subheadline).foregroundStyle(.secondary) }
                    Text(String(localized: "Since boot ↓ \(formatter.bytes(interface.totalInBytes)) ↑ \(formatter.bytes(interface.totalOutBytes))")).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch interface.kind {
        case .wifi: "wifi"
        case .ethernet: "cable.connector"
        case .vpn: "lock.shield"
        case .bridge, .thunderbolt: "bolt.horizontal"
        case .bond: "link"
        case .cellular: "antenna.radiowaves.left.and.right"
        default: "network"
        }
    }
}
