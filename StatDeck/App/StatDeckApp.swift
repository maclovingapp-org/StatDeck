import AppKit
import MaclovingKit
import MaclovingOnboarding
import StatDeckCore
import SwiftUI

@main
struct StatDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("StatDeck", id: WindowID.main) {
            MainWindowRoot()
                .environment(delegate.model)
                .frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1140, height: 760)
        // The app delegate decides whether a launch shows the window: always when opened,
        // not when macOS starts StatDeck at login (once set up).
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .windowStyle(.hiddenTitleBar)
        .commands { DeckCommands(model: delegate.model) }

        // The native Settings window (⌘,), with its own category sidebar.
        Settings {
            SettingsWindowView()
                .environment(delegate.model)
        }
        .defaultSize(width: 960, height: 660)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
    }
}

enum WindowID {
    static let main = "main"
}

struct DeckCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some Commands {
        // Commands exist from launch, before any window, so this is where the menu-bar
        // instruments get a way to open the windows even if they have never been shown.
        let _ = AppDelegate.current?.openWindowAction = openWindow
        let _ = AppDelegate.current?.openSettingsAction = openSettings
        MaclovingAboutCommand()
        // Settings… (⌘,) comes from the Settings scene and keeps the last category.
        CommandGroup(after: .appInfo) {
            Button(String(localized: "Check for Updates…")) { model.macloving?.updates.checkForUpdates() }
                .disabled(model.macloving == nil)
        }
        CommandGroup(after: .help) {
            Button(MaclovingOnboarding.welcomeTitle) { AppDelegate.current?.showOnboarding() }
            Button(String(localized: "Report a Problem…")) { NSWorkspace.shared.open(URL(string: "https://macloving.app/support")!) }
        }
        CommandGroup(replacing: .newItem) {}
        CommandMenu(String(localized: "Monitoring")) {
            Button(model.isPaused ? String(localized: "Resume Monitoring") : String(localized: "Pause Monitoring")) {
                model.setPaused(!model.isPaused)
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            Button(String(localized: "Refresh Weather")) { model.refreshWeatherNow() }
                .disabled(!model.settings.weather.enabled)
            Button(String(localized: "Reset Network Session Totals")) { model.live.resetSessionTotals() }
        }
        CommandGroup(after: .textEditing) {
            // The filter field is drawn in the top bar, so it doesn't get the system's Find.
            Button(String(localized: "Find")) { model.findRequest += 1 }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(model.selection != .sensors)
        }
        // The sidebar is always visible, so there is no Hide Sidebar item.
        CommandGroup(replacing: .sidebar) {
            ForEach(Array(DeckSection.Group.monitor.sections.enumerated()), id: \.element) { index, section in
                Button(section.title) { show(section) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            Divider()
        }
    }

    private func show(_ section: DeckSection) {
        model.selection = section
        openWindow(id: WindowID.main)
        NSApp.activate()
    }
}
