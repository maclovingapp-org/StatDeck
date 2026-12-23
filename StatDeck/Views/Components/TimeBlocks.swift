import StatDeckCore
import SwiftUI

/// A calendar you can browse and pick days in: a month grid (or a rolling 7/14-day strip)
/// with event dots, and, underneath, the picked day's events, daylight and moon phase.
struct CalendarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Large clock and date above the calendar (used in the menu).
    var showsHero = false
    var showsAgenda = true
    /// Sunrise/sunset and moon phase in the agenda follow the Sun and Moon menu sections.
    var showsSun = true
    var showsMoon = true

    @State private var monthOffset = 0
    @State private var selectedDay: Date?
    @State private var hoveredDay: Date?
    @State private var movingForward = true
    @State private var visibleEvents: [CalendarEventItem] = []

    private var settings: TimeSettings { model.settings.time }
    private var mode: CalendarMode { settings.calendarMode }

    private var calendar: Calendar {
        var c = Calendar.autoupdatingCurrent
        if let first = settings.firstWeekday { c.firstWeekday = first }
        return c
    }

    private var today: Date { calendar.startOfDay(for: Date()) }
    private var selected: Date { selectedDay ?? today }
    private var isShowingToday: Bool { monthOffset == 0 && calendar.isDate(selected, inSameDayAs: today) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsHero { hero }
            if mode == .month { monthHeader } else { rollingHeader }
            grid
            if showsAgenda && agendaHasContent {
                Divider()
                agenda
            }
        }
        .task(id: eventsKey) { reloadEvents() }
    }

    // MARK: Clock

    @ViewBuilder
    private var hero: some View {
        if settings.clocks.first?.showSeconds == true {
            TimelineView(.periodic(from: .now, by: 1)) { heroContent($0.date) }
        } else {
            TimelineView(.everyMinute) { heroContent($0.date) }
        }
    }

    private func heroContent(_ now: Date) -> some View {
        let clock = settings.clocks.first
        let time = ClockTemplate("{time}").render(date: now, timeZone: .current, use24Hour: clock?.use24Hour, showSeconds: clock?.showSeconds ?? false)
        return HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: time)
                    .font(.title.weight(.semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                    .font(.body).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(String(localized: "Week \(calendar.component(.weekOfYear, from: now))")).font(.body.weight(.medium))
                Text(verbatim: TimeZone.current.abbreviation(for: now) ?? "").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("calendar.clock")
    }

    // MARK: Header

    private var monthHeader: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(0..<12, id: \.self) { index in
                    Button(calendar.standaloneMonthSymbols[index]) { jump(toMonth: index + 1) }
                }
                Divider()
                Button(String(localized: "Previous Year")) { go(by: -12) }
                Button(String(localized: "Next Year")) { go(by: 12) }
            } label: {
                HStack(spacing: 5) {
                    Text(monthStart.formatted(.dateTime.month(.wide))).fontWeight(.semibold).foregroundStyle(.primary)
                    Text(monthStart.formatted(.dateTime.year())).foregroundStyle(.secondary)
                    Image(systemName: "chevron.down").font(.subheadline.weight(.bold)).foregroundStyle(.tertiary)
                }
                .font(.title3)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(String(localized: "Jump to a month"))
            .accessibilityLabel(monthStart.formatted(.dateTime.month(.wide).year()))
            .accessibilityHint(String(localized: "Choose a month to show"))
            Spacer(minLength: 4)
            if !isShowingToday {
                Button(String(localized: "Today")) { goToToday() }
                    .buttonStyle(.bordered).controlSize(.small)
                    .transition(.opacity)
                    .accessibilityIdentifier("calendar.today")
            }
            HStack(spacing: 2) {
                navButton("chevron.left", String(localized: "Previous month"), id: "calendar.previous") { go(by: -1) }
                navButton("chevron.right", String(localized: "Next month"), id: "calendar.next") { go(by: 1) }
            }
        }
    }

    private func navButton(_ symbol: String, _ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private var rollingHeader: some View {
        Text(mode.displayName).font(.title3.weight(.semibold))
    }

    // MARK: Grid

    private var grid: some View {
        let weeks = self.weeks
        return VStack(spacing: 4) {
            HStack(spacing: 0) {
                if settings.showWeekNumbers { Color.clear.frame(width: 24, height: 1) }
                ForEach(Array((weeks.first ?? []).enumerated()), id: \.offset) { _, day in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: day) - 1])
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(calendar.isDateInWeekend(day) ? .tertiary : .secondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            ZStack {
                VStack(spacing: 2) {
                    ForEach(weeks, id: \.self) { week in
                        HStack(spacing: 0) {
                            if settings.showWeekNumbers {
                                Text(verbatim: "\(calendar.component(.weekOfYear, from: week[0]))")
                                    .font(.subheadline).monospacedDigit().foregroundStyle(.tertiary)
                                    .frame(width: 24)
                                    .accessibilityLabel(String(localized: "Week \(calendar.component(.weekOfYear, from: week[0]))"))
                            }
                            ForEach(week, id: \.self) { dayCell($0) }
                        }
                    }
                }
                .id(monthStart)
                .transition(monthTransition)
            }
            .clipped()
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let forward = layoutDirection == .rightToLeft ? -1 : 1
            let delta = switch press.key {
            case .leftArrow: -forward
            case .rightArrow: forward
            case .upArrow: -7
            default: 7
            }
            if let day = calendar.date(byAdding: .day, value: delta, to: selected) { select(day) }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Calendar"))
    }

    /// With Reduce Motion the month crossfades (`MotionToken.page` becomes a short fade) instead
    /// of sliding.
    private var monthTransition: AnyTransition {
        guard MotionToken.page.allowsTravel(reduceMotion: reduceMotion) else { return .opacity }
        let leading: Edge = layoutDirection == .rightToLeft ? .trailing : .leading
        let trailing: Edge = layoutDirection == .rightToLeft ? .leading : .trailing
        return .asymmetric(insertion: .move(edge: movingForward ? trailing : leading).combined(with: .opacity),
                           removal: .move(edge: movingForward ? leading : trailing).combined(with: .opacity))
    }

    private func dayCell(_ day: Date) -> some View {
        let isToday = calendar.isDate(day, inSameDayAs: today)
        let isSelected = calendar.isDate(day, inSameDayAs: selected)
        let inMonth = mode != .month || calendar.isDate(day, equalTo: monthStart, toGranularity: .month)
        let isHovered = hoveredDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let dots = eventColors(on: day)
        let number: AnyShapeStyle = isToday ? AnyShapeStyle(.white) : inMonth ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary)
        return Button { select(day) } label: {
            VStack(spacing: 3) {
                Text(day.formatted(.dateTime.day()))
                    .font(.body.weight(isToday || isSelected ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(number)
                    .frame(width: 28, height: 28)
                    .background {
                        if isToday {
                            Circle().fill(Palette.accent)
                        } else if isSelected {
                            Circle().fill(Palette.accent.opacity(0.14)).overlay(Circle().strokeBorder(Palette.accent, lineWidth: 1.5))
                        } else if isHovered {
                            Circle().fill(Color.primary.opacity(0.07))
                        }
                    }
                    .overlay {
                        // Today stays filled; a ring outside it shows when today is also picked after browsing.
                        if isToday && isSelected && selectedDay != nil {
                            Circle().strokeBorder(Palette.blue.opacity(0.45), lineWidth: 1.5).padding(-3)
                        }
                    }
                HStack(spacing: 2) {
                    ForEach(Array(dots.enumerated()), id: \.offset) { _, color in
                        Circle().fill(color).frame(width: 4, height: 4)
                    }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredDay = day } else if isHovered { hoveredDay = nil }
        }
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted)
                            + (isToday ? ", " + String(localized: "today") : "")
                            + (dots.isEmpty ? "" : ", " + String(localized: "has events")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Agenda

    /// With the clock above, today's agenda is only worth showing when it has something in it;
    /// another picked day always shows at least its date.
    private var agendaHasContent: Bool {
        !(showsHero && calendar.isDate(selected, inSameDayAs: today))
            || model.calendarEventsAvailable || showsMoon || (showsSun && !model.settings.weather.locations.isEmpty)
    }

    private var agenda: some View {
        let day = selected
        let events = visibleEvents.filter { overlaps($0, day) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(dayTitle(day)).font(.headline)
                // The clock above already shows today's date.
                if !(showsHero && calendar.isDateInToday(day)) {
                    Text(daySubtitle(day)).font(.body).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    }
                } label: {
                    Image(systemName: "calendar")
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Open Calendar"))
                .accessibilityLabel(String(localized: "Open Calendar"))
            }
            .accessibilityIdentifier("calendar.agenda.title")
            dayFacts(day)
            if model.calendarEventsAvailable {
                if events.isEmpty {
                    Text(String(localized: "No events")).font(.body).foregroundStyle(.secondary)
                } else {
                    ForEach(events.prefix(6)) { AgendaEventRow(event: $0, day: day, calendar: calendar) }
                    if events.count > 6 {
                        Text(String(localized: "\(events.count - 6) more in Calendar")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Daylight at the astronomy place and the moon phase for the picked day.
    @ViewBuilder
    private func dayFacts(_ day: Date) -> some View {
        if showsSun || showsMoon { dayFactsRow(day) }
    }

    private func dayFactsRow(_ day: Date) -> some View {
        let midday = calendar.date(byAdding: .hour, value: 12, to: day) ?? day
        let moon = Astronomy.moonPhase(at: midday)
        let place = model.settings.astronomyPlace
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { facts(place: place, midday: midday, moon: moon) }
            VStack(alignment: .leading, spacing: 4) { facts(place: place, midday: midday, moon: moon) }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func facts(place: SavedLocation?, midday: Date, moon: (phase: Double, illumination: Double, name: MoonPhaseName)) -> some View {
        if showsSun, let place {
            let sun = AstronomyCache.sunTimes(place, on: midday)
            let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: place.timeZone)
            if let rise = sun.sunrise, let set = sun.sunset {
                Label("\(rise.formatted(style)) – \(set.formatted(style))", systemImage: "sun.horizon")
                    .help(String(localized: "Sunrise and sunset in \(place.name), \(DeckFormat.duration(set.timeIntervalSince(rise))) of daylight"))
            }
        }
        if showsMoon {
            Label("\(moon.name.displayName) · \(DeckFormat.percent(moon.illumination))", systemImage: moon.name.symbolName)
        }
    }

    private func dayTitle(_ day: Date) -> String {
        if calendar.isDateInToday(day) { return String(localized: "Today") }
        if calendar.isDateInTomorrow(day) { return String(localized: "Tomorrow") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.weekday(.wide))
    }

    private func daySubtitle(_ day: Date) -> String {
        let date = day.formatted(.dateTime.day().month(.wide))
        if calendar.isDateInToday(day) || calendar.isDateInTomorrow(day) || calendar.isDateInYesterday(day) {
            return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        let days = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return date + " · " + formatter.localizedString(from: DateComponents(day: days))
    }

    // MARK: Navigation

    private var monthStart: Date {
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: Date()))!
        return calendar.date(byAdding: .month, value: monthOffset, to: start)!
    }

    private func go(by months: Int) {
        guard months != 0 else { return }
        movingForward = months > 0
        withAnimation(MotionToken.page.animation(reduceMotion: reduceMotion)) {
            monthOffset += months
            let start = monthStart
            selectedDay = calendar.isDate(today, equalTo: start, toGranularity: .month) ? nil : start
        }
    }

    private func goToToday() {
        movingForward = monthOffset < 0
        withAnimation(MotionToken.page.animation(reduceMotion: reduceMotion)) {
            monthOffset = 0
            selectedDay = nil
        }
    }

    private func jump(toMonth month: Int) {
        var components = calendar.dateComponents([.year], from: monthStart)
        components.month = month
        components.day = 1
        guard let target = calendar.date(from: components) else { return }
        go(by: calendar.dateComponents([.month], from: monthStart, to: target).month ?? 0)
    }

    private func select(_ date: Date) {
        let day = calendar.startOfDay(for: date)
        switch mode {
        case .month:
            guard !calendar.isDate(day, equalTo: monthStart, toGranularity: .month) else {
                selectedDay = calendar.isDate(day, inSameDayAs: today) ? nil : day
                return
            }
            let target = calendar.date(from: calendar.dateComponents([.year, .month], from: day)) ?? day
            let months = calendar.dateComponents([.month], from: monthStart, to: target).month ?? 0
            movingForward = months > 0
            withAnimation(MotionToken.page.animation(reduceMotion: reduceMotion)) {
                monthOffset += months
                selectedDay = calendar.isDate(day, inSameDayAs: today) ? nil : day
            }
        case .rolling7, .rolling14:
            // The strip is fixed; stay within it.
            guard let first = weeks.first?.first, let last = weeks.last?.last, day >= first, day <= last else { return }
            selectedDay = calendar.isDate(day, inSameDayAs: today) ? nil : day
        }
    }

    // MARK: Data

    private var weeks: [[Date]] {
        let start: Date
        let dayCount: Int
        switch mode {
        case .month:
            let weekday = calendar.component(.weekday, from: monthStart)
            let lead = (weekday - calendar.firstWeekday + 7) % 7
            start = calendar.date(byAdding: .day, value: -lead, to: monthStart)!
            dayCount = 42   // always six rows, so the menu keeps its height from month to month
        case .rolling7, .rolling14:
            let weekday = calendar.component(.weekday, from: today)
            let lead = (weekday - calendar.firstWeekday + 7) % 7
            start = calendar.date(byAdding: .day, value: -lead, to: today)!
            dayCount = mode == .rolling7 ? 7 : 14
        }
        let days = (0..<dayCount).map { calendar.date(byAdding: .day, value: $0, to: start)! }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
    }

    private var eventsKey: String {
        let first = weeks.first?.first?.timeIntervalSince1970 ?? 0
        return "\(first)|\(model.calendarEventsAvailable)|\(settings.selectedCalendarIDs.joined(separator: ","))|\(model.calendarEvents.count)"
    }

    private func reloadEvents() {
        guard let first = weeks.first?.first, let last = weeks.last?.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last) else { return }
        visibleEvents = model.calendarEvents(from: first, to: end)
    }

    private func overlaps(_ event: CalendarEventItem, _ day: Date) -> Bool {
        guard let end = calendar.date(byAdding: .day, value: 1, to: day) else { return false }
        return event.start < end && event.end > day
    }

    /// Up to three dots per day, one per calendar, in that calendar's colour.
    private func eventColors(on day: Date) -> [Color] {
        var seen: [String] = []
        var colors: [Color] = []
        for event in visibleEvents where overlaps(event, day) && !seen.contains(event.calendarTitle) {
            seen.append(event.calendarTitle)
            colors.append(event.calendarColor.map { Color(cgColor: $0) } ?? Palette.blue)
            if colors.count == 3 { break }
        }
        return colors
    }
}

/// One event in the picked day's agenda.
private struct AgendaEventRow: View {
    var event: CalendarEventItem
    var day: Date
    var calendar: Calendar

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(event.calendarColor.map { Color(cgColor: $0) } ?? Palette.blue)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).lineLimit(1)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if event.isAllDay {
            parts.append(String(localized: "All day"))
        } else {
            let startsToday = calendar.isDate(event.start, inSameDayAs: day)
            let endsToday = calendar.isDate(event.end, inSameDayAs: day)
            switch (startsToday, endsToday) {
            case (true, true): parts.append("\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))")
            case (true, false): parts.append(String(localized: "From \(event.start.formatted(date: .omitted, time: .shortened))"))
            case (false, true): parts.append(String(localized: "Until \(event.end.formatted(date: .omitted, time: .shortened))"))
            case (false, false): parts.append(String(localized: "All day"))
            }
        }
        if let location = event.location, !location.isEmpty { parts.append(location) }
        return parts.joined(separator: " · ")
    }
}

struct WorldClockRow: View {
    var clock: WorldClock
    var now: Date
    var use24Hour: Bool?

    var body: some View {
        let zone = TimeZone(identifier: clock.timeZoneIdentifier) ?? .current
        let hour = Calendar.current.dateComponents(in: zone, from: now).hour ?? 12
        HStack(spacing: 10) {
            Image(systemName: (6..<18).contains(hour) ? "sun.max" : "moon").foregroundStyle((6..<18).contains(hour) ? Palette.orange : Palette.purple).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(clock.label).fontWeight(.medium)
                Text("\(zone.abbreviation(for: now) ?? "") · \(ClockTemplate.offsetString(seconds: zone.secondsFromGMT(for: now))) · \(ClockTemplate.relativeDifference(from: .current, to: zone, at: now))")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(ClockTemplate("{time}").render(date: now, timeZone: zone, use24Hour: use24Hour, showSeconds: false))
                    .font(.metric(.title3))
                Text(now.formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated).day().month(.abbreviated))).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Sun and moon altitude across the local day, with horizon and twilight bands.
struct AltitudeGraph: View {
    var samples: [AltitudeSample]
    var now: Date
    var timeZone: TimeZone

    var body: some View {
        Canvas { context, size in
            guard let first = samples.first?.date, let last = samples.last?.date, last > first else { return }
            let span = last.timeIntervalSince(first)
            func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(first) / span) * size.width }
            func y(_ altitude: Double) -> CGFloat { size.height / 2 - CGFloat(altitude / 90) * (size.height / 2 - 4) }
            // Twilight bands below the horizon.
            for (depth, opacity) in [(-6.0, 0.10), (-12.0, 0.07), (-18.0, 0.05)] {
                context.fill(Path(CGRect(x: 0, y: y(0), width: size.width, height: y(depth) - y(0))), with: .color(Palette.purple.opacity(opacity)))
            }
            var horizon = Path()
            horizon.move(to: CGPoint(x: 0, y: y(0)))
            horizon.addLine(to: CGPoint(x: size.width, y: y(0)))
            context.stroke(horizon, with: .color(Palette.baseline), lineWidth: 1)
            for (key, color, dashed) in [(\AltitudeSample.sun, Palette.orange, false), (\AltitudeSample.moon, Palette.purple, true)] {
                var path = Path()
                for (index, sample) in samples.enumerated() {
                    let point = CGPoint(x: x(sample.date), y: y(sample[keyPath: key]))
                    index == 0 ? path.move(to: point) : path.addLine(to: point)
                }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dashed ? [4, 3] : []))
            }
            if now >= first && now <= last {
                var marker = Path()
                marker.move(to: CGPoint(x: x(now), y: 0))
                marker.addLine(to: CGPoint(x: x(now), y: size.height))
                context.stroke(marker, with: .color(.primary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        }
        .frame(height: 120)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Sun and moon altitude today"))
        .accessibilityValue(summary)
    }

    private var summary: String {
        guard let sunPeak = samples.max(by: { $0.sun < $1.sun }), let moonPeak = samples.max(by: { $0.moon < $1.moon }) else { return "" }
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        return String(localized: "Sun peaks at \(Int(sunPeak.sun)) degrees at \(sunPeak.date.formatted(style)). Moon peaks at \(Int(moonPeak.moon)) degrees at \(moonPeak.date.formatted(style)).")
    }
}
