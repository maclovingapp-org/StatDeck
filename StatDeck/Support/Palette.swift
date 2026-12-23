import AppKit
import SwiftUI
import StatDeckCore

/// StatDeck uses the Mac's own colors: the system backgrounds and label colors, the accent
/// color the user chose, and the system's status colors. They follow light, dark and
/// increased-contrast settings by themselves. Blue and orange mark inbound and outbound
/// because they stay distinct under common colour-vision deficiencies, and colour is always
/// paired with a symbol, label or line style.
enum Palette {
    static let accentNS = NSColor.controlAccentColor
    static let blueNS = NSColor.systemBlue
    static let greenNS = NSColor.systemGreen
    static let orangeNS = NSColor.systemOrange
    static let redNS = NSColor.systemRed
    static let purpleNS = NSColor.systemPurple

    static let accent = Color(nsColor: accentNS)
    static let blue = Color(nsColor: blueNS)
    static let green = Color(nsColor: greenNS)
    static let orange = Color(nsColor: orangeNS)
    static let red = Color(nsColor: redNS)
    static let purple = Color(nsColor: purpleNS)

    /// The container card that holds a section and its top bar.
    static let card = Color(nsColor: .controlBackgroundColor)

    static func nsColor(for color: Color) -> NSColor {
        switch color {
        case accent: accentNS
        case blue: blueNS
        case green: greenNS
        case orange: orangeNS
        case red: redNS
        case purple: purpleNS
        default: NSColor(color)
        }
    }

    static let gridLine = Color.primary.opacity(0.08)
    static let baseline = Color.primary.opacity(0.18)

    /// Severity for a 0...1 load where higher is worse.
    static func load(_ fraction: Double) -> Color {
        switch fraction {
        case ..<0.6: accent
        case ..<0.85: orange
        default: red
        }
    }

    static func pressure(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: green
        case .warning: orange
        case .critical: red
        }
    }

    static func temperature(_ celsius: Double) -> Color {
        switch celsius {
        case ..<70: accent
        case ..<90: orange
        default: red
        }
    }

    static func freeSpace(_ freeFraction: Double) -> Color {
        switch freeFraction {
        case ..<0.05: red
        case ..<0.15: orange
        default: green
        }
    }

    static func health(_ status: DiskHealthStatus) -> Color {
        switch status {
        case .good: green
        case .attention: orange
        case .failing: red
        }
    }
}

extension Font {
    /// Changing measurements: the system font with tabular figures, so digits don't jitter.
    static func metric(_ style: Font.TextStyle = .title3, weight: Font.Weight = .medium) -> Font {
        .system(style).weight(weight).monospacedDigit()
    }
}

extension View {
    /// Stable surface for charts and dense data (never glass).
    func instrumentSurface(cornerRadius: CGFloat = 12) -> some View {
        modifier(InstrumentSurface(cornerRadius: cornerRadius))
    }
}

private struct InstrumentSurface: ViewModifier {
    var cornerRadius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.35 : 0.07), lineWidth: contrast == .increased ? 1 : 0.5)
            }
    }
}
