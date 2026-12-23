import Foundation

/// StatDeck's one set of motion values. Every authored animation in the app names one of these
/// tokens, so the same kind of interaction moves the same way everywhere. The app maps a
/// `MotionSpec` to a SwiftUI `Animation`; the values and the Reduce Motion policy live here so
/// they are tested without a UI.
///
/// Values follow Apple's feel: everything here is tap- or data-driven (nothing is thrown), so
/// springs are critically damped (`bounce: 0`) and responses sit around 0.3 s. Springs retarget
/// from the current on-screen value, so a new sample or a second click mid-animation continues
/// smoothly instead of restarting.
public enum MotionToken: String, CaseIterable, Sendable {
    /// Pointer hover washes on buttons and rows: a quick fade, never a spring.
    case hover
    /// Liquid Glass controls entering or leaving a glass container (top-bar controls, the
    /// chart's value inspector).
    case reveal
    /// Gauge rings following a new reading.
    case gauge
    /// Content that slides across a distance, such as the calendar changing month.
    case page
    /// Scrolling a page to a panel that Settings search revealed.
    case scroll
}

/// How one token animates.
public struct MotionSpec: Equatable, Sendable {
    public enum Curve: Equatable, Sendable {
        /// `Animation.spring(duration:bounce:)`; `bounce: 0` is critically damped.
        case spring(bounce: Double)
        /// `Animation.easeOut(duration:)`, for fades and Reduce Motion substitutes.
        case easeOut
    }

    public var curve: Curve
    public var duration: Double

    public init(_ curve: Curve, duration: Double) {
        self.curve = curve
        self.duration = duration
    }

    /// The Reduce Motion substitute for movement: a short fade with no bounce.
    public static let reducedCrossfade = MotionSpec(.easeOut, duration: 0.15)
}

extension MotionToken {
    /// The full-motion value.
    public var spec: MotionSpec {
        switch self {
        case .hover: MotionSpec(.easeOut, duration: 0.12)
        case .reveal: MotionSpec(.spring(bounce: 0), duration: 0.35)
        case .gauge: MotionSpec(.spring(bounce: 0), duration: 0.5)
        case .page: MotionSpec(.spring(bounce: 0), duration: 0.3)
        case .scroll: MotionSpec(.spring(bounce: 0), duration: 0.4)
        }
    }

    /// What the token becomes with Reduce Motion on: substitute rather than remove where a
    /// change still needs feedback, and stop motion that travels or plays by itself.
    public var reduced: ReducedMotion {
        switch self {
        // A fade is not vestibular motion; keep it.
        case .hover: .same
        // Glass still materialises, briefly and without travel.
        case .reveal: .crossfade
        // Gauges jump to the new reading ("Gauges and popovers stop animating").
        case .gauge: .instant
        // A month change becomes a short crossfade instead of a slide.
        case .page: .crossfade
        // Scrolling jumps straight to the panel.
        case .scroll: .instant
        }
    }

    /// Whether views using this token should travel (slide or offset) at all.
    public func allowsTravel(reduceMotion: Bool) -> Bool {
        !reduceMotion || reduced == .same
    }

    /// The value to animate with, or `nil` for no animation.
    public func spec(reduceMotion: Bool) -> MotionSpec? {
        guard reduceMotion else { return spec }
        switch reduced {
        case .same: return spec
        case .crossfade: return .reducedCrossfade
        case .instant: return nil
        }
    }
}

public enum ReducedMotion: Equatable, Sendable {
    case same, crossfade, instant
}
