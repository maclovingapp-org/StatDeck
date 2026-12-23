import AppKit
import StatDeckCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    /// NSApp.delegate is SwiftUI's adaptor, not this object, so views reach it through here.
    private(set) static weak var current: AppDelegate?
    private(set) var statusBar: StatusBarController!
    private var observers: [NSObjectProtocol] = []
    private var isTerminating = false
    var openWindowAction: OpenWindowAction?
    var openSettingsAction: OpenSettingsAction?

    override init() {
        super.init()
        AppDelegate.current = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let directory = LaunchOptions.uiSnapshotDirectory {
            // QA only: render the windows offscreen, without status items or activation, then quit.
            Task { @MainActor in
                await model.start()
                let count = await UISnapshots.write(model: model, to: URL(fileURLWithPath: directory))
                DeckLog.app.notice("Wrote \(count, privacy: .public) UI snapshots")
                // Nothing to save in a snapshot run, and the normal quit path expects status items.
                exit(0)
            }
            return
        }
        #endif
        statusBar = StatusBarController(model: model)
        model.statusBar = statusBar
        statusBar.openMainWindow = { [weak self] section in self?.showMainWindow(section: section) }
        model.onSettingsApplied = { [weak self] settings, old in self?.apply(settings, old: old) }
        model.onSampleBatch = { [weak self] domains in self?.statusBar.refresh(measured: domains) }
        model.notifications.onOpen = { [weak self] _ in self?.showMainWindow(section: .rules) }
        installObservers()
        model.startUpdates()
        // A menu-bar app starts quietly when macOS opens it at login; opened any other way it
        // shows its window. Idle measurements and QA pass -StatDeckStartHidden.
        let quiet = LaunchOptions.startHidden || LaunchContext.launchedAtLogin()
        if quiet { DeckLog.app.notice("Started without the window (login launch or start hidden)") }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.model.start()
            if let directory = LaunchOptions.onboardingSnapshotDirectory {
                // QA only: render the onboarding pages for review, then quit.
                let files = (try? StatDeckOnboarding.writeSnapshots(model: self.model, to: URL(fileURLWithPath: directory))) ?? []
                DeckLog.app.notice("Wrote \(files.count, privacy: .public) onboarding snapshots")
                NSApp.terminate(nil)
                return
            }
            if self.model.showOnboarding && !LaunchOptions.startHidden {
                // Setup isn't finished: the welcome shows even at login.
                self.showOnboarding()
            } else if !quiet {
                self.showInitialWindow()
            }
        }
    }

    /// The welcome, from first launch, Reset All Data or Help. Finishing it opens the window.
    func showOnboarding() {
        StatDeckOnboarding.show(model: model) { [weak self] in
            guard let self else { return }
            self.showMainWindow(section: .overview)
        }
    }

    /// The window scene doesn't present itself at launch, so the first window opens here.
    private func showInitialWindow() {
        guard !NSApp.windows.contains(where: { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true && $0.isVisible }) else { return }
        showMainWindow(section: model.selection)
    }

    private func apply(_ settings: DeckSettings, old: DeckSettings?) {
        statusBar.apply(settings, old: old)
        if old?.general.showInDock != settings.general.showInDock { updateDockPresence() }
        // Setting NSApp.appearance redraws every window, so only when it actually changes.
        if old?.general.appearance != settings.general.appearance {
            switch settings.general.appearance {
            case .system: NSApp.appearance = nil
            case .light: NSApp.appearance = NSAppearance(named: .aqua)
            case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
            }
            // QA only: render the increased-contrast variants without changing system settings.
            switch LaunchOptions.qaAppearance {
            case "highContrastLight": NSApp.appearance = NSAppearance(named: .accessibilityHighContrastAqua)
            case "highContrastDark": NSApp.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
            default: break
            }
        }
        if let old, old.general.launchAtLogin != settings.general.launchAtLogin {
            if let error = LoginItemService.setEnabled(settings.general.launchAtLogin) {
                model.lastError = error
            }
            model.refreshPermissions()
        }
    }

    /// With "Show StatDeck in the Dock" off, the Dock icon (and the app menu) appears only
    /// while the main window or Settings is open. A minimized window counts as open: it lives in the Dock.
    private func updateDockPresence(closing: NSWindow? = nil) {
        let windowOpen = NSApp.windows.contains { window in
            window !== closing
                && (window.identifier?.rawValue.hasPrefix(WindowID.main) == true || Self.isSettingsWindow(window))
                && (window.isVisible || window.isMiniaturized)
        }
        let policy: NSApplication.ActivationPolicy = model.settings.general.showInDock || windowOpen ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // Becoming a regular app while the window is up: bring it forward with the menu bar.
        if policy == .regular && windowOpen { NSApp.activate() }
    }

    private func installObservers() {
        let windows = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSWindow.didMiniaturizeNotification] {
            observers.append(windows.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateDockPresence() }
            })
        }
        observers.append(windows.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated { self?.updateDockPresence(closing: closing) }
        })
        if LaunchOptions.qaHooks {
            // QA only: simulate sleep/wake without sleeping the Mac.
            let center = DistributedNotificationCenter.default()
            observers.append(center.addObserver(forName: Notification.Name("app.statdeck.qa.sleep"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    DeckLog.app.notice("QA: simulated sleep")
                    self?.model.systemWillSleep()
                }
            })
            observers.append(center.addObserver(forName: Notification.Name("app.statdeck.qa.navigate"), object: nil, queue: .main) { [weak self] note in
                let raw = note.object as? String
                MainActor.assumeIsolated {
                    guard let raw, let section = DeckSection(rawValue: raw) else { return }
                    self?.showMainWindow(section: section)
                }
            })
            observers.append(center.addObserver(forName: Notification.Name("app.statdeck.qa.close"), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    for window in NSApp.windows where window.identifier?.rawValue.hasPrefix(WindowID.main) == true { window.performClose(nil) }
                }
            })
            observers.append(center.addObserver(forName: Notification.Name("app.statdeck.qa.menu"), object: nil, queue: .main) { [weak self] note in
                let raw = note.object as? String
                MainActor.assumeIsolated {
                    guard let raw, let kind = InstrumentKind(rawValue: raw) else { self?.statusBar.closeAllPopovers(); return }
                    self?.statusBar.closeAllPopovers()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        self?.statusBar.openFirstPopover(kind: kind)
                    }
                }
            })
            observers.append(center.addObserver(forName: Notification.Name("app.statdeck.qa.appearance"), object: nil, queue: .main) { [weak self] note in
                let raw = note.object as? String
                MainActor.assumeIsolated {
                    guard let raw, let mode = AppearanceMode(rawValue: raw) else { return }
                    self?.model.update { $0.general.appearance = mode }
                }
            })
            observers.append(center.addObserver(forName: Notification.Name("app.statdeck.qa.resize"), object: nil, queue: .main) { note in
                let raw = note.object as? String
                MainActor.assumeIsolated {
                    let parts = (raw ?? "").split(separator: "x").compactMap { Double($0) }
                    guard parts.count == 2, let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true }) else { return }
                    var frame = window.frame
                    frame.origin.y += frame.height - parts[1]
                    frame.size = NSSize(width: parts[0], height: parts[1])
                    window.setFrame(frame, display: true)
                }
            })
            observers.append(center.addObserver(forName: Notification.Name("app.statdeck.qa.wake"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    DeckLog.app.notice("QA: simulated wake")
                    self?.model.systemDidWake()
                }
            })
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.systemWillSleep() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.systemDidWake() }
        })
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.volumesChanged() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.lowPowerModeChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.refreshPermissions()
                self?.model.refreshCalendar()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.statusBar.refresh(force: true) }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.statusBar.refresh(force: true) }
        })
    }

    /// Opens the Settings window, on a category if one is given.
    func showSettings(_ section: DeckSection?) {
        if let section, section.isSettings {
            model.settingsScrollTarget = nil
            model.settingsSelection = section
        }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if let window = NSApp.windows.first(where: Self.isSettingsWindow) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openSettingsAction?()
        }
        NSApp.activate()
    }

    static func isSettingsWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true
    }

    /// Shows a section wherever it lives: monitors in the main window, configuration in Settings.
    func open(_ section: DeckSection) {
        if section.isSettings { showSettings(section) } else { showMainWindow(section: section) }
    }

    func showMainWindow(section: DeckSection) {
        guard !section.isSettings else { return showSettings(section) }
        model.selection = section
        // Take the Dock icon first so the window opens as a normal, frontmost app window.
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindowAction?(id: WindowID.main)
        }
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow(section: model.selection) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateNow }
        isTerminating = true
        statusBar?.closeAllPopovers()
        Task {
            await model.prepareForTermination()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
