import StatDeckCore
import SwiftUI

struct TimeAstronomyView: View {
    @Environment(AppModel.self) private var model
    @State private var showZonePicker = false
    @State private var showPlaceSearch = false
    @State private var confirmCalendarAccess = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            DetailScroll {
                clocks(now: context.date)
                HStack(alignment: .top, spacing: 20) {
                    calendarPanel.frame(maxWidth: .infinity, alignment: .topLeading)
                    events.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                worldClocks(now: context.date)
                astronomy(now: context.date)
                daylightSaving(now: context.date)
            }
        }
        .sheet(isPresented: $showZonePicker) { TimeZonePicker().environment(model) }
        .sheet(isPresented: $showPlaceSearch) { LocationSearchSheet().environment(model) }
        .alert(String(localized: "Show upcoming calendar events?"), isPresented: $confirmCalendarAccess) {
            Button(String(localized: "Continue")) {
                model.update { $0.time.showUpcomingEvents = true }
                Task { await model.request(.calendars) }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "macOS will ask you to give StatDeck full access to your calendars, because reading events requires it. StatDeck only reads event titles, times and calendar names to show them here, never changes anything, and nothing leaves your Mac. World clocks and astronomy work without this."))
        }
    }

    // MARK: Menu-bar clocks

    private func clocks(now: Date) -> some View {
        DeckPanel(String(localized: "Menu-bar clocks"), subtitle: String(localized: "Compose clocks from tokens. Anything outside braces is shown as typed."), accessory: {
            Button { addClock() } label: { Label(String(localized: "Add Clock"), systemImage: "plus") }
        }) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(model.settings.time.clocks) { clock in
                    ClockEditor(clock: clock, now: now)
                    if clock.id != model.settings.time.clocks.last?.id { Divider() }
                }
            }
        }
    }

    private func addClock() {
        model.update { settings in
            let clock = ClockConfig(name: String(localized: "Clock \(settings.time.clocks.count + 1)"), template: "{time}")
            settings.time.clocks.append(clock)
            settings.instruments.append(InstrumentConfig(kind: .time, isEnabled: true, display: StatusDisplay(mode: .text), clockID: clock.id))
        }
    }

    // MARK: Calendar

    private var calendarPanel: some View {
        DeckPanel(String(localized: "Calendar")) {
            VStack(alignment: .leading, spacing: 12) {
                CalendarPanel(showsHero: false, showsAgenda: true)
                ViewThatFits(in: .horizontal) {
                    HStack { calendarControls }
                    VStack(alignment: .leading, spacing: 8) { calendarControls }
                }
            }
        }
    }

    @ViewBuilder
    private var calendarControls: some View {
                    Picker(String(localized: "View"), selection: Binding(get: { model.settings.time.calendarMode }, set: { v in model.update { $0.time.calendarMode = v } })) {
                        ForEach(CalendarMode.allCases) { Text($0.displayName).tag($0) }
                    }.fixedSize()
                    Picker(String(localized: "Week starts"), selection: Binding(get: { model.settings.time.firstWeekday ?? 0 },
                                                                                set: { v in model.update { $0.time.firstWeekday = v == 0 ? nil : v } })) {
                        Text(String(localized: "System")).tag(0)
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }.fixedSize()
                    Toggle(String(localized: "Week numbers"), isOn: Binding(get: { model.settings.time.showWeekNumbers }, set: { v in model.update { $0.time.showWeekNumbers = v } }))
                        .toggleStyle(.checkbox)
                        .fixedSize()
    }

    private var events: some View {
        DeckPanel(String(localized: "Upcoming events")) {
            VStack(alignment: .leading, spacing: 10) {
                if !model.settings.time.showUpcomingEvents {
                    Text(String(localized: "Off. Turning this on asks macOS for calendar access; the calendar grid, world clocks and astronomy don't need it."))
                        .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(String(localized: "Show Upcoming Events…")) {
                        if model.permissionStates[.calendars] == .granted { model.update { $0.time.showUpcomingEvents = true } }
                        else { confirmCalendarAccess = true }
                    }
                    .accessibilityIdentifier("time.enableEvents")
                } else if model.permissionStates[.calendars] == .denied || model.permissionStates[.calendars] == .restricted || model.permissionStates[.calendars] == .limited {
                    DeckStateView(state: .denied(String(localized: "StatDeck can't read your calendars. Allow Full Access in System Settings › Privacy & Security › Calendars.")),
                                  action: (String(localized: "Open System Settings"), { model.openSettings(for: .calendars) }))
                    Button(String(localized: "Turn Off Upcoming Events")) { model.update { $0.time.showUpcomingEvents = false } }
                } else {
                    Picker(String(localized: "Show"), selection: Binding(get: { model.settings.time.eventsWindowHours }, set: { v in model.update { $0.time.eventsWindowHours = v } })) {
                        Text(String(localized: "Next 24 hours")).tag(24); Text(String(localized: "Next 48 hours")).tag(48)
                        Text(String(localized: "Next 7 days")).tag(168); Text(String(localized: "Next 14 days")).tag(336)
                    }.fixedSize()
                    if model.calendarEvents.isEmpty {
                        Text(String(localized: "No events in this window.")).font(.body).foregroundStyle(.secondary)
                    }
                    ForEach(model.calendarEvents.prefix(12)) { event in
                        EventRow(event: event)
                    }
                    if !model.calendarSources.isEmpty {
                        DisclosureGroup(String(localized: "Calendars")) {
                            ForEach(model.calendarSources) { source in
                                Toggle(isOn: Binding(
                                    get: { model.settings.time.selectedCalendarIDs.isEmpty || model.settings.time.selectedCalendarIDs.contains(source.id) },
                                    set: { on in
                                        model.update { s in
                                            var ids = s.time.selectedCalendarIDs.isEmpty ? model.calendarSources.map(\.id) : s.time.selectedCalendarIDs
                                            if on { if !ids.contains(source.id) { ids.append(source.id) } } else { ids.removeAll { $0 == source.id } }
                                            s.time.selectedCalendarIDs = ids.count == model.calendarSources.count ? [] : ids
                                        }
                                    })) {
                                    HStack {
                                        Circle().fill(source.color.map { Color(cgColor: $0) } ?? .gray).frame(width: 8, height: 8)
                                        Text(source.title)
                                        Text(source.sourceTitle).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                    }
                    Button(String(localized: "Turn Off Upcoming Events")) { model.update { $0.time.showUpcomingEvents = false } }.buttonStyle(.link)
                }
            }
        }
    }

    // MARK: World clocks

    private func sortedWorldClocks(now: Date) -> [WorldClock] {
        let clocks = model.settings.time.worldClocks
        switch model.settings.time.worldClockSort {
        case .manual: return clocks
        case .offset: return clocks.sorted { (TimeZone(identifier: $0.timeZoneIdentifier)?.secondsFromGMT(for: now) ?? 0) < (TimeZone(identifier: $1.timeZoneIdentifier)?.secondsFromGMT(for: now) ?? 0) }
        case .longitude: return clocks.sorted { ($0.longitude ?? Double(TimeZone(identifier: $0.timeZoneIdentifier)?.secondsFromGMT(for: now) ?? 0) / 240) < ($1.longitude ?? Double(TimeZone(identifier: $1.timeZoneIdentifier)?.secondsFromGMT(for: now) ?? 0) / 240) }
        }
    }

    private func worldClocks(now: Date) -> some View {
        DeckPanel(String(localized: "World clocks"), accessory: {
            HStack {
                Picker(String(localized: "Sort"), selection: Binding(get: { model.settings.time.worldClockSort }, set: { v in model.update { $0.time.worldClockSort = v } })) {
                    ForEach(WorldClockSort.allCases) { Text($0.displayName).tag($0) }
                }.fixedSize()
                Button { showZonePicker = true } label: { Label(String(localized: "Add"), systemImage: "plus") }
                    .accessibilityIdentifier("time.addWorldClock")
            }
        }) {
            if model.settings.time.worldClocks.isEmpty {
                Text(String(localized: "Add cities or colleagues to see their local time. No permissions needed.")).font(.body).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(sortedWorldClocks(now: now)) { clock in
                        WorldClockRow(clock: clock, now: now, use24Hour: model.settings.time.clocks.first?.use24Hour)
                            .contextMenu {
                                Button(String(localized: "Remove"), role: .destructive) { model.update { $0.time.worldClocks.removeAll { $0.id == clock.id } } }
                                Button(model.settings.time.dstWarningZones.contains(clock.timeZoneIdentifier) ? String(localized: "Stop Clock-Change Warnings") : String(localized: "Warn Before Clock Changes")) {
                                    model.update { s in
                                        if let i = s.time.dstWarningZones.firstIndex(of: clock.timeZoneIdentifier) { s.time.dstWarningZones.remove(at: i) }
                                        else { s.time.dstWarningZones.append(clock.timeZoneIdentifier) }
                                    }
                                }
                            }
                    }
                }
            }
        }
    }

    // MARK: Astronomy

    private var astronomyLocation: SavedLocation? { model.settings.astronomyPlace }

    private func astronomy(now: Date) -> some View {
        DeckPanel(String(localized: "Sun and moon"), subtitle: String(localized: "Calculated on this Mac; nothing is downloaded."), accessory: {
            HStack {
                if !model.settings.weather.locations.isEmpty {
                    Picker(String(localized: "Place"), selection: Binding(get: { astronomyLocation?.id ?? UUID() },
                                                                          set: { v in model.update { $0.time.astronomyLocationID = v } })) {
                        ForEach(model.settings.weather.locations) { Text($0.name).tag($0.id) }
                    }.fixedSize()
                }
                Button { showPlaceSearch = true } label: { Label(String(localized: "Add Place"), systemImage: "plus") }
            }
        }) {
            if let place = astronomyLocation {
                AstronomyDetail(place: place, now: now)
            } else {
                DeckStateView(state: .empty(String(localized: "Choose a place to calculate sunrise, sunset, twilight and the moon. Places are shared with Weather, but weather does not need to be turned on.")),
                              action: (String(localized: "Add a Place…"), { showPlaceSearch = true }))
            }
        }
    }

    private func daylightSaving(now: Date) -> some View {
        let zones = [TimeZone.current.identifier] + model.settings.time.dstWarningZones.filter { $0 != TimeZone.current.identifier }
        let transitions = zones.compactMap { id in TimeZone(identifier: id).flatMap { DaylightSaving.next(in: $0, after: now) } }
        return DeckPanel(String(localized: "Clock changes"), subtitle: String(localized: "Daylight-saving transitions for your time zone and zones you chose to watch.")) {
            VStack(alignment: .leading, spacing: 8) {
                if transitions.isEmpty {
                    Text(String(localized: "None of these zones observe daylight saving time.")).font(.body).foregroundStyle(.secondary)
                }
                ForEach(transitions, id: \.zone) { t in
                    let days = Int(ceil(t.date.timeIntervalSince(now) / 86_400))
                    HStack {
                        Image(systemName: t.offsetChange > 0 ? "clock.arrow.circlepath" : "clock.arrow.2.circlepath")
                            .foregroundStyle(days <= 7 ? Palette.orange : .secondary)
                        Text(t.zone.replacingOccurrences(of: "_", with: " "))
                        Spacer()
                        Text(String(localized: "Clocks go \(t.offsetChange > 0 ? String(localized: "forward") : String(localized: "back")) \(abs(t.offsetChange) / 60) min on \(t.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: TimeZone(identifier: t.zone) ?? .current)))"))
                            .font(.body)
                        Text(String(localized: "in \(days) days")).font(.subheadline.monospacedDigit()).foregroundStyle(days <= 7 ? Palette.orange : .secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text(String(localized: "Create a “Days until clock change” rule in Rules to be notified ahead of time."))
                    .font(.subheadline).foregroundStyle(.tertiary)
            }
        }
    }
}

struct ClockEditor: View {
    @Environment(AppModel.self) private var model
    var clock: ClockConfig
    var now: Date
    @State private var showTokens = false

    private func binding<T>(_ keyPath: WritableKeyPath<ClockConfig, T>) -> Binding<T> {
        Binding(get: { clock[keyPath: keyPath] }, set: { value in
            model.update { settings in
                if let index = settings.time.clocks.firstIndex(where: { $0.id == clock.id }) { settings.time.clocks[index][keyPath: keyPath] = value }
            }
        })
    }

    var body: some View {
        let zone = clock.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        let instrument = model.settings.instruments.first { $0.kind == .time && ($0.clockID == clock.id || ($0.clockID == nil && clock.id == model.settings.time.clocks.first?.id)) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(String(localized: "Name"), text: binding(\.name)).textFieldStyle(.roundedBorder).frame(width: 160)
                Toggle(String(localized: "In menu bar"), isOn: Binding(get: { instrument?.isEnabled ?? false }, set: { on in
                    model.update { s in
                        if let i = s.instruments.firstIndex(where: { $0.id == instrument?.id }) { s.instruments[i].isEnabled = on }
                        else { s.instruments.append(InstrumentConfig(kind: .time, isEnabled: on, display: StatusDisplay(mode: .text), clockID: clock.id)) }
                    }
                }))
                .toggleStyle(.switch).controlSize(.small)
                Spacer()
                if model.settings.time.clocks.count > 1 {
                    Button(role: .destructive) {
                        model.update { s in
                            s.time.clocks.removeAll { $0.id == clock.id }
                            s.instruments.removeAll { $0.kind == .time && $0.clockID == clock.id }
                        }
                    } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(String(localized: "Remove clock"))
                }
            }
            HStack(alignment: .firstTextBaseline) {
                TextField(String(localized: "Template"), text: binding(\.template)).textFieldStyle(.roundedBorder).font(.body.monospaced())
                    .accessibilityIdentifier("time.template")
                Button(String(localized: "Tokens")) { showTokens.toggle() }
                    .popover(isPresented: $showTokens) { tokenList.padding(14).frame(width: 340) }
            }
            HStack {
                Toggle(String(localized: "Second line"), isOn: Binding(get: { clock.secondLineTemplate != nil },
                                                                       set: { binding(\.secondLineTemplate).wrappedValue = $0 ? "{zone}" : nil }))
                    .toggleStyle(.checkbox)
                if clock.secondLineTemplate != nil {
                    TextField(String(localized: "Second line"), text: Binding(get: { clock.secondLineTemplate ?? "" }, set: { binding(\.secondLineTemplate).wrappedValue = $0 }))
                        .textFieldStyle(.roundedBorder).font(.body.monospaced())
                }
            }
            HStack(spacing: 16) {
                Picker(String(localized: "Style"), selection: binding(\.style)) { ForEach(ClockStyle.allCases) { Text($0.displayName).tag($0) } }.fixedSize()
                Picker(String(localized: "Hours"), selection: Binding(get: { clock.use24Hour.map { $0 ? 2 : 1 } ?? 0 },
                                                                      set: { binding(\.use24Hour).wrappedValue = $0 == 0 ? nil : $0 == 2 })) {
                    Text(String(localized: "Locale default")).tag(0); Text(String(localized: "12-hour")).tag(1); Text(String(localized: "24-hour")).tag(2)
                }.fixedSize()
                Toggle(String(localized: "Seconds"), isOn: binding(\.showSeconds)).toggleStyle(.checkbox)
                Picker(String(localized: "Time zone"), selection: Binding(get: { clock.timeZoneIdentifier ?? "" }, set: { binding(\.timeZoneIdentifier).wrappedValue = $0.isEmpty ? nil : $0 })) {
                    Text(String(localized: "System")).tag("")
                    ForEach(model.settings.time.worldClocks) { Text($0.label).tag($0.timeZoneIdentifier) }
                }.fixedSize()
            }
            HStack(spacing: 6) {
                Text(String(localized: "Preview")).font(.subheadline).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(ClockTemplate(clock.template).render(date: now, timeZone: zone, use24Hour: clock.use24Hour, showSeconds: clock.showSeconds, city: clock.name))
                    if let second = clock.secondLineTemplate {
                        Text(ClockTemplate(second).render(date: now, timeZone: zone, use24Hour: clock.use24Hour, showSeconds: clock.showSeconds, city: clock.name)).font(.subheadline)
                    }
                }
                .font(.body.monospacedDigit())
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                .accessibilityIdentifier("time.preview")
            }
        }
    }

    private var tokenList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(ClockTemplate.tokens, id: \.token) { item in
                    Button {
                        binding(\.template).wrappedValue += "{\(item.token)}"
                    } label: {
                        HStack {
                            Text(verbatim: "{\(item.token)}").font(.body.monospacedDigit()).frame(width: 80, alignment: .leading)
                            Text(item.meaning).font(.body).foregroundStyle(.secondary)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxHeight: 320)
    }
}

struct EventRow: View {
    var event: CalendarEventItem
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(event.calendarColor.map { Color(cgColor: $0) } ?? Palette.blue).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).lineLimit(1)
                Text(event.isAllDay ? event.start.formatted(.dateTime.weekday().day().month()) + " · " + String(localized: "All day")
                     : event.start.formatted(.dateTime.weekday().hour().minute()) + " – " + event.end.formatted(date: .omitted, time: .shortened))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if event.start > Date() && event.start.timeIntervalSinceNow < 86_400 {
                Text(event.start.relativeDescription).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct AstronomyDetail: View {
    var place: SavedLocation
    var now: Date
    var compact = false

    var body: some View {
        let zone = place.timeZone
        let sun = AstronomyCache.sunTimes(place, on: now)
        let moon = AstronomyCache.moonInfo(place, at: now)
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone)
        func t(_ d: Date?) -> String { d?.formatted(style) ?? "–" }
        func interval(_ i: DateInterval?) -> String { i.map { "\($0.start.formatted(style))–\($0.end.formatted(style))" } ?? "–" }
        let sunNow = Astronomy.sunPosition(at: now, latitude: place.latitude, longitude: place.longitude)
        let moonNow = Astronomy.moonPosition(at: now, latitude: place.latitude, longitude: place.longitude)
        return VStack(alignment: .leading, spacing: 12) {
            if !compact {
                AltitudeGraph(samples: AstronomyCache.altitudeCurve(place, on: now), now: now, timeZone: zone)
                HStack(spacing: 14) {
                    HStack(spacing: 5) { SeriesKeyShape(color: Palette.orange, dashed: false).frame(width: 14, height: 6); Text(String(localized: "Sun")).font(.subheadline) }
                    HStack(spacing: 5) { SeriesKeyShape(color: Palette.purple, dashed: true).frame(width: 14, height: 6); Text(String(localized: "Moon")).font(.subheadline) }
                    Text(String(localized: "Shaded: civil, nautical and astronomical twilight")).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 5) {
                    Label(String(localized: "Sun"), systemImage: "sun.max").font(.body.weight(.semibold)).foregroundStyle(Palette.orange)
                    if sun.isPolarDay { Text(String(localized: "Polar day: the sun does not set.")).font(.body) }
                    if sun.isPolarNight { Text(String(localized: "Polar night: the sun does not rise.")).font(.body) }
                    DetailRow(label: String(localized: "Sunrise"), value: t(sun.sunrise))
                    DetailRow(label: String(localized: "Solar noon"), value: t(sun.solarNoon))
                    DetailRow(label: String(localized: "Sunset"), value: t(sun.sunset))
                    DetailRow(label: String(localized: "Day length"), value: sun.dayLength.map { DeckFormat.duration($0) } ?? "–")
                    if !compact {
                        DetailRow(label: String(localized: "Civil twilight"), value: "\(t(sun.civilDawn)) / \(t(sun.civilDusk))")
                        DetailRow(label: String(localized: "Nautical twilight"), value: "\(t(sun.nauticalDawn)) / \(t(sun.nauticalDusk))")
                        DetailRow(label: String(localized: "Astronomical twilight"), value: "\(t(sun.astronomicalDawn)) / \(t(sun.astronomicalDusk))")
                        DetailRow(label: String(localized: "Golden hour"), value: "\(interval(sun.goldenHourMorning)) · \(interval(sun.goldenHourEvening))")
                        DetailRow(label: String(localized: "Blue hour"), value: "\(interval(sun.blueHourMorning)) · \(interval(sun.blueHourEvening))")
                        DetailRow(label: String(localized: "Altitude now"), value: String(format: "%.1f°", sunNow.altitude))
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Label(moon.phaseName.displayName, systemImage: moon.phaseName.symbolName).font(.body.weight(.semibold)).foregroundStyle(Palette.purple)
                    DetailRow(label: String(localized: "Illumination"), value: DeckFormat.percent(moon.illumination))
                    DetailRow(label: String(localized: "Moonrise"), value: t(moon.moonrise))
                    DetailRow(label: String(localized: "Moonset"), value: t(moon.moonset))
                    if !compact {
                        DetailRow(label: String(localized: "Age"), value: String(localized: "\(moon.ageDays.formatted(.number.precision(.fractionLength(1)))) days"))
                        DetailRow(label: String(localized: "Next full moon"), value: moon.nextFullMoon.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: zone)))
                        DetailRow(label: String(localized: "Next new moon"), value: moon.nextNewMoon.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: zone)))
                        DetailRow(label: String(localized: "Altitude now"), value: String(format: "%.1f°", moonNow.altitude))
                    }
                }
            }
            if !compact {
                Text(String(localized: "Seeing and transparency need an astronomy forecast service; StatDeck's current providers don't supply them, so they are not shown. Cloud cover is in Weather."))
                    .font(.subheadline).foregroundStyle(.tertiary)
            }
        }
    }
}

struct TimeZonePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var label = ""
    @State private var selected: String?

    private var zones: [String] {
        let all = TimeZone.knownTimeZoneIdentifiers
        guard !search.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(search.replacingOccurrences(of: " ", with: "_")) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Add World Clock")).font(.title3.weight(.semibold))
            TextField(String(localized: "Search time zones (e.g. Tokyo)"), text: $search).textFieldStyle(.roundedBorder)
            List(zones, id: \.self, selection: $selected) { zone in
                HStack {
                    Text(zone.replacingOccurrences(of: "_", with: " "))
                    Spacer()
                    Text(TimeZone(identifier: zone).map { ClockTemplate.offsetString(seconds: $0.secondsFromGMT()) } ?? "").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                .tag(zone)
            }
            .frame(height: 260)
            TextField(String(localized: "Label (optional, e.g. a colleague's name)"), text: $label).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(String(localized: "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(String(localized: "Add")) {
                    guard let selected else { return }
                    let city = selected.split(separator: "/").last.map { String($0).replacingOccurrences(of: "_", with: " ") } ?? selected
                    model.update { $0.time.worldClocks.append(WorldClock(label: label.isEmpty ? city : label, timeZoneIdentifier: selected)) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected == nil)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
