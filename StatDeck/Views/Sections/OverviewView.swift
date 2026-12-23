import StatDeckCore
import SwiftUI

/// The Overview reads top to bottom as a narrative: how the Mac is doing, what is closest
/// to its limit, the live signals, a synchronised timeline, then what changed and what
/// needs attention.
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var sharedHover: Double?

    var body: some View {
        let summary = HealthSummary(model: model)
        DetailScroll {
            headline(summary)
            SignalRail()
            timeline
            HStack(alignment: .top, spacing: 20) {
                changes.frame(maxWidth: .infinity, alignment: .topLeading)
                warnings(summary).frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func headline(_ summary: HealthSummary) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: summary.level.symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(summary.level.color)
                .frame(width: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(summary.headline).font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("overview.headline")
                if let bottleneck = summary.bottleneck {
                    Button {
                        AppDelegate.current?.open(bottleneck.section)
                    } label: {
                        Text("\(Text(String(localized: "Closest to its limit: ")).foregroundStyle(.secondary))\(Text(bottleneck.title).fontWeight(.semibold)) — \(bottleneck.detail)")
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Open \(bottleneck.section.title)"))
                } else if model.live.cpu != nil {
                    Text(String(localized: "No resource is under strain. Compute, memory, storage and thermals all have headroom."))
                        .foregroundStyle(.secondary)
                }
                Text(machineLine).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.top, 4)
    }

    private var machineLine: String {
        let model = self.model
        var parts = [model.topology.brandString]
        parts.append(model.topology.clusters.map { "\($0.coreIDs.count) \($0.name)" }.joined(separator: " + "))
        if let memory = model.live.memory { parts.append(DeckFormat.bytes(memory.physical, standard: .binary, decimals: 0) + " " + String(localized: "memory")) }
        if let uptime = model.live.cpu?.uptime { parts.append(String(localized: "up \(DeckFormat.duration(uptime))")) }
        return parts.joined(separator: " · ")
    }

    private var timeline: some View {
        let range = model.settings.general.chartRange
        let formatter = UnitFormatter(units: model.settings.units)
        return DeckPanel(String(localized: "Timeline"), subtitle: String(localized: "All lanes share one time axis. Hover or use the arrow keys to compare the same moment.")) {
            VStack(alignment: .leading, spacing: 14) {
                lane(String(localized: "Compute"), specs: [
                    SeriesSpec(key: .cpuTotal, label: String(localized: "CPU"), color: Palette.blue),
                    SeriesSpec(key: .gpuUtilization, label: String(localized: "GPU"), color: Palette.purple, dashed: true, filled: false),
                ], range: range, domain: .fraction) { DeckFormat.percent($0) }
                lane(String(localized: "Memory pressure"), specs: [
                    SeriesSpec(key: .memoryPressure, label: String(localized: "Pressure"), color: Palette.green),
                ], range: range, domain: .fraction) { value in
                    value < 0.5 ? MemoryPressure.normal.displayName : value < 0.8 ? MemoryPressure.warning.displayName : MemoryPressure.critical.displayName
                }
                lane(String(localized: "Network"), specs: [
                    SeriesSpec(key: .networkIn, label: String(localized: "Download"), color: Palette.blue),
                    SeriesSpec(key: .networkOut, label: String(localized: "Upload"), color: Palette.orange, dashed: true, filled: false),
                ], range: range, domain: .automatic(minimumMax: 1024)) { formatter.rate($0) }
                lane(String(localized: "Thermal"), specs: [
                    SeriesSpec(key: .socTemperature, label: String(localized: "Hottest SoC sensor"), color: Palette.orange),
                ], range: range, domain: .range(20, 110)) { formatter.temperature($0) }
                lane(String(localized: "Power"), specs: [
                    SeriesSpec(key: .systemPower, label: String(localized: "System power"), color: Palette.purple),
                ], range: range, domain: .automatic(minimumMax: 20)) { DeckFormat.watts($0, decimals: 0) }
            }
        }
    }

    private func lane(_ title: String, specs: [SeriesSpec], range: HistoryRange, domain: ChartYDomain, format: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HistoryChart(specs: specs, range: range, yDomain: domain, height: 64, sharedHover: $sharedHover, format: format)
        }
    }

    private var changes: some View {
        DeckPanel(String(localized: "Noteworthy changes"), subtitle: String(localized: "Since StatDeck started")) {
            if model.changes.isEmpty {
                Text(String(localized: "Nothing has changed since StatDeck started. Network, power, memory-pressure, thermal and disk changes appear here."))
                    .font(.body).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.changes.prefix(8)) { entry in
                        Button {
                            AppDelegate.current?.open(entry.section)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.symbol).frame(width: 18).foregroundStyle(Palette.blue)
                                Text(entry.text)
                                Spacer()
                                Text(entry.date, style: .time).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func warnings(_ summary: HealthSummary) -> some View {
        DeckPanel(String(localized: "Needs attention")) {
            let signals = summary.signals
            if signals.isEmpty {
                Label(String(localized: "No active warnings"), systemImage: "checkmark.circle")
                    .foregroundStyle(Palette.green)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(signals) { signal in
                        Button {
                            AppDelegate.current?.open(signal.section)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: signal.level.symbol).foregroundStyle(signal.level.color).frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(signal.title).fontWeight(.medium)
                                    Text(signal.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// One continuous instrument rail: six signals divided by hairlines, each linking to its
/// detail section. Values update in place without changing layout.
private struct SignalRail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let formatter = UnitFormatter(units: model.settings.units)
        let live = model.live
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { items(formatter, live, divided: true) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 0)], spacing: 12) { items(formatter, live, divided: false) }
        }
        .padding(.vertical, 12)
        .instrumentSurface()
    }

    @ViewBuilder
    private func items(_ f: UnitFormatter, _ live: LiveData, divided: Bool) -> some View {
        signal(String(localized: "Compute"), value: live.cpu.map { f.percentParts($0.total) }, tint: Palette.load(live.cpu?.total ?? 0),
               detail: live.gpu?.primary?.utilization.value.map { String(localized: "GPU \(f.percent($0))") }, section: .compute, symbol: "cpu")
        if divided { Divider().frame(height: 44) }
        signal(String(localized: "Memory"), value: live.memory.map { f.percentParts($0.usedFraction) },
               tint: live.memory.map { Palette.pressure($0.pressure) } ?? .secondary,
               detail: live.memory.map { String(localized: "Pressure \($0.pressure.displayName.lowercased())") }, section: .memory, symbol: "memorychip")
        if divided { Divider().frame(height: 44) }
        let root = live.disks?.volumes.first(where: \.isRootVolume)
        signal(String(localized: "Storage"), value: root.map { f.bytesParts(Double($0.free)) }, tint: root.map { Palette.freeSpace($0.freeFraction) } ?? .secondary,
               detail: root.map { String(localized: "free of \(f.bytes($0.total))") }, section: .disks, symbol: "internaldrive")
        if divided { Divider().frame(height: 44) }
        let rates = live.network.map { StatusValueResolver.networkRates($0, settings: model.settings.network) }
        signal(String(localized: "Network"), value: rates.map { f.rateParts($0.in) }, tint: Palette.blue,
               detail: rates.map { String(localized: "↑ \(f.rate($0.out))") }, section: .network, symbol: "arrow.down.circle")
        if divided { Divider().frame(height: 44) }
        let hot = live.sensors?.socHotspot.value
        signal(String(localized: "Thermal"), value: hot.map { f.temperatureParts($0) }, tint: hot.map { Palette.temperature($0) } ?? .secondary,
               detail: live.sensors?.fans.first.map { DeckFormat.rpm($0.rpm) } ?? live.power?.thermalState.displayName, section: .sensors, symbol: "thermometer.medium")
        if divided { Divider().frame(height: 44) }
        signal(String(localized: "Power"), value: powerValue(live), tint: Palette.purple, detail: powerDetail(live), section: .power, symbol: "bolt")
    }

    private func powerValue(_ live: LiveData) -> FormattedValue? {
        if let battery = live.power?.battery { return DeckFormat.percentParts(battery.percentage) }
        if let watts = live.sensors?.systemPowerWatts.value { return FormattedValue(number: watts.formatted(.number.precision(.fractionLength(0))), unit: "W") }
        return nil
    }

    private func powerDetail(_ live: LiveData) -> String? {
        guard let power = live.power else { return nil }
        if let battery = power.battery {
            let watts = live.sensors?.systemPowerWatts.value.map { DeckFormat.watts($0, decimals: 0) }
            return [battery.state.displayName, watts].compactMap { $0 }.joined(separator: " · ")
        }
        return power.source.displayName
    }

    private func signal(_ title: String, value: FormattedValue?, tint: Color, detail: String?, section: DeckSection, symbol: String) -> some View {
        Button {
            AppDelegate.current?.open(section)
        } label: {
            MetricReadout(title: title, value: value ?? FormattedValue(number: "–", unit: ""), tint: tint, detail: detail, symbol: symbol, size: .title3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(String(localized: "Opens \(section.title)"))
    }
}
