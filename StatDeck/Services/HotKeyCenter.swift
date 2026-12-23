import AppKit
import Carbon.HIToolbox
import StatDeckCore

/// System-wide hotkeys through the Carbon Event Manager. This API needs no Accessibility or
/// Input Monitoring permission because it only receives the registered combinations.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var handlers: [UInt32: () -> Void] = [:]
    private var references: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?
    private static let signature: OSType = 0x53_44_48_4B   // "SDHK"

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let identifier = id.id
            MainActor.assumeIsolated { HotKeyCenter.shared.fire(identifier) }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }

    private func fire(_ id: UInt32) { handlers[id]?() }

    func unregisterAll() {
        for reference in references.values { UnregisterEventHotKey(reference) }
        references.removeAll()
        handlers.removeAll()
    }

    /// Returns false if the combination is already taken by another app.
    @discardableResult
    func register(_ hotKey: HotKey, action: @escaping () -> Void) -> Bool {
        let id = nextID
        nextID += 1
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.modifiers, EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        references[id] = reference
        handlers[id] = action
        return true
    }

    /// Converts an AppKit key event into a HotKey (requires at least one of ⌘⌥⌃).
    static func hotKey(from event: NSEvent) -> HotKey? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !flags.intersection([.command, .option, .control]).isEmpty else { return nil }
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        var display = ""
        if flags.contains(.control) { display += "⌃" }
        if flags.contains(.option) { display += "⌥" }
        if flags.contains(.shift) { display += "⇧" }
        if flags.contains(.command) { display += "⌘" }
        display += (event.charactersIgnoringModifiers ?? "?").uppercased()
        return HotKey(keyCode: UInt32(event.keyCode), modifiers: carbon, display: display)
    }
}
