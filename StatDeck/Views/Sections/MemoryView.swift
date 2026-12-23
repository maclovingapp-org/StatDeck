import StatDeckCore
import SwiftUI

struct MemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var showExplanation = false

    var body: some View {
        let range = model.settings.general.chartRange
        let f = UnitFormatter(units: model.settings.units)
        DetailScroll {
            if let memory = model.live.memory {
                HStack(spacing: 28) {
                    RingGauge(fraction: memory.pressureLevel, tint: Palette.pressure(memory.pressure), lineWidth: 9, label: memory.pressure.displayName)
                        .frame(width: 96, height: 96)
                        .accessibilityLabel(String(localized: "Memory pressure"))
                        .accessibilityValue(memory.pressure.displayName)
                    MetricReadout(title: String(localized: "Used"), value: f.memoryParts(Double(memory.used)),
                                  detail: String(localized: "of \(f.memory(memory.physical))"))
                    MetricReadout(title: String(localized: "Available"), value: f.memoryParts(Double(memory.available)), tint: Palette.green)
                    MetricReadout(title: String(localized: "Swap"), value: f.memoryParts(Double(memory.swapUsed)),
                                  tint: memory.swapUsed > 0 ? Palette.orange : .primary,
                                  detail: memory.swapTotal > 0 ? String(localized: "of \(f.memory(memory.swapTotal)) allocated") : String(localized: "none allocated"))
                    Spacer()
                }
                DeckPanel(String(localized: "Where memory is going"), accessory: {
                    Button(String(localized: "What does this mean?")) { showExplanation.toggle() }
                        .buttonStyle(.link)
                        .popover(isPresented: $showExplanation) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(String(localized: "Memory pressure")).font(.headline)
                                Text(MemoryExplanations.pressure)
                                Text(String(localized: "Compressed memory")).font(.headline)
                                Text(MemoryExplanations.compressed)
                            }
                            .padding(16).frame(width: 380).fixedSize(horizontal: false, vertical: true)
                        }
                }) {
                    VStack(alignment: .leading, spacing: 14) {
                        MemoryBreakdownView(memory: memory, formatter: f)
                        Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
                            GridRow {
                                DetailRow(label: String(localized: "Active"), value: f.memory(memory.active))
                                DetailRow(label: String(localized: "Inactive"), value: f.memory(memory.inactive))
                            }
                            GridRow {
                                DetailRow(label: String(localized: "Wired"), value: f.memory(memory.wired))
                                DetailRow(label: String(localized: "Free"), value: f.memory(memory.free))
                            }
                            GridRow {
                                DetailRow(label: String(localized: "Compressed (physical)"), value: f.memory(memory.compressed))
                                DetailRow(label: String(localized: "Compressed (original size)"), value: f.memory(memory.compressedOriginal))
                            }
                            GridRow {
                                DetailRow(label: String(localized: "Purgeable"), value: f.memory(memory.purgeable))
                                DetailRow(label: String(localized: "Speculative"), value: f.memory(memory.speculative))
                            }
                        }
                    }
                }
                DeckPanel(String(localized: "Pressure and usage history"), accessory: { ModuleIntervalMenu(domain: .memory) }) {
                    HistoryChart(specs: [
                        SeriesSpec(key: .memoryPressure, label: String(localized: "Pressure"), color: Palette.green),
                        SeriesSpec(key: .memoryUsed, label: String(localized: "Used"), color: Palette.blue, dashed: true, filled: false),
                    ], range: range, format: { DeckFormat.percent($0) })
                }
                HStack(alignment: .top, spacing: 20) {
                    DeckPanel(String(localized: "Paging and compression")) {
                        VStack(alignment: .leading, spacing: 8) {
                            DetailRow(label: String(localized: "Page-ins"), value: f.diskRate(memory.pageInsPerSecond))
                            DetailRow(label: String(localized: "Page-outs"), value: f.diskRate(memory.pageOutsPerSecond))
                            DetailRow(label: String(localized: "Swap-ins"), value: f.diskRate(memory.swapInsPerSecond))
                            DetailRow(label: String(localized: "Swap-outs"), value: f.diskRate(memory.swapOutsPerSecond))
                            DetailRow(label: String(localized: "Compressions"), value: String(localized: "\(Int(memory.compressionsPerSecond))/s"))
                            DetailRow(label: String(localized: "Decompressions"), value: String(localized: "\(Int(memory.decompressionsPerSecond))/s"))
                        }
                    }
                    DeckPanel(String(localized: "Swap history")) {
                        HistoryChart(specs: [SeriesSpec(key: .memorySwap, label: String(localized: "Swap used"), color: Palette.orange)],
                                     range: range, yDomain: .automatic(minimumMax: 1_000_000_000), height: 120, format: { f.memory($0) })
                    }
                }
                DeckPanel(String(localized: "Top processes by memory"), accessory: {
                    Stepper(String(localized: "Show \(model.settings.general.processListLength)"),
                            value: Binding(get: { model.settings.general.processListLength },
                                           set: { v in model.update { $0.general.processListLength = v } }), in: 1...20)
                        .fixedSize()
                }) {
                    ProcessListView(metric: .memory, count: model.settings.general.processListLength)
                }
            } else {
                DeckStateView(state: model.isPaused ? .paused : .loading)
            }
        }
    }
}
