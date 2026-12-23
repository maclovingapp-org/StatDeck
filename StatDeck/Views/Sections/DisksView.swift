import StatDeckCore
import SwiftUI

struct DisksView: View {
    @Environment(AppModel.self) private var model
    @State private var pendingAction: PendingAction?
    @State private var unmounted: [(name: String, bsd: String)] = []

    struct PendingAction: Identifiable {
        enum Kind { case unmount, eject }
        var id = UUID()
        var kind: Kind
        var volume: VolumeInfo
    }

    var body: some View {
        let range = model.settings.general.chartRange
        let f = UnitFormatter(units: model.settings.units)
        DetailScroll {
            if let disks = model.live.disks {
                volumes(disks, f)
                if !unmounted.isEmpty { unmountedList }
                disconnected(disks)
                DeckPanel(String(localized: "Activity"), accessory: { ModuleIntervalMenu(domain: .disks) }) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 28) {
                            MetricReadout(title: String(localized: "Read"), value: DeckFormat.rateParts(disks.readBytesPerSecond, standard: model.settings.units.storage),
                                          tint: Palette.blue, symbol: "arrow.down")
                            MetricReadout(title: String(localized: "Write"), value: DeckFormat.rateParts(disks.writeBytesPerSecond, standard: model.settings.units.storage),
                                          tint: Palette.orange, symbol: "arrow.up")
                            Spacer()
                        }
                        HistoryChart(specs: [
                            SeriesSpec(key: .diskRead, label: String(localized: "Read"), color: Palette.blue),
                            SeriesSpec(key: .diskWrite, label: String(localized: "Write"), color: Palette.orange, dashed: true, filled: false),
                        ], range: range, yDomain: .automatic(minimumMax: 1_000_000), format: { f.diskRate($0) })
                        ForEach(disks.devices) { device in
                            HStack {
                                Image(systemName: device.isInternal ? "internaldrive" : "externaldrive").foregroundStyle(.secondary)
                                VStack(alignment: .leading) {
                                    Text(device.model ?? device.bsdName)
                                    Text(verbatim: device.bsdName).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(String(localized: "↓ \(f.diskRate(device.readBytesPerSecond))  ↑ \(f.diskRate(device.writeBytesPerSecond))"))
                                    .font(.body.monospacedDigit())
                                Text(String(localized: "\(Int(device.readOpsPerSecond + device.writeOpsPerSecond)) IOPS"))
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                health(f)
                DeckPanel(String(localized: "Top processes by disk activity")) {
                    ProcessListView(metric: .disk, count: model.settings.general.processListLength)
                }
            } else {
                DeckStateView(state: model.isPaused ? .paused : .loading)
            }
        }
        .confirmationDialog(confirmationTitle, isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }),
                            presenting: pendingAction) { action in
            Button(action.kind == .eject ? String(localized: "Eject") : String(localized: "Unmount"), role: .destructive) {
                Task { await perform(action) }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { action in
            Text(action.kind == .eject
                 ? String(localized: "All volumes on this disk will be unmounted and the disk ejected. Apps using files on it may lose unsaved work.")
                 : String(localized: "The volume will be unmounted but the disk stays connected. You can mount it again from here."))
        }
    }

    private var confirmationTitle: String {
        guard let action = pendingAction else { return "" }
        return action.kind == .eject ? String(localized: "Eject “\(action.volume.name)”?") : String(localized: "Unmount “\(action.volume.name)”?")
    }

    private func perform(_ action: PendingAction) async {
        let error = action.kind == .eject ? await DiskActions.eject(action.volume) : await DiskActions.unmount(action.volume)
        if let error {
            model.lastError = error
        } else if action.kind == .unmount, let bsd = action.volume.bsdName {
            unmounted.append((action.volume.name, bsd))
        }
        model.volumesChanged()
    }

    private func visibleVolumes(_ disks: DiskSnapshot) -> [VolumeInfo] {
        disks.volumes.filter { volume in
            !model.settings.disks.hiddenVolumeIDs.contains(volume.id) && (model.settings.disks.showSystemVolumes || volume.kind != .system)
        }
    }

    private func volumes(_ disks: DiskSnapshot, _ f: UnitFormatter) -> some View {
        let visible = visibleVolumes(disks)
        let hiddenCount = disks.volumes.filter { model.settings.disks.hiddenVolumeIDs.contains($0.id) }.count
        return DeckPanel(String(localized: "Volumes"), subtitle: String(localized: "Free is what the file system has now. Available adds purgeable space macOS can reclaim on demand."), accessory: {
            HStack {
                Toggle(String(localized: "System volumes"), isOn: Binding(get: { model.settings.disks.showSystemVolumes },
                                                                          set: { v in model.update { $0.disks.showSystemVolumes = v } }))
                    .toggleStyle(.checkbox)
                if hiddenCount > 0 {
                    Button(String(localized: "Show \(hiddenCount) hidden")) { model.update { $0.disks.hiddenVolumeIDs = [] } }
                        .accessibilityIdentifier("disks.restoreHidden")
                }
                Button(String(localized: "Disk Utility")) { DiskActions.openDiskUtility() }
            }
        }) {
            VStack(alignment: .leading, spacing: 16) {
                if visible.isEmpty {
                    DeckStateView(state: .empty(String(localized: "All volumes are hidden. Use “Show hidden” to restore them.")))
                }
                ForEach(visible) { volume in
                    VolumeRow(volume: volume, formatter: f,
                              onHide: { model.update { $0.disks.hiddenVolumeIDs.append(volume.id) } },
                              onUnmount: { pendingAction = PendingAction(kind: .unmount, volume: volume) },
                              onEject: { pendingAction = PendingAction(kind: .eject, volume: volume) })
                    if volume.id != visible.last?.id { Divider() }
                }
            }
        }
    }

    private var unmountedList: some View {
        DeckPanel(String(localized: "Unmounted this session")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(unmounted, id: \.bsd) { item in
                    HStack {
                        Image(systemName: "externaldrive.badge.minus").foregroundStyle(.secondary)
                        Text(item.name)
                        Text(verbatim: item.bsd).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        Button(String(localized: "Mount")) {
                            Task {
                                if let error = await DiskActions.mount(bsdName: item.bsd) { model.lastError = error }
                                else { unmounted.removeAll { $0.bsd == item.bsd } }
                                model.volumesChanged()
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func disconnected(_ disks: DiskSnapshot) -> some View {
        let mounted = Set(disks.volumes.map(\.id))
        let missing = model.settings.disks.knownVolumes.filter { !mounted.contains($0.key) && UUID(uuidString: $0.key) != nil }
        if !missing.isEmpty {
            DeckPanel(String(localized: "Not connected"), subtitle: String(localized: "StatDeck keeps preferences for disks it has seen before.")) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(missing.sorted(by: { $0.value < $1.value }), id: \.key) { id, name in
                        HStack {
                            Image(systemName: "cable.connector.slash").foregroundStyle(.tertiary)
                            Text(name).foregroundStyle(.secondary)
                            if model.settings.disks.hiddenVolumeIDs.contains(id) { Text(String(localized: "hidden")).font(.subheadline).foregroundStyle(.tertiary) }
                            Spacer()
                            Button(String(localized: "Forget")) {
                                model.update { $0.disks.knownVolumes[id] = nil; $0.disks.hiddenVolumeIDs.removeAll { $0 == id } }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }

    private func health(_ f: UnitFormatter) -> some View {
        DeckPanel(String(localized: "Drive health"), subtitle: String(localized: "From the NVMe health log. Checked about once a minute."), accessory: { ModuleIntervalMenu(domain: .diskHealth) }) {
            if let health = model.live.diskHealth {
                if health.disks.isEmpty {
                    AvailabilityNote(availability: health.note)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(health.disks) { disk in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: disk.status == .good ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(Palette.health(disk.status))
                                    Text(disk.model ?? disk.bsdName).font(.body.weight(.semibold))
                                    Text(disk.status.displayName).foregroundStyle(Palette.health(disk.status))
                                    Spacer()
                                    Text(verbatim: disk.bsdName).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
                                    GridRow {
                                        DetailRow(label: String(localized: "Temperature"), value: f.temperature(disk.temperatureCelsius))
                                        DetailRow(label: String(localized: "Endurance used"), value: disk.percentageUsed.map { DeckFormat.percent($0) } ?? "–")
                                    }
                                    GridRow {
                                        DetailRow(label: String(localized: "Spare capacity"), value: disk.availableSpare.map { DeckFormat.percent($0) } ?? "–")
                                        DetailRow(label: String(localized: "Power-on hours"), value: disk.powerOnHours.map { Int($0).formatted() } ?? "–")
                                    }
                                    GridRow {
                                        DetailRow(label: String(localized: "Data read"), value: disk.bytesRead.map { f.bytes($0) } ?? "–")
                                        DetailRow(label: String(localized: "Data written"), value: disk.bytesWritten.map { f.bytes($0) } ?? "–")
                                    }
                                    GridRow {
                                        DetailRow(label: String(localized: "Unsafe shutdowns"), value: disk.unsafeShutdowns.map { Int($0).formatted() } ?? "–")
                                        DetailRow(label: String(localized: "Media errors"), value: disk.mediaErrors.map { Int($0).formatted() } ?? "–")
                                    }
                                }
                                ForEach(DiskHealthMath.criticalWarningDescriptions(disk.criticalWarning), id: \.self) { warning in
                                    Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.red).font(.subheadline)
                                }
                            }
                        }
                        Text(String(localized: "External USB and Thunderbolt enclosures usually hide the health log, so only drives that publish it are listed."))
                            .font(.subheadline).foregroundStyle(.tertiary)
                    }
                }
            } else {
                DeckStateView(state: .loading)
            }
        }
    }
}

struct VolumeRow: View {
    var volume: VolumeInfo
    var formatter: UnitFormatter
    var onHide: (() -> Void)?
    var onUnmount: (() -> Void)?
    var onEject: (() -> Void)?
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
                Text(volume.name).font(compact ? .body.weight(.medium) : .body.weight(.semibold)).lineLimit(1)
                if !compact {
                    Text(volume.kind.displayName).font(.subheadline).foregroundStyle(.secondary)
                    if volume.isReadOnly { Text(String(localized: "Read-only")).font(.subheadline).foregroundStyle(.secondary) }
                    if volume.isEncrypted == true { Image(systemName: "lock.fill").font(.subheadline).foregroundStyle(.secondary).help(String(localized: "Encrypted")) }
                }
                Spacer()
                Text(String(localized: "\(formatter.bytes(volume.free)) free")).font(.body.monospacedDigit())
                if !compact { actions }
            }
            UsageBar(fraction: volume.usedFraction, tint: Palette.freeSpace(volume.freeFraction), height: compact ? 5 : 7)
            if !compact {
                HStack(spacing: 16) {
                    detail(String(localized: "Capacity"), formatter.bytes(volume.total))
                    detail(String(localized: "Used"), "\(formatter.bytes(volume.used)) (\(DeckFormat.percent(volume.usedFraction)))")
                    if let important = volume.availableForImportantUsage {
                        detail(String(localized: "Available"), formatter.bytes(important))
                    }
                    if let purgeable = volume.purgeable {
                        detail(String(localized: "Purgeable (est.)"), formatter.bytes(purgeable))
                    }
                    Spacer()
                }
                HStack(spacing: 16) {
                    detail(String(localized: "Format"), volume.fileSystem.uppercased())
                    if let bsd = volume.bsdName { detail("BSD", bsd) }
                    if let connection = volume.connection { detail(String(localized: "Connection"), connection) }
                    detail(String(localized: "Mounted at"), volume.mountPoint)
                    Spacer()
                }
                if volume.fileSystem == "apfs" && volume.isRootVolume {
                    Text(String(localized: "APFS volumes share their container's space, and local snapshots can hold space that appears as purgeable until macOS removes them."))
                        .font(.subheadline).foregroundStyle(.tertiary)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "\(volume.name), \(formatter.bytes(volume.free)) free of \(formatter.bytes(volume.total))"))
    }

    private var symbol: String {
        switch volume.kind {
        case .internalDisk: "internaldrive"
        case .externalDisk: "externaldrive"
        case .removable: "sdcard"
        case .network: "server.rack"
        case .diskImage: "opticaldiscdrive"
        case .virtual, .system: "square.stack.3d.down.right"
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().textSelection(.enabled)
        }
        .font(.subheadline)
        .lineLimit(1)
    }

    private var actions: some View {
        Menu {
            Button(String(localized: "Reveal in Finder")) { DiskActions.reveal(volume) }
            if !volume.isRootVolume && volume.kind != .system {
                Divider()
                if volume.bsdName != nil && volume.kind != .network { Button(String(localized: "Unmount…")) { onUnmount?() } }
                if volume.isEjectable || volume.kind == .network || volume.kind == .diskImage { Button(String(localized: "Eject…")) { onEject?() } }
            }
            Divider()
            Button(String(localized: "Hide from StatDeck")) { onHide?() }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(String(localized: "Actions for \(volume.name)"))
    }
}
