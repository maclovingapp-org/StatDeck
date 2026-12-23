import AppKit
import DiskArbitration
import StatDeckCore

/// Volume actions through supported system APIs. Every destructive-looking action is
/// confirmed in the UI first; nothing here formats, erases or repairs.
@MainActor
enum DiskActions {
    static func reveal(_ volume: VolumeInfo) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: volume.mountPoint, isDirectory: true)])
    }

    static func openDiskUtility() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.DiskUtility") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Unmounts one volume, leaving its disk attached so it can be mounted again.
    static func unmount(_ volume: VolumeInfo) async -> String? {
        await withCheckedContinuation { continuation in
            FileManager.default.unmountVolume(at: URL(fileURLWithPath: volume.mountPoint, isDirectory: true), options: []) { error in
                continuation.resume(returning: error?.localizedDescription)
            }
        }
    }

    /// Unmounts every volume on the disk and ejects it.
    static func eject(_ volume: VolumeInfo) async -> String? {
        await withCheckedContinuation { continuation in
            FileManager.default.unmountVolume(at: URL(fileURLWithPath: volume.mountPoint, isDirectory: true),
                                              options: [.allPartitionsAndEjectDisk]) { error in
                continuation.resume(returning: error?.localizedDescription)
            }
        }
    }

    /// Mounts a previously unmounted volume by BSD name via Disk Arbitration.
    static func mount(bsdName: String) async -> String? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, bsdName) else {
            return String(localized: "The disk \(bsdName) is no longer attached.")
        }
        DASessionSetDispatchQueue(session, DispatchQueue.main)
        defer { DASessionSetDispatchQueue(session, nil) }
        return await withCheckedContinuation { continuation in
            let box = Unmanaged.passRetained(ContinuationBox(continuation))
            DADiskMount(disk, nil, DADiskMountOptions(kDADiskMountOptionDefault), { _, dissenter, context in
                guard let context else { return }
                let box = Unmanaged<ContinuationBox>.fromOpaque(context).takeRetainedValue()
                var message: String?
                if let dissenter {
                    message = (DADissenterGetStatusString(dissenter) as String?) ?? String(localized: "macOS refused to mount the volume.")
                }
                box.continuation.resume(returning: message)
            }, box.toOpaque())
        }
    }

    private final class ContinuationBox {
        let continuation: CheckedContinuation<String?, Never>
        init(_ continuation: CheckedContinuation<String?, Never>) { self.continuation = continuation }
    }
}
