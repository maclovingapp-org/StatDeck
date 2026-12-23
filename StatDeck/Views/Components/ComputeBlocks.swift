import AppKit
import StatDeckCore
import SwiftUI

/// Per-core usage grouped by the system's core classes (e.g. Super / Performance /
/// Efficiency). Bar height plus numeric labels; colour is secondary.
struct CoreClustersView: View {
    var cpu: CPUSnapshot
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            ForEach(cpu.clusters) { cluster in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(cluster.cluster.name).font(.body.weight(.semibold))
                        Text(String(localized: "\(cluster.cluster.coreIDs.count) cores")).font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        if let mhz = cluster.frequencyMHz.value {
                            Text(DeckFormat.frequency(megahertz: mhz)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                .help(cluster.frequencyMHz.availability.explanation ?? "")
                        }
                        Text(DeckFormat.percent(cluster.usage)).font(.body.monospacedDigit().weight(.medium))
                    }
                    CoreBars(loads: cpu.cores.filter { $0.clusterID == cluster.cluster.id }, kind: cluster.cluster.kind, height: compact ? 22 : 34)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "\(cluster.cluster.name) cores"))
                .accessibilityValue(String(localized: "\(DeckFormat.percent(cluster.usage)) average across \(cluster.cluster.coreIDs.count) cores"))
            }
        }
    }
}

struct CoreBars: View {
    var loads: [CoreLoad]
    var kind: CoreCluster.Kind
    var height: CGFloat

    var body: some View {
        Canvas { context, size in
            guard !loads.isEmpty else { return }
            let gap: CGFloat = 3
            let width = (size.width - gap * CGFloat(loads.count - 1)) / CGFloat(loads.count)
            for (index, load) in loads.enumerated() {
                let x = CGFloat(index) * (width + gap)
                let track = CGRect(x: x, y: 0, width: width, height: size.height)
                context.fill(Path(roundedRect: track, cornerRadius: 2.5), with: .color(.primary.opacity(0.07)))
                let systemHeight = size.height * CGFloat(min(1, load.system + load.nice))
                let userHeight = size.height * CGFloat(min(1, load.total)) - systemHeight
                let tint = kind == .efficiency ? Palette.green : (kind == .highest ? Palette.purple : Palette.blue)
                context.fill(Path(roundedRect: CGRect(x: x, y: size.height - systemHeight - userHeight, width: width, height: max(0, userHeight)), cornerRadius: 2),
                             with: .color(tint))
                context.fill(Path(roundedRect: CGRect(x: x, y: size.height - systemHeight, width: width, height: systemHeight), cornerRadius: 2),
                             with: .color(tint.opacity(0.5)))
            }
        }
        .frame(height: height)
    }
}

enum ProcessMetric: String, CaseIterable, Identifiable {
    case cpu, memory, disk, energy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu: String(localized: "CPU")
        case .memory: String(localized: "Memory")
        case .disk: String(localized: "Disk")
        case .energy: String(localized: "Energy")
        }
    }
}

/// Top processes with icons, names, PIDs and values. Honest about processes that cannot
/// be measured without privileges.
struct ProcessListView: View {
    @Environment(AppModel.self) private var model
    var metric: ProcessMetric
    var count: Int
    var showPID = true

    var body: some View {
        let snapshot = model.live.processes
        let formatter = UnitFormatter(units: model.settings.units)
        VStack(alignment: .leading, spacing: 6) {
            if let snapshot {
                let rows = rows(snapshot)
                if rows.isEmpty {
                    Text(String(localized: "No process is using measurable \(metric.title.lowercased()) right now.")).font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(rows.prefix(count)) { process in
                    HStack(spacing: 8) {
                        ProcessIcon(path: process.executablePath)
                        Text(process.name).lineLimit(1).truncationMode(.middle)
                        if showPID {
                            Text(verbatim: "\(process.pid)").font(.subheadline.monospacedDigit()).foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 8)
                        Text(value(process, formatter: formatter, logical: snapshot.logicalCoreCount))
                            .font(.body.monospacedDigit())
                            .help(process.isSystem && metric == .memory ? String(localized: "Resident memory") : "")
                    }
                    .contextMenu { ProcessActions(process: process) }
                    .accessibilityElement(children: .combine)
                }
                footnote(snapshot)
            } else {
                Text(String(localized: "Measuring processes…")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// What the list leaves out, and how to include it.
    @ViewBuilder
    private func footnote(_ snapshot: ProcessSnapshot) -> some View {
        let text: String? = if snapshot.inaccessibleCount > 0 && !model.settings.general.includeSystemProcesses {
            String(localized: "\(snapshot.inaccessibleCount) system processes aren't listed.")
        } else if snapshot.systemCount > 0 && metric == .memory {
            String(localized: "System processes show resident memory; macOS doesn't share their footprint.")
        } else if snapshot.systemCount > 0 && (metric == .disk || metric == .energy) {
            String(localized: "macOS doesn't share system processes' \(metric.title.lowercased()) use, so only yours are listed.")
        } else {
            nil
        }
        if let text {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(text).foregroundStyle(.tertiary)
                if !model.settings.general.includeSystemProcesses {
                    Button(String(localized: "Include…")) { AppDelegate.current?.open(.privacy) }
                        .buttonStyle(.link)
                        .help(String(localized: "Show system processes too; explained in Permissions & Privacy"))
                }
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rows(_ s: ProcessSnapshot) -> [ProcessSample] {
        switch metric {
        case .cpu: s.byCPU
        case .memory: s.byMemory
        case .disk: s.byDisk
        case .energy: s.byEnergy
        }
    }

    private func value(_ p: ProcessSample, formatter: UnitFormatter, logical: Int) -> String {
        switch metric {
        case .cpu: formatter.processCPU(p.cpuCores, logicalCores: logical, scale: model.settings.general.processCPUScale)
        case .memory: formatter.memory(p.memoryBytes)
        case .disk: formatter.diskRate(p.diskReadPerSecond + p.diskWritePerSecond)
        case .energy: p.energyNanojoulesPerSecond.map { DeckFormat.watts($0 / 1e9) } ?? "–"
        }
    }
}

/// Apps by current GPU use, with each app's helpers counted toward it. Always `count` rows
/// when that many apps use the GPU; idle ones show 0%.
struct GPUAppsView: View {
    @Environment(AppModel.self) private var model
    var count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let apps = model.live.processes?.byGPU {
                if apps.isEmpty {
                    Text(String(localized: "No app is using the GPU.")).font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(apps.prefix(count)) { app in
                    // Below half a percent reads as 0%, so it draws no bar either.
                    let share = app.fraction < 0.005 ? 0 : min(1, app.fraction)
                    HStack(spacing: 8) {
                        ProcessIcon(path: app.path)
                        Text(app.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        Spacer(minLength: 6)
                        Capsule().fill(Color.primary.opacity(0.08))
                            .overlay(alignment: .leading) {
                                GeometryReader { geometry in
                                    Capsule().fill(Palette.purple).frame(width: max(share > 0 ? 3 : 0, geometry.size.width * share))
                                }
                            }
                            .frame(width: 48, height: 5)
                            .accessibilityHidden(true)
                        Text(DeckFormat.percent(share)).font(.subheadline.monospacedDigit())
                            .foregroundStyle(share > 0 ? .primary : .tertiary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    .help(app.processCount > 1 ? String(localized: "\(app.name) and its helpers: \(app.processCount) processes") : app.name)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "\(app.name): \(DeckFormat.percent(share)) of the GPU"))
                }
            } else {
                Text(String(localized: "Measuring…")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("gpu.apps")
    }
}

/// Apps by current network traffic (download plus upload), with each app's helpers counted
/// toward it. Always `count` rows when that many apps have connections; idle ones show zero.
struct NetworkAppsView: View {
    @Environment(AppModel.self) private var model
    var count: Int

    var body: some View {
        let formatter = UnitFormatter(units: model.settings.units)
        VStack(alignment: .leading, spacing: 6) {
            if let apps = model.live.processes?.byNetwork {
                if apps.isEmpty {
                    Text(String(localized: "No app has a network connection right now.")).font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(apps.prefix(count)) { app in
                    HStack(spacing: 8) {
                        ProcessIcon(path: app.path)
                        Text(app.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        Spacer(minLength: 6)
                        rate(app.inPerSecond, down: true, formatter: formatter)
                        rate(app.outPerSecond, down: false, formatter: formatter)
                    }
                    .help(app.processCount > 1 ? String(localized: "\(app.name) and its helpers: \(app.processCount) processes") : app.name)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "\(app.name): download \(formatter.rate(app.inPerSecond)), upload \(formatter.rate(app.outPerSecond))"))
                }
            } else {
                Text(String(localized: "Measuring…")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("network.apps")
    }

    private func rate(_ value: Double, down: Bool, formatter: UnitFormatter) -> some View {
        HStack(spacing: 2) {
            Image(systemName: down ? "arrow.down" : "arrow.up").font(.subheadline.weight(.semibold))
                .foregroundStyle(down ? Palette.blue : Palette.orange)
            Text(formatter.rate(value)).font(.subheadline.monospacedDigit())
                .foregroundStyle(value > 0 ? .primary : .tertiary)
                .lineLimit(1)
        }
        .fixedSize()
        .frame(minWidth: 58, alignment: .trailing)
    }
}

/// Only non-destructive actions: reveal and open Activity Monitor. No hidden process control.
struct ProcessActions: View {
    var process: ProcessSample
    var body: some View {
        if let path = process.executablePath {
            Button(String(localized: "Reveal in Finder")) {
                let bundle = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } ?? path
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: bundle)])
            }
        }
        Button(String(localized: "Open Activity Monitor")) { ActivityMonitor.open() }
        Button(String(localized: "Copy Process ID")) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(String(process.pid), forType: .string)
        }
    }
}

enum ActivityMonitor {
    @MainActor static func open() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

struct MemoryBreakdownView: View {
    var memory: MemorySnapshot
    var formatter: UnitFormatter

    var body: some View {
        SegmentedBar(segments: [
            BarSegment(id: "app", label: String(localized: "App"), value: Double(memory.app), color: Palette.blue),
            BarSegment(id: "wired", label: String(localized: "Wired"), value: Double(memory.wired), color: Palette.purple),
            BarSegment(id: "compressed", label: String(localized: "Compressed"), value: Double(memory.compressed), color: Palette.orange, pattern: true),
            BarSegment(id: "cached", label: String(localized: "Cached files"), value: Double(memory.cachedFiles), color: Palette.green.opacity(0.55)),
        ], total: Double(memory.physical), format: { formatter.memory($0) })
    }
}

enum MemoryExplanations {
    static let pressure = String(localized: "Memory pressure is macOS's own measure of how hard it is working to find memory. Green means apps get what they ask for. Yellow means macOS is compressing memory and may be using swap. Red means apps are waiting for memory; quitting something will help. A nearly full memory bar is normal: macOS keeps files cached until something else needs the space.")
    static let compressed = String(localized: "Compressed memory is app data macOS has squeezed to make room instead of writing it to disk. Compression is fast, so some of it is healthy; lots of compression plus swap activity means the Mac would benefit from more free memory.")
}
