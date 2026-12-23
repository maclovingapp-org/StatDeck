import Foundation

/// User-composable clock text. Only whitelisted tokens in braces are expanded; everything
/// else is literal text, so a template can never inject a format pattern or crash.
///
/// Tokens: {time} {h} {hh} {H} {HH} {mm} {ss} {a} {EEE} {EEEE} {d} {dd} {M} {MM} {MMM} {MMMM}
/// {yy} {yyyy} {w} (week of year) {zone} (abbreviation) {offset} (UTC offset) {city}.
public struct ClockTemplate: Sendable, Hashable {
    public static let tokens: [(token: String, meaning: String)] = [
        ("time", String(localized: "Time in your preferred 12/24-hour style")),
        ("h", String(localized: "Hour, 12-hour")), ("hh", String(localized: "Hour, 12-hour, two digits")),
        ("H", String(localized: "Hour, 24-hour")), ("HH", String(localized: "Hour, 24-hour, two digits")),
        ("mm", String(localized: "Minutes")), ("ss", String(localized: "Seconds")), ("a", String(localized: "AM/PM")),
        ("EEE", String(localized: "Weekday, short")), ("EEEE", String(localized: "Weekday")),
        ("d", String(localized: "Day of month")), ("dd", String(localized: "Day of month, two digits")),
        ("M", String(localized: "Month number")), ("MM", String(localized: "Month number, two digits")),
        ("MMM", String(localized: "Month, short")), ("MMMM", String(localized: "Month")),
        ("yy", String(localized: "Year, two digits")), ("yyyy", String(localized: "Year")),
        ("w", String(localized: "Week of year")), ("zone", String(localized: "Time zone abbreviation")),
        ("offset", String(localized: "UTC offset")), ("city", String(localized: "Clock name")),
    ]

    private static let patterns: [String: String] = [
        "h": "h", "hh": "hh", "H": "H", "HH": "HH", "mm": "mm", "ss": "ss", "a": "a",
        "EEE": "EEE", "EEEE": "EEEE", "d": "d", "dd": "dd", "M": "M", "MM": "MM", "MMM": "MMM", "MMMM": "MMMM",
        "yy": "yy", "yyyy": "yyyy", "w": "w",
    ]

    public var template: String
    public init(_ template: String) { self.template = String(template.prefix(120)) }

    public enum Piece: Sendable, Hashable { case literal(String), token(String) }

    public var pieces: [Piece] {
        var result: [Piece] = []
        var literal = ""
        var index = template.startIndex
        while index < template.endIndex {
            if template[index] == "{", let close = template[index...].firstIndex(of: "}") {
                let name = String(template[template.index(after: index)..<close])
                if Self.patterns[name] != nil || ["time", "zone", "offset", "city"].contains(name) {
                    if !literal.isEmpty { result.append(.literal(literal)); literal = "" }
                    result.append(.token(name))
                    index = template.index(after: close)
                    continue
                }
            }
            literal.append(template[index])
            index = template.index(after: index)
        }
        if !literal.isEmpty { result.append(.literal(literal)) }
        return result
    }

    public var usesSeconds: Bool { pieces.contains(.token("ss")) }

    public func render(date: Date, timeZone: TimeZone, locale: Locale = .current, use24Hour: Bool?, showSeconds: Bool, city: String = "") -> String {
        var output = ""
        for piece in pieces {
            switch piece {
            case .literal(let text): output += text
            case .token("time"):
                var style = Date.FormatStyle(date: .omitted, time: showSeconds ? .standard : .shortened, locale: locale, timeZone: timeZone)
                if let use24Hour {
                    style = Date.FormatStyle(locale: locale, timeZone: timeZone)
                        .hour(use24Hour ? .twoDigits(amPM: .omitted) : .defaultDigits(amPM: .abbreviated))
                        .minute(.twoDigits)
                    if showSeconds { style = style.second(.twoDigits) }
                }
                output += date.formatted(style)
            case .token("zone"):
                output += timeZone.abbreviation(for: date) ?? timeZone.identifier
            case .token("offset"):
                output += Self.offsetString(seconds: timeZone.secondsFromGMT(for: date))
            case .token("city"):
                output += city
            case .token(let name):
                guard let pattern = Self.patterns[name] else { continue }
                let formatter = DateFormatter()
                formatter.locale = locale
                formatter.timeZone = timeZone
                formatter.dateFormat = pattern
                output += formatter.string(from: date)
            }
        }
        return output
    }

    public static func offsetString(seconds: Int) -> String {
        let sign = seconds < 0 ? "−" : "+"
        let total = abs(seconds)
        let hours = total / 3600, minutes = (total % 3600) / 60
        return minutes == 0 ? "UTC\(sign)\(hours)" : String(format: "UTC%@%d:%02d", sign, hours, minutes)
    }

    /// "+5 h", "−3 h 30 m", "same time" relative to a reference zone.
    public static func relativeDifference(from reference: TimeZone, to zone: TimeZone, at date: Date) -> String {
        let delta = zone.secondsFromGMT(for: date) - reference.secondsFromGMT(for: date)
        guard delta != 0 else { return String(localized: "Same time") }
        let sign = delta < 0 ? "−" : "+"
        let total = abs(delta)
        let hours = total / 3600, minutes = (total % 3600) / 60
        return minutes == 0 ? "\(sign)\(hours) h" : "\(sign)\(hours) h \(minutes) m"
    }
}

/// Daylight-saving helpers for warnings and rules.
public enum DaylightSaving {
    public struct Transition: Sendable, Hashable {
        public var date: Date
        public var offsetChange: Int   // seconds; positive = clocks go forward
        public var zone: String
    }

    public static func next(in zone: TimeZone, after date: Date) -> Transition? {
        guard let next = zone.nextDaylightSavingTimeTransition(after: date) else { return nil }
        let before = zone.secondsFromGMT(for: next.addingTimeInterval(-60))
        let after = zone.secondsFromGMT(for: next.addingTimeInterval(60))
        return Transition(date: next, offsetChange: after - before, zone: zone.identifier)
    }
}
