#if DEBUG
import AppKit
import StatDeckCore
import SwiftUI

/// QA only (Debug builds, `-StatDeckQAHooks YES -StatDeckUISnapshots <dir>`): renders the main
/// and Settings windows to PNG files for visual review without disturbing the person using the
/// Mac. The app never activates and adds no status items; each window is drawn almost
/// transparent, far off screen, and read back with `cacheDisplay`. Because the window is never
/// key, controls show their inactive colours, and translucent materials and glass draw flat.
@MainActor
enum UISnapshots {
    private struct Shot {
        var name: String
        var size: CGSize
        var view: AnyView
    }

    static func write(model: AppModel, to directory: URL) async -> Int {
        NSApp.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Let a few samples arrive so the pages show live values and history.
        try? await Task.sleep(for: .seconds(6))

        var shots: [Shot] = []
        let mainSizes: [(String, CGSize)] = [("default", CGSize(width: 1140, height: 760)), ("min", CGSize(width: 860, height: 520))]
        for section in [DeckSection.overview, .compute, .sensors] {
            for (label, size) in mainSizes {
                shots.append(Shot(name: "main-\(section.rawValue)-\(label)", size: size, view: AnyView(
                    MainSnapshotView(section: section).environment(model))))
            }
        }
        let settingsSizes: [(String, CGSize)] = [("default", CGSize(width: 960, height: 660)), ("min", CGSize(width: SettingsMetrics.minimumWidth, height: 540))]
        for section in SettingsWindowView.categories.flatMap(\.sections) {
            for (label, size) in settingsSizes where label == "default" || section == .general || section == .menuBar {
                shots.append(Shot(name: "settings-\(section.rawValue)-\(label)", size: size, view: AnyView(
                    SettingsSnapshotView(section: section, query: "").environment(model))))
            }
        }
        shots.append(Shot(name: "settings-search-results", size: settingsSizes[0].1, view: AnyView(
            SettingsSnapshotView(section: .general, query: "dock").environment(model))))
        shots.append(Shot(name: "settings-search-empty", size: settingsSizes[0].1, view: AnyView(
            SettingsSnapshotView(section: .general, query: "qwerty").environment(model))))

        var written = 0
        for shot in shots {
            for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                if render(shot, appearance: appearance, to: directory.appendingPathComponent("\(shot.name)-\(label).png")) { written += 1 }
            }
        }
        return written
    }

    private static func render(_ shot: Shot, appearance: NSAppearance.Name, to url: URL) -> Bool {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: shot.size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.alphaValue = 0.01
        window.contentView = NSHostingView(rootView: shot.view)
        window.setFrame(CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: shot.size), display: false)
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        defer { window.orderOut(nil) }
        guard let frameView = window.contentView?.superview else { return false }
        frameView.layoutSubtreeIfNeeded()
        guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return false }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: url)) != nil
    }
}

/// The main window as its scene draws it, with the window material behind it.
private struct MainSnapshotView: View {
    @Environment(AppModel.self) private var model
    var section: DeckSection

    var body: some View {
        MainWindowView()
            .background(WindowMaterial())
            // Settled state only: an offscreen window doesn't reliably advance animation frames.
            .onAppear { withTransaction(\.disablesAnimations, true) { model.selection = section } }
    }
}

private struct SettingsSnapshotView: View {
    @Environment(AppModel.self) private var model
    var section: DeckSection
    var query: String

    var body: some View {
        SettingsWindowView(initialQuery: query)
            .onAppear { withTransaction(\.disablesAnimations, true) { model.settingsSelection = section } }
    }
}
#endif
