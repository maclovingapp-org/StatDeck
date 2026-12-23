import StatDeckCore
import SwiftUI

struct ComputeView: View {
    @Environment(AppModel.self) private var model
    @State private var processMetric: ProcessMetric = .cpu

    var body: some View {
        let range = model.settings.general.chartRange
        let formatter = UnitFormatter(units: model.settings.units)
        DetailScroll {
            if model.isPaused, model.live.cpu == nil {
                DeckStateView(state: .paused)
            } else if let cpu = model.live.cpu {
                readouts(cpu, formatter)
                DeckPanel(String(localized: "Processor history"), accessory: { ModuleIntervalMenu(domain: .cpu) }) {
                    HistoryChart(specs: [
                        SeriesSpec(key: .cpuTotal, label: String(localized: "Total"), color: Palette.blue),
                        SeriesSpec(key: .cpuSystem, label: String(localized: "System"), color: Palette.purple, dashed: true, filled: false),
                    ], range: range, format: { DeckFormat.percent($0) })
                }
                DeckPanel(String(localized: "Core clusters"), subtitle: String(localized: "Bars show user time (solid) over system time (lighter)."),
                          accessory: {
                              Text(model.topology.clusters.map { "\($0.coreIDs.count) \($0.name)" }.joined(separator: " · "))
                                  .font(.subheadline).foregroundStyle(.secondary)
                          }) {
                    CoreClustersView(cpu: cpu)
                }
                HStack(alignment: .top, spacing: 20) {
                    DeckPanel(String(localized: "Load")) {
                        VStack(alignment: .leading, spacing: 8) {
                            DetailRow(label: String(localized: "1 minute"), value: cpu.loadAverage[safe: 0].map(format2) ?? "–")
                            DetailRow(label: String(localized: "5 minutes"), value: cpu.loadAverage[safe: 1].map(format2) ?? "–")
                            DetailRow(label: String(localized: "15 minutes"), value: cpu.loadAverage[safe: 2].map(format2) ?? "–")
                            Divider()
                            DetailRow(label: String(localized: "Uptime"), value: DeckFormat.duration(cpu.uptime), monospaced: false)
                            DetailRow(label: String(localized: "Logical cores"), value: "\(cpu.logicalCoreCount)")
                            DetailRow(label: String(localized: "User / System / Idle"),
                                      value: "\(DeckFormat.percent(cpu.user)) / \(DeckFormat.percent(cpu.system + cpu.nice)) / \(DeckFormat.percent(cpu.idle))")
                        }
                    }
                    DeckPanel(String(localized: "Frequency & temperature")) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(cpu.clusters) { cluster in
                                HStack {
                                    Text(String(localized: "\(cluster.cluster.name) cores")).foregroundStyle(.secondary)
                                    Spacer()
                                    MeasuredText(measured: cluster.frequencyMHz) { DeckFormat.frequency(megahertz: $0) }
                                }.font(.body)
                            }
                            HStack {
                                Text(String(localized: "Hottest SoC die sensor")).foregroundStyle(.secondary)
                                Spacer()
                                MeasuredText(measured: model.live.sensors?.socHotspot ?? .unavailable(String(localized: "Waiting for sensors."))) { formatter.temperature($0) }
                            }.font(.body)
                            if let note = cpu.clusters.first?.frequencyMHz.availability, !note.isUsable || note != .available {
                                AvailabilityNote(availability: note)
                            }
                            Text(String(localized: "Apple silicon does not publish a single “CPU temperature”. StatDeck shows the hottest of the SoC die sensors macOS reports."))
                                .font(.subheadline).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                gpuPanel(range: range)
                DeckPanel(String(localized: "Top processes"), accessory: {
                    Picker(String(localized: "Sort by"), selection: $processMetric) {
                        ForEach(ProcessMetric.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }) {
                    VStack(alignment: .leading, spacing: 10) {
                        ProcessListView(metric: processMetric, count: max(8, model.settings.general.processListLength))
                        HStack {
                            Picker(String(localized: "CPU percentages"), selection: Binding(get: { model.settings.general.processCPUScale },
                                                                                         set: { v in model.update { $0.general.processCPUScale = v } })) {
                                ForEach(ProcessCPUScale.allCases) { Text($0.displayName).tag($0) }
                            }
                            .fixedSize()
                            Spacer()
                            Button(String(localized: "Open Activity Monitor")) { ActivityMonitor.open() }
                        }
                        AvailabilityNote(availability: .unsupported(String(localized: "macOS does not let other apps detect whether an application is “not responding” through a public interface, so StatDeck does not mark frozen apps.")))
                    }
                }
            } else {
                DeckStateView(state: .loading)
            }
        }
    }

    private func readouts(_ cpu: CPUSnapshot, _ f: UnitFormatter) -> some View {
        HStack(spacing: 28) {
            RingGauge(fraction: cpu.total, tint: Palette.load(cpu.total), lineWidth: 9, label: f.percent(cpu.total))
                .frame(width: 86, height: 86)
                .accessibilityLabel(String(localized: "CPU usage"))
                .accessibilityValue(f.percent(cpu.total))
            MetricReadout(title: String(localized: "User"), value: f.percentParts(cpu.user), tint: Palette.blue)
            MetricReadout(title: String(localized: "System"), value: f.percentParts(cpu.system + cpu.nice), tint: Palette.purple)
            if let gpu = model.live.gpu?.primary?.utilization.value {
                MetricReadout(title: String(localized: "GPU"), value: f.percentParts(gpu), tint: Palette.purple)
            }
            if let watts = model.live.sensors?.systemPowerWatts.value {
                MetricReadout(title: String(localized: "System power"), value: FormattedValue(number: watts.formatted(.number.precision(.fractionLength(1))), unit: "W"))
            }
            Spacer()
        }
    }

    private func gpuPanel(range: HistoryRange) -> some View {
        DeckPanel(String(localized: "Graphics"), accessory: { ModuleIntervalMenu(domain: .gpu) }) {
            if let gpu = model.live.gpu, !gpu.devices.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HistoryChart(specs: [SeriesSpec(key: .gpuUtilization, label: String(localized: "GPU"), color: Palette.purple)],
                                 range: range, height: 100, format: { DeckFormat.percent($0) })
                    ForEach(gpu.devices) { device in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(device.name).font(.body.weight(.semibold))
                                if gpu.devices.count > 1 { Text(device.isIntegrated ? String(localized: "Integrated") : String(localized: "Discrete")).font(.subheadline).foregroundStyle(.secondary) }
                            }
                            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                                GridRow {
                                    gpuCell(String(localized: "Device"), device.utilization) { DeckFormat.percent($0) }
                                    gpuCell(String(localized: "Renderer"), device.rendererUtilization) { DeckFormat.percent($0) }
                                    gpuCell(String(localized: "Tiler"), device.tilerUtilization) { DeckFormat.percent($0) }
                                }
                                GridRow {
                                    gpuCell(String(localized: "Memory in use"), device.memoryInUse) { DeckFormat.bytes($0) }
                                    gpuCell(String(localized: "Frequency"), device.frequencyMHz) { DeckFormat.frequency(megahertz: $0) }
                                    gpuCell(String(localized: "Power"), device.powerWatts) { DeckFormat.watts($0) }
                                }
                                GridRow {
                                    gpuCell(String(localized: "Temperature"), device.temperature) { DeckFormat.temperature($0, unit: model.settings.units.temperature) }
                                    gpuCell(String(localized: "Frame rate"), gpu.frameRate) { "\(Int($0)) fps" }
                                }
                            }
                            AvailabilityNote(availability: device.temperature.availability)
                            AvailabilityNote(availability: gpu.frameRate.availability)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "Top apps")).font(.body.weight(.semibold))
                        GPUAppsView(count: 8)
                    }
                }
            } else {
                DeckStateView(state: model.live.gpu == nil ? .loading : .unsupported(String(localized: "No GPU publishes performance statistics on this Mac.")))
            }
        }
    }

    private func gpuCell(_ title: String, _ measured: Measured<Double>, format: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            MeasuredText(measured: measured, format: format)
        }
        .accessibilityElement(children: .combine)
    }

    private func format2(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Per-module sampling interval control shown in section headers.
struct ModuleIntervalMenu: View {
    @Environment(AppModel.self) private var model
    var domain: MetricDomain

    var body: some View {
        let current = model.settings.modules[domain]?.interval ?? domain.defaultInterval
        Menu {
            Picker(String(localized: "Background interval"), selection: Binding(get: { current }, set: { value in
                model.update { $0.modules[domain, default: ModuleSettings(enabled: true, interval: value)].interval = value }
            })) {
                ForEach(options, id: \.self) { seconds in
                    Text(label(seconds)).tag(seconds)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Text(String(localized: "While this page or its menu is open, StatDeck samples every \(label(domain.visibleInterval))."))
        } label: {
            Label(label(current), systemImage: "timer")
                .labelStyle(.titleAndIcon)
                .font(.subheadline)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .controlSize(.small)
        .fixedSize()
        .help(String(localized: "How often \(domain.displayName) is sampled in the background"))
    }

    private var options: [Double] {
        [1, 2, 3, 5, 10, 30, 60, 300, 900, 1800, 3600].filter { $0 >= domain.minimumInterval }
    }

    private func label(_ seconds: Double) -> String {
        seconds < 60 ? String(localized: "\(Int(seconds)) s") : String(localized: "\(Int(seconds / 60)) min")
    }
}
