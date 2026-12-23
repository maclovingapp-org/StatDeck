import StatDeckCore
import SwiftUI

/// SwiftUI side of `MotionToken`: the one place a token becomes an `Animation`.
extension MotionSpec {
    var animation: Animation {
        switch curve {
        case .spring(let bounce): .spring(duration: duration, bounce: bounce)
        case .easeOut: .easeOut(duration: duration)
        }
    }
}

extension MotionToken {
    /// The animation for this token, honouring Reduce Motion. Read `reduceMotion` from the
    /// environment of the view that animates, not once at the top of the app.
    func animation(reduceMotion: Bool) -> Animation? {
        spec(reduceMotion: reduceMotion)?.animation
    }
}

/// Hover and press washes on plain buttons and rows. Increased contrast gets a stronger wash so
/// the pointer's position stays visible; the default look is unchanged.
enum InteractionWash {
    static func hover(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.12 : 0.05 }
    static func press(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.2 : 0.1 }
}
