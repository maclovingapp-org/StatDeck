import MaclovingOnboarding
import StatDeckCore
import SwiftUI

/// StatDeck's first-run onboarding, built on the shared Macloving template. It shows when setup
/// isn't finished (first launch, or after Reset All Data) and reopens from Help.
@MainActor
enum StatDeckOnboarding {
    /// The layouts offered here. Custom is Balanced plus choosing in Menu Bar, so it isn't a choice.
    static let layouts: [StartingLayout] = [.essential, .balanced, .detailed]

    /// One line each, so all three fit on the page without scrolling.
    static func summary(_ layout: StartingLayout) -> String {
        switch layout {
        case .essential: String(localized: "One Combined instrument for CPU, memory and network.")
        case .balanced: String(localized: "CPU, memory, network and power, each on its own.")
        case .detailed: String(localized: "Every hardware instrument, with faster sampling.")
        case .custom: layout.summary
        }
    }

    static func show(model: AppModel, onFinish: @escaping () -> Void = {}) {
        let draft = OnboardingDraft(settings: model.settings)
        MaclovingOnboarding.show(pages: { pages(draft) }) { _ in
            // Skipping keeps whatever was chosen so far; first launch then starts with Balanced.
            model.completeOnboarding(with: draft.settings)
            onFinish()
        }
    }

    /// Writes every page in light and dark, for review before a release.
    static func writeSnapshots(model: AppModel, to directory: URL) throws -> [URL] {
        let draft = OnboardingDraft(settings: model.settings)
        return try MaclovingOnboarding.writeSnapshots(to: directory) { pages(draft) }
    }

    @OnboardingBuilder
    static func pages(_ draft: OnboardingDraft) -> [OnboardingPage] {
        OnboardingPage.welcome(
            title: String(localized: "Welcome to StatDeck"),
            message: String(localized: "StatDeck shows how your Mac is doing in the menu bar: processor, memory, network, temperatures and battery. Its window keeps the history."),
            items: [
                OnboardingItem(symbol: "gauge.with.dots.needle.33percent", title: String(localized: "Real measurements"),
                               detail: String(localized: "Anything this Mac doesn't report is marked as unavailable, never guessed.")),
                OnboardingItem(symbol: "lock", title: String(localized: "Stays on your Mac"),
                               detail: String(localized: "No account, analytics or tracking.")),
                OnboardingItem(symbol: "leaf", title: String(localized: "Light on your Mac"),
                               detail: String(localized: "StatDeck samples gently and shows its own footprint.")),
            ]
        )
        OnboardingPage.custom(
            id: "layout", title: String(localized: "Choose your menu bar"),
            message: String(localized: "Pick a starting set of instruments. You can change them later in Menu Bar."),
            symbol: OnboardingSymbol("menubar.rectangle")
        ) {
            LayoutChoices(draft: draft)
        }
        OnboardingPage.choices(
            title: String(localized: "Choose how StatDeck starts"),
            symbol: OnboardingSymbol("power", tint: .gray),
            toggles: [
                OnboardingToggle(String(localized: "Open at login"),
                                 detail: String(localized: "StatDeck starts in the menu bar when you log in, without opening its window."),
                                 isOn: Binding(get: { draft.settings.general.launchAtLogin }, set: { draft.settings.general.launchAtLogin = $0 })),
                OnboardingToggle(String(localized: "Show in the Dock"),
                                 detail: String(localized: "When off, StatDeck appears in the Dock only while its window is open."),
                                 isOn: Binding(get: { draft.settings.general.showInDock }, set: { draft.settings.general.showInDock = $0 })),
            ]
        )
        OnboardingPage.done(
            title: String(localized: "Your instruments are in the menu bar"),
            message: String(localized: "They're at the right of the menu bar, next to the clock."),
            items: [
                OnboardingItem(symbol: "cursorarrow.click", title: String(localized: "Click an instrument"),
                               detail: String(localized: "See its details, recent history and the busiest apps.")),
                OnboardingItem(symbol: "macwindow", title: String(localized: "Open StatDeck for everything else"),
                               detail: String(localized: "History, sensors, rules and settings live in the window.")),
                OnboardingItem(symbol: "hand.raised", title: String(localized: "Permissions only when needed"),
                               detail: String(localized: "Weather, calendar events and rule alerts ask when you turn them on.")),
            ],
            finishTitle: String(localized: "Open StatDeck")
        )
    }
}

/// The settings being chosen in the onboarding, applied when it closes.
@MainActor
@Observable
final class OnboardingDraft {
    var settings: DeckSettings

    init(settings: DeckSettings) {
        self.settings = settings
    }

    /// Switches the instruments to a layout's, keeping everything else the person has set up.
    func choose(_ layout: StartingLayout) {
        guard layout != settings.startingLayout else { return }
        var next = DeckSettings.preset(layout)
        next.onboardingCompleted = settings.onboardingCompleted
        next.general = settings.general
        next.units = settings.units
        next.weather = settings.weather
        next.time = settings.time
        next.rules = settings.rules
        next.launchers = settings.launchers
        settings = next
    }
}

private struct LayoutChoices: View {
    @Bindable var draft: OnboardingDraft

    var body: some View {
        VStack(spacing: 8) {
            ForEach(StatDeckOnboarding.layouts) { layout in
                let selected = draft.settings.startingLayout == layout
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                Button { draft.choose(layout) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(layout.displayName).font(.headline)
                                Spacer(minLength: 8)
                                // The instruments this layout puts in the menu bar.
                                HStack(spacing: 7) {
                                    ForEach(DeckSettings.preset(layout).instruments.filter(\.isEnabled)) { instrument in
                                        Image(systemName: instrument.kind.symbolName)
                                            .foregroundStyle(.secondary)
                                            .help(instrument.kind.displayName)
                                    }
                                }
                                .accessibilityHidden(true)
                            }
                            Text(StatDeckOnboarding.summary(layout))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OnboardingStyle.native.groupBackground, in: shape)
                    .overlay(shape.strokeBorder(OnboardingStyle.native.separator.opacity(0.6), lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(layout.displayName). \(StatDeckOnboarding.summary(layout))"))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("onboarding.layout.\(layout.rawValue)")
            }
        }
    }
}
