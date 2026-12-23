import Foundation

/// How trustworthy or reachable a measurement is on the current Mac.
///
/// StatDeck never fabricates values: anything that is not `.available` must be shown with
/// the attached explanation instead of a number.
public enum Availability: Sendable, Hashable, Codable {
    /// Read directly from a supported interface.
    case available
    /// Derived from a model or indirect signal; the note explains how.
    case estimated(String)
    /// Temporarily missing (device disconnected, first sample, provider error).
    case unavailable(String)
    /// Requires a permission or privilege StatDeck does not currently hold.
    case restricted(String)
    /// This Mac or macOS does not expose the value through a usable interface.
    case unsupported(String)

    public var isUsable: Bool {
        switch self {
        case .available, .estimated: true
        default: false
        }
    }

    public var explanation: String? {
        switch self {
        case .available: nil
        case .estimated(let s), .unavailable(let s), .restricted(let s), .unsupported(let s): s
        }
    }

    public var label: String {
        switch self {
        case .available: String(localized: "Available")
        case .estimated: String(localized: "Estimated")
        case .unavailable: String(localized: "Unavailable")
        case .restricted: String(localized: "Restricted")
        case .unsupported: String(localized: "Not supported")
        }
    }
}

/// A value paired with its availability. `value` is only meaningful when usable.
public struct Measured<Value: Sendable & Hashable>: Sendable, Hashable {
    public var value: Value?
    public var availability: Availability

    public init(_ value: Value?, _ availability: Availability = .available) {
        self.value = availability.isUsable ? value : nil
        self.availability = value == nil && availability == .available
            ? .unavailable(String(localized: "No reading yet."))
            : availability
    }

    public static func unsupported(_ reason: String) -> Measured { Measured(nil, .unsupported(reason)) }
    public static func restricted(_ reason: String) -> Measured { Measured(nil, .restricted(reason)) }
    public static func unavailable(_ reason: String) -> Measured { Measured(nil, .unavailable(reason)) }
}
