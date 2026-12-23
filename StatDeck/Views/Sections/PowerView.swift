import StatDeckCore
import SwiftUI

struct PowerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let range = model.settings.general.chartRange
        DetailScroll {
            if let power = model.live.power {
                header(power)
                if let battery = power.battery {
                    DeckPanel(String(localized: "Battery history"), accessory: { ModuleIntervalMenu(domain: .power) }) {
                        HistoryChart(specs: [SeriesSpec(key: .batteryLevel, label: String(localized: "Charge"), color: Palette.green)],
                                     range: range, format: { DeckFormat.percent($0) })
                    }
                    batteryDetails(battery)
                }
                DeckPanel(String(localized: "Power draw"), subtitle: String(localized: "System power from the SMC; component power modelled by macOS.")) {
                    VStack(alignment: .leading, spacing: 12) {
                        HistoryChart(specs: [
                            SeriesSpec(key: .systemPower, label: String(localized: "System"), color: Palette.purple),
                            SeriesSpec(key: .gpuPower, label: String(localized: "GPU"), color: Palette.blue, dashed: true, filled: false),
                        ], range: range, yDomain: .automatic(minimumMax: 20), height: 110, format: { DeckFormat.watts($0, decimals: 0) })
                        if let sensors = model.live.sensors {
                            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
                                GridRow {
                                    measured(String(localized: "System"), sensors.systemPowerWatts)
                                    measured(String(localized: "Adapter input"), power.adapterInputWatts)
                                }
                                GridRow {
                                    measured(String(localized: "CPU"), sensors.cpuPowerWatts)
                                    measured(String(localized: "GPU"), sensors.gpuPowerWatts)
                                }
                                GridRow {
                                    measured(String(localized: "Neural Engine"), sensors.anePowerWatts)
                                    measured(String(localized: "Memory"), sensors.dramPowerWatts)
                                }
                            }
                            AvailabilityNote(availability: sensors.cpuPowerWatts.availability)
                        }
                    }
                }
                if let adapter = power.adapter {
                    DeckPanel(String(localized: "Power adapter")) {
                        VStack(alignment: .leading, spacing: 6) {
                            DetailRow(label: String(localized: "Adapter"), value: adapter.name ?? String(localized: "Unnamed adapter"), monospaced: false)
                            DetailRow(label: String(localized: "Rated power"), value: adapter.watts.map { DeckFormat.watts($0, decimals: 0) } ?? "–")
                            DetailRow(label: String(localized: "Negotiated"), value: [adapter.voltage.map { DeckFormat.volts($0) }, adapter.current.map { DeckFormat.amps($0) }].compactMap { $0 }.joined(separator: " · "))
                            if adapter.isWireless == true { DetailRow(label: String(localized: "Type"), value: String(localized: "Wireless"), monospaced: false) }
                        }
                    }
                }
                if !power.ups.isEmpty {
                    DeckPanel(String(localized: "Uninterruptible power supplies")) {
                        ForEach(power.ups) { ups in
                            HStack {
                                Image(systemName: "powerplug.portrait")
                                Text(ups.name)
                                Spacer()
                                Text(ups.percentage.map { DeckFormat.percent($0) } ?? "–").monospacedDigit()
                                if let tte = ups.timeToEmpty { Text(DeckFormat.duration(tte)).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                accessories
                DeckPanel(String(localized: "Energy use by process"), subtitle: String(localized: "Energy the kernel bills to each of your processes.")) {
                    ProcessListView(metric: .energy, count: model.settings.general.processListLength)
                }
            } else {
                DeckStateView(state: model.isPaused ? .paused : .loading)
            }
        }
    }

    private func measured(_ label: String, _ m: Measured<Double>) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            MeasuredText(measured: m) { DeckFormat.watts($0) }
        }
        .font(.body)
    }

    private func header(_ power: PowerSnapshot) -> some View {
        HStack(alignment: .top, spacing: 28) {
            if let battery = power.battery {
                RingGauge(fraction: battery.percentage, tint: battery.percentage < 0.2 ? Palette.orange : Palette.green, lineWidth: 9,
                          label: DeckFormat.percent(battery.percentage))
                    .frame(width: 90, height: 90)
                    .accessibilityLabel(String(localized: "Battery"))
                    .accessibilityValue(DeckFormat.percent(battery.percentage))
                MetricReadout(title: String(localized: "State"), value: FormattedValue(number: battery.state.displayName, unit: ""),
                              detail: timeDetail(battery), symbol: StatusValueResolver.batterySymbol(battery))
            }
            MetricReadout(title: String(localized: "Source"), value: FormattedValue(number: power.source.displayName, unit: ""),
                          detail: power.adapter?.watts.map { String(localized: "\(Int($0)) W adapter") })
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "Energy mode")).font(.subheadline).foregroundStyle(.secondary).textCase(.uppercase)
                Text(power.energyMode.displayName).font(.title3.weight(.medium))
                Button(String(localized: "Change in System Settings…")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!)
                }
                .buttonStyle(.link).font(.subheadline)
                .help(String(localized: "macOS offers no supported way for apps to change the energy mode, so StatDeck opens Battery settings instead."))
            }
            Spacer()
        }
    }

    private func timeDetail(_ battery: BatteryInfo) -> String? {
        if let tte = battery.timeToEmpty { return String(localized: "\(DeckFormat.duration(tte)) remaining") }
        if let ttf = battery.timeToFull { return String(localized: "\(DeckFormat.duration(ttf)) until full") }
        return battery.notChargingReason
    }

    private func batteryDetails(_ battery: BatteryInfo) -> some View {
        DeckPanel(String(localized: "Battery health")) {
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
                GridRow {
                    DetailRow(label: String(localized: "Maximum capacity"), value: battery.healthFraction.map { DeckFormat.percent(min(1, $0)) } ?? "–",
                              note: String(localized: "Full-charge capacity compared with design capacity. New batteries can exceed their design rating slightly; StatDeck shows at most 100%."))
                    DetailRow(label: String(localized: "Cycle count"), value: battery.cycleCount.map(String.init) ?? "–")
                }
                GridRow {
                    DetailRow(label: String(localized: "Full charge"), value: battery.fullChargeCapacitymAh.map { "\(Int($0)) mAh" } ?? "–")
                    DetailRow(label: String(localized: "Design capacity"), value: battery.designCapacitymAh.map { "\(Int($0)) mAh" } ?? "–")
                }
                GridRow {
                    DetailRow(label: String(localized: "Voltage"), value: battery.voltage.map { DeckFormat.volts($0) } ?? "–")
                    DetailRow(label: String(localized: "Current"), value: battery.amperage.map { DeckFormat.amps($0) } ?? "–")
                }
                GridRow {
                    DetailRow(label: String(localized: "Battery power"), value: battery.watts.map { DeckFormat.watts($0) } ?? "–")
                    DetailRow(label: String(localized: "Temperature"), value: UnitFormatter(units: model.settings.units).temperature(battery.temperatureCelsius ?? model.live.sensors?.readings.first { $0.group == .battery && $0.kind == .temperature }?.value))
                }
                GridRow {
                    DetailRow(label: String(localized: "Condition"), value: battery.condition ?? String(localized: "Normal"), monospaced: false)
                    DetailRow(label: String(localized: "Charge"), value: battery.currentCapacitymAh.map { "\(Int($0)) mAh" } ?? "–")
                }
            }
        }
    }

    private var accessories: some View {
        DeckPanel(String(localized: "Accessory batteries"), subtitle: String(localized: "Off until you turn it on. Some devices and firmware versions don't publish battery levels consistently.")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(String(localized: "Monitor keyboard, mouse and trackpad batteries"), isOn: Binding(
                    get: { model.settings.accessoryMonitoring },
                    set: { v in model.update { $0.accessoryMonitoring = v; $0.modules[.accessories]?.enabled = v } }))
                    .accessibilityIdentifier("power.accessories")
                Toggle(String(localized: "Include AirPods and Beats (asks for Bluetooth access)"), isOn: Binding(
                    get: { model.settings.bluetoothAccessories },
                    set: { v in
                        model.update { $0.bluetoothAccessories = v }
                        if v, model.permissionStates[.bluetooth] == .notRequested { Task { await model.request(.bluetooth) } }
                    }))
                    .disabled(!model.settings.accessoryMonitoring)
                if model.settings.bluetoothAccessories, model.permissionStates[.bluetooth] == .denied {
                    AvailabilityNote(availability: .restricted(String(localized: "Bluetooth access was denied. Allow it in System Settings › Privacy & Security › Bluetooth.")))
                }
                if model.settings.accessoryMonitoring {
                    if let snapshot = model.live.accessories {
                        if snapshot.accessories.isEmpty { AvailabilityNote(availability: snapshot.note) }
                        ForEach(snapshot.accessories) { accessory in
                            HStack {
                                Image(systemName: symbol(accessory.category)).frame(width: 20)
                                VStack(alignment: .leading) {
                                    Text(accessory.name)
                                    Text(accessory.source).font(.subheadline).foregroundStyle(.tertiary)
                                }
                                Spacer()
                                ForEach(accessory.levels.sorted { $0.key.rawValue < $1.key.rawValue }, id: \.key) { component, level in
                                    VStack(alignment: .trailing, spacing: 2) {
                                        if accessory.levels.count > 1 { Text(component.displayName).font(.subheadline).foregroundStyle(.secondary) }
                                        Text(DeckFormat.percent(level)).font(.body.monospacedDigit()).foregroundStyle(level < 0.2 ? Palette.orange : .primary)
                                    }
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            }
        }
    }

    private func symbol(_ category: String) -> String {
        switch category {
        case "Keyboard": "keyboard"
        case "Mouse": "computermouse"
        case "Trackpad": "rectangle.and.hand.point.up.left"
        case "Headphones": "airpods"
        default: "dot.radiowaves.left.and.right"
        }
    }
}
