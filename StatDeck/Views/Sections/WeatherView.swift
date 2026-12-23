import StatDeckCore
import SwiftUI

struct WeatherView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedID: UUID?
    @State private var showSearch = false

    var body: some View {
        DetailScroll {
            if !model.settings.weather.enabled {
                intro
            } else {
                locationBar
                if let location = selectedLocation {
                    WeatherDetail(location: location)
                } else {
                    DeckStateView(state: .empty(String(localized: "Add a place to see its weather. You can search by city name; Location access is optional.")),
                                  action: (String(localized: "Add a Place…"), { showSearch = true }))
                }
                units
            }
        }
        .sheet(isPresented: $showSearch) { LocationSearchSheet().environment(model) }
    }

    private var selectedLocation: SavedLocation? {
        let locations = model.weatherLocations
        return locations.first { $0.id == selectedID } ?? locations.first
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(String(localized: "Weather is off"), systemImage: "cloud.sun").font(.title3.weight(.semibold))
            Text(String(localized: "When you turn weather on, StatDeck asks Open-Meteo (open-meteo.com) for the forecast at the places you add, sending only each place's latitude and longitude over HTTPS. U.S. locations also query the National Weather Service for severe-weather alerts. Searching for a place sends the text you type to Open-Meteo's geocoding service."))
                .fixedSize(horizontal: false, vertical: true)
            Text(String(localized: "No account, key or Location access is needed. Forecasts refresh about every 30 minutes and are cached on this Mac."))
                .foregroundStyle(.secondary)
            Button {
                model.update { $0.weather.enabled = true; $0.modules[.weather]?.enabled = true }
                showSearch = true
            } label: {
                Text(String(localized: "Turn On Weather and Add a Place…"))
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityIdentifier("weather.enable")
        }
        .padding(24)
        .instrumentSurface()
    }

    private var locationBar: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.weatherLocations) { location in
                        let selected = location.id == (selectedLocation?.id)
                        Button {
                            selectedID = location.id
                        } label: {
                            HStack(spacing: 4) {
                                if location.isCurrentLocation { Image(systemName: "location.fill").font(.subheadline) }
                                Text(location.name)
                            }
                            .padding(.horizontal, 4)
                        }
                        .buttonStyle(.bordered)
                        .tint(selected ? Palette.accent : nil)
                        .contextMenu {
                            if !location.isCurrentLocation {
                                Button(String(localized: "Remove"), role: .destructive) {
                                    model.update { $0.weather.locations.removeAll { $0.id == location.id } }
                                }
                                Button(String(localized: "Move to Front")) {
                                    model.update { s in
                                        if let i = s.weather.locations.firstIndex(where: { $0.id == location.id }) {
                                            s.weather.locations.insert(s.weather.locations.remove(at: i), at: 0)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Button { showSearch = true } label: { Label(String(localized: "Add Place"), systemImage: "plus") }
                .accessibilityIdentifier("weather.addPlace")
            Button { model.refreshWeatherNow() } label: { Label(String(localized: "Refresh"), systemImage: "arrow.clockwise") }
                .labelStyle(.iconOnly)
                .help(String(localized: "Refresh now (respects the provider's rate limits)"))
        }
    }

    private var units: some View {
        DeckPanel(String(localized: "Weather preferences")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(String(localized: "Also show weather for my current location (asks for Location access)"), isOn: Binding(
                    get: { model.settings.weather.useCurrentLocation },
                    set: { value in
                        model.update { $0.weather.useCurrentLocation = value }
                        if value, model.permissionStates[.location] == .notRequested { Task { await model.request(.location) } }
                    }))
                if model.settings.weather.useCurrentLocation, model.permissionStates[.location] == .denied {
                    AvailabilityNote(availability: .restricted(String(localized: "Location access was denied, so only the places you added are shown. You can allow it in System Settings › Privacy & Security › Location Services.")))
                }
                HStack(spacing: 18) {
                    Picker(String(localized: "Temperature"), selection: Binding(get: { model.settings.units.temperature }, set: { v in model.update { $0.units.temperature = v } })) {
                        Text("°C").tag(TemperatureUnit.celsius); Text("°F").tag(TemperatureUnit.fahrenheit)
                    }.fixedSize()
                    Picker(String(localized: "Wind"), selection: Binding(get: { model.settings.weather.windUnit }, set: { v in model.update { $0.weather.windUnit = v } })) {
                        ForEach(WeatherSettings.WindUnit.allCases) { Text($0.displayName).tag($0) }
                    }.fixedSize()
                    Picker(String(localized: "Precipitation"), selection: Binding(get: { model.settings.weather.precipitationUnit }, set: { v in model.update { $0.weather.precipitationUnit = v } })) {
                        ForEach(WeatherSettings.PrecipitationUnit.allCases) { Text($0.displayName).tag($0) }
                    }.fixedSize()
                    Picker(String(localized: "Pressure"), selection: Binding(get: { model.settings.weather.pressureUnit }, set: { v in model.update { $0.weather.pressureUnit = v } })) {
                        ForEach(WeatherSettings.PressureUnit.allCases) { Text($0.displayName).tag($0) }
                    }.fixedSize()
                }
                HStack {
                    Button(String(localized: "Turn Off Weather")) { model.update { $0.weather.enabled = false } }
                    Button(String(localized: "Clear Cached Forecasts")) { Task { await model.clearWeatherCache() } }
                }
            }
        }
    }
}

struct WeatherDetail: View {
    @Environment(AppModel.self) private var model
    var location: SavedLocation

    var body: some View {
        let f = UnitFormatter(units: model.settings.units)
        let snapshot = model.live.weather
        let report = snapshot?.reports[location.id]
        let state = snapshot?.states[location.id]
        VStack(alignment: .leading, spacing: 22) {
            stateBanner(report: report, state: state)
            if let report {
                current(report, f)
                hourly(report, f)
                daily(report, f)
                alerts(report)
                attribution(report)
            } else if state == nil || state == .loading || state == .idle {
                DeckStateView(state: .loading)
            }
        }
    }

    @ViewBuilder
    private func stateBanner(report: WeatherReport?, state: WeatherFetchState?) -> some View {
        switch state {
        case .rateLimited(let retry):
            AvailabilityNote(availability: .unavailable(String(localized: "The weather provider asked StatDeck to slow down. Next attempt \(retry.relativeDescription).")))
        case .failed(let message):
            AvailabilityNote(availability: .unavailable(report == nil ? message : String(localized: "Showing the last forecast. Refresh failed: \(message)")))
        case .notConfigured(let message):
            AvailabilityNote(availability: .unsupported(message))
        default:
            if let report, report.isStale(now: Date()) {
                AvailabilityNote(availability: .unavailable(String(localized: "This forecast is out of date (updated \(report.fetchedAt.relativeDescription)).")))
            }
        }
    }

    private func current(_ report: WeatherReport, _ f: UnitFormatter) -> some View {
        let c = report.current
        let today = report.daily.first
        let w = model.settings.weather
        return HStack(alignment: .top, spacing: 28) {
            WeatherSymbol(condition: c.condition, isDay: c.isDay)
                .font(.system(size: 52))
                .frame(width: 70)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(location.name + (location.region.map { ", \($0)" } ?? "")).font(.headline)
                Text(f.weatherTemperature(c.temperature)).font(.metric(.title, weight: .light))
                Text(c.condition.displayName).font(.title3)
                HStack(spacing: 10) {
                    if let feels = c.apparentTemperature { Text(String(localized: "Feels like \(f.weatherTemperature(feels))")) }
                    if let today { Text(String(localized: "H \(f.weatherTemperature(today.high))  L \(f.weatherTemperature(today.low))")) }
                }
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 5) {
                GridRow { DetailRow(label: String(localized: "Humidity"), value: c.humidity.map { "\(Int($0))%" } ?? "–")
                    DetailRow(label: String(localized: "Dew point"), value: c.dewPoint.map { f.weatherTemperature($0) } ?? "–") }
                GridRow { DetailRow(label: String(localized: "Wind"), value: windText(c.windSpeed, c.windDirection, f, w))
                    DetailRow(label: String(localized: "Gusts"), value: f.wind(c.windGust, unit: w.windUnit)) }
                GridRow { DetailRow(label: String(localized: "Pressure"), value: f.pressure(c.pressure, unit: w.pressureUnit))
                    DetailRow(label: String(localized: "Visibility"), value: f.distance(c.visibility)) }
                GridRow { DetailRow(label: String(localized: "UV index"), value: c.uvIndex.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "–")
                    DetailRow(label: String(localized: "Cloud cover"), value: c.cloudCover.map { "\(Int($0))%" } ?? "–") }
                GridRow { DetailRow(label: String(localized: "Precipitation (1 h)"), value: f.precipitation(c.precipitation, unit: w.precipitationUnit))
                    DetailRow(label: String(localized: "Chance today"), value: today?.precipitationProbability.map { "\(Int($0))%" } ?? "–") }
            }
            .frame(maxWidth: 460)
        }
    }

    private func windText(_ speed: Double?, _ direction: Double?, _ f: UnitFormatter, _ w: WeatherSettings) -> String {
        [f.wind(speed, unit: w.windUnit), direction.map { WeatherUnits.compassPoint(degrees: $0) }].compactMap { $0 }.joined(separator: " ")
    }

    private func hourly(_ report: WeatherReport, _ f: UnitFormatter) -> some View {
        DeckPanel(String(localized: "Next 48 hours")) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(report.hourly.prefix(48)) { hour in
                        VStack(spacing: 6) {
                            Text(hour.time.formatted(Date.FormatStyle(timeZone: location.timeZone).hour())).font(.subheadline).foregroundStyle(.secondary)
                            WeatherSymbol(condition: hour.condition, isDay: hour.isDay).frame(height: 20)
                            Text(f.weatherTemperature(hour.temperature)).font(.body.monospacedDigit())
                            Text(hour.precipitationProbability.map { "\(Int($0))%" } ?? " ")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle((hour.precipitationProbability ?? 0) >= 30 ? Palette.blue : Color.secondary.opacity(0.6))
                        }
                        .frame(width: 52)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }

    private func daily(_ report: WeatherReport, _ f: UnitFormatter) -> some View {
        let lows = report.daily.map(\.low), highs = report.daily.map(\.high)
        let minT = lows.min() ?? 0, maxT = highs.max() ?? 1
        return DeckPanel(String(localized: "\(report.daily.count)-day forecast")) {
            VStack(spacing: 6) {
                ForEach(report.daily) { day in
                    HStack(spacing: 12) {
                        Text(day.date.formatted(Date.FormatStyle(timeZone: location.timeZone).weekday(.abbreviated).day()))
                            .frame(width: 70, alignment: .leading)
                        WeatherSymbol(condition: day.condition, isDay: true).frame(width: 26)
                        Text(day.precipitationProbability.map { "\(Int($0))%" } ?? "").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.blue).frame(width: 38)
                        Text(f.weatherTemperature(day.low)).font(.body.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                        GeometryReader { g in
                            let span = max(1, maxT - minT)
                            Capsule().fill(Palette.accent)
                                .frame(width: max(6, g.size.width * CGFloat((day.high - day.low) / span)), height: 5)
                                .offset(x: g.size.width * CGFloat((day.low - minT) / span), y: g.size.height / 2 - 2.5)
                        }
                        .frame(height: 16)
                        Text(f.weatherTemperature(day.high)).font(.body.monospacedDigit()).frame(width: 40, alignment: .leading)
                        Text(f.wind(day.windSpeedMax, unit: model.settings.weather.windUnit)).font(.subheadline).foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "\(day.date.formatted(.dateTime.weekday(.wide))): \(day.condition.displayName), high \(f.weatherTemperature(day.high)), low \(f.weatherTemperature(day.low))"))
                }
            }
        }
    }

    private func alerts(_ report: WeatherReport) -> some View {
        DeckPanel(String(localized: "Severe weather alerts")) {
            if report.alerts.isEmpty {
                Text(report.alertCoverage == NWSAlertProvider.source
                     ? String(localized: "No active alerts from the U.S. National Weather Service.")
                     : (report.alertCoverage ?? WeatherService.noAlertCoverageMessage))
                    .font(.body).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.alerts) { alert in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(alert.severity == .extreme || alert.severity == .severe ? Palette.red : Palette.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(alert.event).fontWeight(.semibold)
                                if let headline = alert.headline { Text(headline).font(.body) }
                                Text(String(localized: "\(alert.severity.displayName) · \(alert.source)")).font(.subheadline).foregroundStyle(.secondary)
                                if let ends = alert.ends { Text(String(localized: "Until \(ends.formatted(date: .abbreviated, time: .shortened))")).font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func attribution(_ report: WeatherReport) -> some View {
        HStack(spacing: 6) {
            if let url = report.attributionURL {
                Link(report.attribution, destination: url)
            } else {
                Text(report.attribution)
            }
            Text("·")
            Text(String(localized: "Updated \(report.fetchedAt.relativeDescription)"))
            if location.isCurrentLocation { Text(String(localized: "· Position rounded to about 1 km")) }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

/// Manual place search, works without Location permission.
struct LocationSearchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [SavedLocation] = []
    @State private var searching = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Add a Place")).font(.title3.weight(.semibold))
            Text(String(localized: "The text you type is sent to Open-Meteo's geocoding service to find matching places."))
                .font(.subheadline).foregroundStyle(.secondary)
            TextField(String(localized: "City name"), text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await search() } }
                .accessibilityIdentifier("weather.search")
            if searching { ProgressView().controlSize(.small) }
            if let error { Text(error).font(.subheadline).foregroundStyle(Palette.red) }
            List(results) { place in
                Button {
                    model.update { settings in
                        if !settings.weather.locations.contains(where: { abs($0.latitude - place.latitude) < 0.01 && abs($0.longitude - place.longitude) < 0.01 }) {
                            settings.weather.locations.append(place)
                        }
                    }
                    dismiss()
                } label: {
                    VStack(alignment: .leading) {
                        Text(place.name).fontWeight(.medium)
                        Text([place.region, place.timeZoneIdentifier].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 220)
            HStack {
                Spacer()
                Button(String(localized: "Search")) { Task { await search() } }.keyboardShortcut(.defaultAction).disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(String(localized: "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        defer { searching = false }
        do {
            results = try await model.geocoder.search(text)
            error = results.isEmpty ? String(localized: "No places found.") : nil
        } catch let failure as WeatherError {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Weather symbol tinted by condition. Hierarchical rendering stays legible on light and
/// dark backgrounds, unlike multicolor clouds, which are white.
struct WeatherSymbol: View {
    var condition: WeatherCondition
    var isDay: Bool

    var body: some View {
        Image(systemName: condition.symbolName(isDay: isDay))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tint)
            .accessibilityLabel(condition.displayName)
    }

    private var tint: Color {
        switch condition {
        case .clear, .mostlyClear: isDay ? Palette.orange : Palette.purple
        case .partlyCloudy: isDay ? Palette.orange : Palette.purple
        case .drizzle, .rain, .heavyRain, .showers, .freezingDrizzle, .freezingRain: Palette.blue
        case .snow, .heavySnow, .snowShowers, .sleet: Palette.blue
        case .thunderstorm, .hail: Palette.purple
        case .cloudy, .fog, .unknown: .secondary
        }
    }
}
