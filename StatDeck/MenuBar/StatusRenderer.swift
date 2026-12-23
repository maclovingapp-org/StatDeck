import AppKit
import StatDeckCore

/// Draws status-item content into an image. Widths are derived from the widest possible
/// value for the configured format, never from the current value, so the menu bar does
/// not jitter as numbers change.
@MainActor
enum StatusRenderer {
    struct Style {
        var density: MenuDensity
        var differentiateWithoutColor: Bool
        var increasedContrast: Bool
    }

    static let height: CGFloat = NSStatusBar.system.thickness
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    static let smallValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
    static let labelFont = NSFont.systemFont(ofSize: 8, weight: .bold)
    static let inlineLabelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)

    // In the menu bar's vibrant appearance the secondary, tertiary and quaternary label colours
    // resolve to opaque greys. Status images are templates, where only alpha counts, so those
    // greys would draw at full strength (a "faint" ring track became a solid circle). These
    // derive the level from alpha instead, which works both as a template and in previews.
    // Computed on each use: a stored colour would keep the appearance it was first resolved in.
    static var secondaryInk: NSColor { NSColor.labelColor.withAlphaComponent(0.6) }
    static var tertiaryInk: NSColor { NSColor.labelColor.withAlphaComponent(0.35) }
    static var quaternaryInk: NSColor { NSColor.labelColor.withAlphaComponent(0.22) }

    /// Bar geometry: narrower bars when drawing every core, so an 18-core chip stays compact
    /// (about 2.8 pt per core).
    static func barMetrics(count: Int) -> (width: CGFloat, gap: CGFloat) {
        count > 4 ? (2, 0.8) : (2.8, 1)
    }

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Returns the element width for a display + value pair.
    static func width(display: StatusDisplay, value: StatusValue, style: Style) -> CGFloat {
        let pad: CGFloat = style.density == .compact ? 1 : 3
        let labelWidth = display.showLabel && !value.label.isEmpty ? textWidth(value.label, font: inlineLabelFont) + 3 : 0
        switch display.mode {
        case .icon:
            return 18 + pad * 2 + (value.fraction != nil && display.showLabel ? 0 : 0)
        case .percentage, .text:
            return labelWidth + textWidth(value.widthSample, font: valueFont) + pad * 2
        case .stacked:
            let top = value.secondary != nil && value.secondaryWidthSample != nil
                ? textWidth(value.widthSample, font: smallValueFont)
                : textWidth(value.label.uppercased(), font: labelFont)
            let bottom = value.secondary != nil && value.secondaryWidthSample != nil
                ? textWidth(value.secondaryWidthSample ?? "", font: smallValueFont)
                : textWidth(value.widthSample, font: smallValueFont)
            let arrows: CGFloat = value.isDirectional ? 8 : 0
            let lead = value.secondary != nil && value.secondaryWidthSample != nil && display.showLabel ? textWidth(value.label.uppercased(), font: labelFont) + 4 : 0
            return max(top, bottom) + arrows + lead + pad * 2
        case .bar:
            let count = max(1, value.fractions.isEmpty ? 1 : value.fractions.count)
            let metrics = barMetrics(count: count)
            let bars = CGFloat(count)
            return labelWidth + bars * metrics.width + (bars - 1) * metrics.gap + pad * 2 + 2
        case .dot:
            return labelWidth + 9 + textWidth(value.widthSample, font: valueFont) + pad * 2
        case .arrows:
            return 9 + max(textWidth(value.widthSample, font: smallValueFont), textWidth(value.secondaryWidthSample ?? value.widthSample, font: smallValueFont)) + pad * 2
        case .sparkline, .history:
            return labelWidth + display.width.graphWidth + pad * 2
        case .ring:
            return labelWidth + 16 + pad * 2
        case .analogue:
            return 18 + pad * 2
        }
    }

    static func draw(display: StatusDisplay, value: StatusValue, in rect: NSRect, style: Style) {
        let pad: CGFloat = style.density == .compact ? 1 : 3
        var content = rect.insetBy(dx: pad, dy: 0)
        // Menu-bar items are always monochrome: images are templates that macOS tints to
        // match the menu bar. Shape, position and text carry meaning instead of colour.
        let tint: NSColor = .labelColor
        let secondaryTint: NSColor = .labelColor
        let textColor: NSColor = value.isUnavailable ? tertiaryInk : .labelColor

        if display.showLabel, !value.label.isEmpty, ![.stacked, .icon, .arrows, .analogue].contains(display.mode) {
            let labelWidth = textWidth(value.label, font: inlineLabelFont)
            drawText(value.label, font: inlineLabelFont, color: secondaryInk, x: content.minX, centerY: rect.midY)
            content.origin.x += labelWidth + 3
            content.size.width -= labelWidth + 3
        }

        switch display.mode {
        case .icon:
            if let day = value.calendarDay {
                drawCalendarBadge(day: day, in: NSRect(x: content.minX, y: rect.midY - 8, width: 18, height: 16))
            } else {
                drawSymbol(value.symbolName, in: NSRect(x: content.minX, y: rect.midY - 8, width: 18, height: 16),
                           color: tint, fraction: value.fraction)
            }
        case .percentage, .text:
            drawText(value.primary, font: valueFont, color: textColor, x: content.maxX - textWidth(value.primary, font: valueFont), centerY: rect.midY)
        case .stacked:
            let twoValues = value.secondary != nil && value.secondaryWidthSample != nil
            if twoValues {
                var x = content.minX
                if display.showLabel {
                    drawText(value.label.uppercased(), font: labelFont, color: secondaryInk, x: x, centerY: rect.midY)
                    x += textWidth(value.label.uppercased(), font: labelFont) + 4
                }
                if value.isDirectional {
                    drawArrow(up: true, at: NSPoint(x: x + 3, y: rect.midY + 4.5), color: value.arrowsActive.up ? secondaryTint : quaternaryInk)
                    drawArrow(up: false, at: NSPoint(x: x + 3, y: rect.midY - 4.5), color: value.arrowsActive.down ? tint : quaternaryInk)
                }
                let top = value.isDirectional ? (value.secondary ?? "") : value.primary
                let bottom = value.isDirectional ? value.primary : (value.secondary ?? "")
                drawText(top, font: smallValueFont, color: textColor, x: content.maxX - textWidth(top, font: smallValueFont), centerY: rect.midY + 5)
                drawText(bottom, font: smallValueFont, color: textColor, x: content.maxX - textWidth(bottom, font: smallValueFont), centerY: rect.midY - 5)
            } else {
                let label = value.label.uppercased()
                drawText(label, font: labelFont, color: secondaryInk, x: content.maxX - textWidth(label, font: labelFont), centerY: rect.midY + 5)
                drawText(value.primary, font: smallValueFont, color: textColor, x: content.maxX - textWidth(value.primary, font: smallValueFont), centerY: rect.midY - 5)
            }
        case .bar:
            let fractions = value.fractions.isEmpty ? [value.fraction ?? 0] : value.fractions
            let metrics = barMetrics(count: fractions.count)
            let radius = metrics.width * 0.375
            let barHeight = rect.height - 8
            var x = content.minX + 1
            for fraction in fractions {
                let track = NSRect(x: x, y: rect.minY + 4, width: metrics.width, height: barHeight)
                quaternaryInk.setFill()
                NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
                let fill = NSRect(x: x, y: track.minY, width: metrics.width, height: max(1, barHeight * CGFloat(min(1, max(0, fraction)))))
                NSColor.labelColor.setFill()
                NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
                x += metrics.width + metrics.gap
            }
        case .dot:
            let dot = NSRect(x: content.minX, y: rect.midY - 3.5, width: 7, height: 7)
            tint.setFill()
            if style.differentiateWithoutColor && (value.fraction ?? 0) >= 0.85 {
                // Shape change, not just colour: a diamond for high load.
                let path = NSBezierPath()
                path.move(to: NSPoint(x: dot.midX, y: dot.maxY)); path.line(to: NSPoint(x: dot.maxX, y: dot.midY))
                path.line(to: NSPoint(x: dot.midX, y: dot.minY)); path.line(to: NSPoint(x: dot.minX, y: dot.midY)); path.close(); path.fill()
            } else {
                NSBezierPath(ovalIn: dot).fill()
            }
            drawText(value.primary, font: valueFont, color: textColor, x: content.maxX - textWidth(value.primary, font: valueFont), centerY: rect.midY)
        case .arrows:
            drawArrow(up: true, at: NSPoint(x: content.minX + 3, y: rect.midY + 4.5), color: value.arrowsActive.up ? secondaryTint : quaternaryInk)
            drawArrow(up: false, at: NSPoint(x: content.minX + 3, y: rect.midY - 4.5), color: value.arrowsActive.down ? tint : quaternaryInk)
            let top = value.secondary ?? ""
            drawText(top, font: smallValueFont, color: textColor, x: content.maxX - textWidth(top, font: smallValueFont), centerY: rect.midY + 5)
            drawText(value.primary, font: smallValueFont, color: textColor, x: content.maxX - textWidth(value.primary, font: smallValueFont), centerY: rect.midY - 5)
        case .sparkline:
            let graph = NSRect(x: content.minX, y: rect.minY + 4, width: content.width, height: rect.height - 8)
            drawGraphFrame(graph, increasedContrast: style.increasedContrast)
            drawLine(value.history, in: graph, color: tint, filled: true)
            if !value.secondaryHistory.isEmpty {
                drawLine(value.secondaryHistory, in: graph, color: secondaryTint, filled: false, dashed: true)
            }
        case .history:
            let graph = NSRect(x: content.minX, y: rect.minY + 4, width: content.width, height: rect.height - 8)
            drawGraphFrame(graph, increasedContrast: style.increasedContrast)
            let values = Array(value.history.suffix(Int(graph.width / 2)))
            for (index, v) in values.enumerated() {
                let h = max(1, graph.height * CGFloat(min(1, max(0, v))))
                let column = NSRect(x: graph.maxX - CGFloat(values.count - index) * 2, y: graph.minY, width: 1.5, height: h)
                NSColor.labelColor.setFill()
                column.fill()
            }
        case .ring:
            let ring = NSRect(x: content.minX, y: rect.midY - 7.5, width: 15, height: 15)
            drawRing(fraction: value.fraction ?? 0, in: ring, color: tint)
        case .analogue:
            drawClock(in: NSRect(x: content.minX, y: rect.midY - 8, width: 16, height: 16), date: Date())
        }
    }

    // MARK: Primitives

    static func drawText(_ text: String, font: NSFont, color: NSColor, x: CGFloat, centerY: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: x, y: (centerY - size.height / 2).rounded()), withAttributes: attributes)
    }

    static func drawArrow(up: Bool, at center: NSPoint, color: NSColor) {
        let path = NSBezierPath()
        let w: CGFloat = 3.2, h: CGFloat = 3.2
        if up {
            path.move(to: NSPoint(x: center.x - w, y: center.y - h / 2))
            path.line(to: NSPoint(x: center.x, y: center.y + h / 2 + 0.5))
            path.line(to: NSPoint(x: center.x + w, y: center.y - h / 2))
        } else {
            path.move(to: NSPoint(x: center.x - w, y: center.y + h / 2))
            path.line(to: NSPoint(x: center.x, y: center.y - h / 2 - 0.5))
            path.line(to: NSPoint(x: center.x + w, y: center.y + h / 2))
        }
        path.close()
        color.setFill()
        path.fill()
    }

    static func drawGraphFrame(_ rect: NSRect, increasedContrast: Bool) {
        NSColor.labelColor.withAlphaComponent(increasedContrast ? 0.18 : 0.07).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -1, dy: -1), xRadius: 2.5, yRadius: 2.5).fill()
    }

    static func drawLine(_ values: [Double], in rect: NSRect, color: NSColor, filled: Bool, dashed: Bool = false) {
        guard values.count >= 2 else { return }
        let step = rect.width / CGFloat(StatusHistory.length - 1)
        let start = rect.maxX - CGFloat(values.count - 1) * step
        let path = NSBezierPath()
        for (index, v) in values.enumerated() {
            let point = NSPoint(x: start + CGFloat(index) * step, y: rect.minY + rect.height * CGFloat(min(1, max(0, v))))
            index == 0 ? path.move(to: point) : path.line(to: point)
        }
        if filled {
            let area = path.copy() as! NSBezierPath
            area.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            area.line(to: NSPoint(x: start, y: rect.minY))
            area.close()
            color.withAlphaComponent(0.25).setFill()
            area.fill()
        }
        color.setStroke()
        path.lineWidth = 1.2
        path.lineJoinStyle = .round
        if dashed { path.setLineDash([2, 1.5], count: 2, phase: 0) }
        path.stroke()
    }

    static func drawRing(fraction: Double, in rect: NSRect, color: NSColor) {
        let track = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
        track.lineWidth = 2.5
        quaternaryInk.setStroke()
        track.stroke()
        let clamped = CGFloat(min(1, max(0, fraction)))
        guard clamped > 0 else { return }
        let arc = NSBezierPath()
        arc.appendArc(withCenter: NSPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2 - 1.5,
                      startAngle: 90, endAngle: 90 - 360 * clamped, clockwise: true)
        arc.lineWidth = 2.5
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }

    static func drawSymbol(_ name: String, in rect: NSRect, color: NSColor, fraction: Double?) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        let size = image.size
        let origin = NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        image.draw(in: NSRect(origin: origin, size: size))
    }

    /// A small calendar page with today's day number: a header band over the date.
    static func drawCalendarBadge(day: Int, in rect: NSRect) {
        let page = NSRect(x: rect.midX - 7.5, y: rect.midY - 7, width: 15, height: 14).insetBy(dx: 0.6, dy: 0.6)
        let outline = NSBezierPath(roundedRect: page, xRadius: 3, yRadius: 3)
        outline.lineWidth = 1.2
        NSColor.labelColor.setStroke()
        outline.stroke()
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        NSColor.labelColor.setFill()
        NSRect(x: page.minX, y: page.maxY - 3.6, width: page.width, height: 3.6).fill()
        NSGraphicsContext.restoreGraphicsState()
        let text = "\(day)"
        let font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let body = NSRect(x: page.minX, y: page.minY, width: page.width, height: page.height - 3.6)
        (text as NSString).draw(at: NSPoint(x: (body.midX - size.width / 2).rounded(.toNearestOrEven), y: (body.midY - size.height / 2).rounded() + 0.5),
                                withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
    }

    static func drawClock(in rect: NSRect, date: Date) {
        let face = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
        face.lineWidth = 1.2
        NSColor.labelColor.setStroke()
        face.stroke()
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minute = Double(parts.minute ?? 0), hour = Double((parts.hour ?? 0) % 12) + minute / 60
        func hand(_ angle: Double, length: CGFloat, width: CGFloat) {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: rect.midX, y: rect.midY))
            path.line(to: NSPoint(x: rect.midX + length * CGFloat(sin(angle)), y: rect.midY + length * CGFloat(cos(angle))))
            path.lineWidth = width
            path.lineCapStyle = .round
            path.stroke()
        }
        hand(hour / 12 * 2 * .pi, length: rect.width * 0.26, width: 1.6)
        hand(minute / 60 * 2 * .pi, length: rect.width * 0.38, width: 1.1)
    }
}
