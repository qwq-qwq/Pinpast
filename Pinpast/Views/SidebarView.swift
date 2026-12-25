import SwiftUI

/// Панель выбранного периода: заголовок, счётчики и списки поездок, стран, городов и мест.
struct SidebarView: View {
    @Environment(LibraryStore.self) private var store
    @Binding var tab: ListTab
    let focus: MapFocus

    /// Настройки вида из Settings: при их смене панель перерисовывается
    @AppStorage(CountryGoal.key) private var countryGoal = CountryGoal.world
    @AppStorage(DistanceUnit.key) private var distanceUnit = DistanceUnit.automatic

    private static let tripsShown = 40

    var body: some View {
        let _ = distanceUnit // подписи расстояний берут единицы из Format: чтение связывает их с настройкой
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if store.selectedTrip != nil {
                    Button {
                        store.closeTrip()
                        focus.show(store.summary?.box.map { .box($0) })
                    } label: {
                        Label(periodTitle(store.periodBeforeTrip), systemImage: "chevron.backward")
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Back to \(periodTitle(store.periodBeforeTrip))")
                }
                if let scope = store.scope {
                    HStack(spacing: 5) {
                        Image(systemName: "scope")
                        Text(scope.title).lineLimit(1)
                        Button {
                            store.setScope(nil)
                            focus.show(store.summary?.box.map { .box($0) })
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .help("Show all places")
                    }
                    .font(.callout)
                    .padding(.leading, 8)
                    .padding(.trailing, 5)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                }
                Text(title)
                    .font(.system(size: 26, weight: .semibold))
                    .lineLimit(2)
                Text(subtitle)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top) {
                    stat("Countries", Format.number(store.summary?.countries.count ?? 0))
                    stat("Cities", Format.number(store.summary?.cities.count ?? 0))
                    // у открытой поездки счётчик поездок всегда «1»: на его месте её путь
                    if let km = store.selectedTrip?.pathKm {
                        stat("Distance", Format.distance(km: km)).help(Labels.pathHelp)
                    } else {
                        stat("Trips", Format.number(store.periodTrips.count))
                    }
                }
                .padding(.top, 10)
                Picker("List", selection: $tab) {
                    ForEach(ListTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.top, 12)
                if let error = store.manualError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(16)
            List {
                switch tab {
                case .trips: trips
                case .countries: countries
                case .cities: cities
                case .places: places
                }
            }
            .listStyle(.sidebar)
        }
    }

    private var title: String {
        if let trip = store.selectedTrip { return Labels.trip(trip) }
        return periodTitle(store.range)
    }

    /// «2025», «Aug 25-31, 2025» или все годы «2009-2026»
    private func periodTitle(_ range: ClosedRange<Int>?) -> String {
        guard let ds = store.dataset else { return "Pinpast" }
        if let range {
            let year = Format.year(range.lowerBound)
            if range == Format.yearStart(year)...(Format.yearStart(year + 1) - 1) { return String(year) }
            return Format.range(range.lowerBound, range.upperBound)
        }
        let start = min(Format.year(ds.firstDay), store.visits.map(\.year).min() ?? .max), end = Format.year(ds.lastDay)
        return start == end ? String(end) : "\(start)-\(end)"
    }

    private var subtitle: String {
        guard let summary = store.summary else { return "" }
        if let trip = store.selectedTrip, trip.isManual { return Labels.tripMeta(trip) }
        if summary.points == 0 {
            if !store.periodVisits.isEmpty { return "No geotagged photos, only trips without photos." }
            return store.scope == nil ? "No geotagged photos in this period." : "No photos from this place in this period."
        }
        let counts = "\(Format.days(summary.days)) with photos, \(Format.photos(summary.points))"
        if let trip = store.selectedTrip { return "\(Format.range(trip.startDay, trip.endDay)), \(counts)" }
        return counts
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var trips: some View {
        let trips = store.periodTrips
        if trips.isEmpty {
            Text(store.scope == nil ? "No trips: all photos in this period are within \(Format.threshold(km: Geo.awayKm)) \(Format.unitName) of home."
                 : "No trips through this place in this period.").foregroundStyle(.secondary)
        }
        ForEach(trips.suffix(Self.tripsShown).reversed()) { trip in
            Button {
                store.open(trip)
                focus.show(trip.box.map { .box($0) })
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.band(trip.band)).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(Labels.trip(trip)).fontWeight(.medium).lineLimit(1)
                            Spacer()
                            if let km = trip.pathKm {
                                Text(Format.distance(km: km)).foregroundStyle(.secondary).monospacedDigit().fixedSize().help(Labels.pathHelp)
                            }
                        }
                        Text(Labels.tripMeta(trip)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(store.selectedTrip?.id == trip.id ? Color.accentColor.opacity(0.15) : Color.clear)
        }
        if trips.count > Self.tripsShown {
            Text("Showing the latest \(Self.tripsShown) of \(Format.number(trips.count)). Narrow the period on the timeline.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var countries: some View {
        let countries = store.summary?.countries ?? []
        let known = countries.filter { !$0.code.isEmpty }
        let inGoal = known.filter { countryGoal.codes.contains($0.code) }.count
        if store.scope == nil { // при фокусе на месте счётчик стран бессмыслен
            VStack(alignment: .leading, spacing: 6) {
                Text(countryGoal.progress(inGoal)).font(.title3.weight(.semibold))
                ProgressView(value: Double(inGoal), total: Double(countryGoal.codes.count)).tint(Theme.heat)
                if known.count > inGoal {
                    Text(countryGoal.rest(known.count - inGoal)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        }
        if countries.isEmpty {
            Text("No countries in this period.").foregroundStyle(.secondary)
        }
        ForEach(countries) { country in
            row(flag: Countries.flag(country.code), name: Countries.name(country.code, fallback: country.name),
                value: country.days > 0 ? Format.days(country.days) : "",
                meta: Labels.years(country.firstDay, country.lastDay) + Labels.citiesSuffix(country.cities) + (country.photos == 0 ? ", no photos" : ""),
                scope: .country(key: country.id, title: Countries.name(country.code, fallback: country.name))) {
                focus.show(country.box.map { .box($0) })
            }
        }
    }

    @ViewBuilder private var cities: some View {
        let cities = store.summary?.cities ?? []
        if cities.isEmpty {
            Text("No cities in this period.").foregroundStyle(.secondary)
        }
        ForEach(cities) { city in
            row(flag: Countries.flag(city.code), name: city.name, value: city.days > 0 ? Format.days(city.days) : "",
                meta: [Countries.name(city.code, fallback: city.country), Labels.years(city.firstDay, city.lastDay), city.note,
                       city.photos == 0 ? "no photos" : ""].filter { !$0.isEmpty }.joined(separator: ", "),
                scope: city.photos == 0 ? nil : .city(name: city.name, countryKey: city.code.isEmpty ? city.country : city.code,
                                                       title: "\(city.name), \(Countries.name(city.code, fallback: city.country))")) {
                focus.show(.point(latitude: city.latitude, longitude: city.longitude, km: 30))
            }
        }
    }

    @ViewBuilder private var places: some View {
        let places = store.summary?.places ?? []
        if places.isEmpty {
            Text("No places in this period.").foregroundStyle(.secondary)
        }
        ForEach(places) { place in
            Button {
                focus.show(.point(latitude: place.latitude, longitude: place.longitude, km: 4))
            } label: {
                HStack {
                    Text(place.name).lineLimit(1)
                    Spacer()
                    Text(Format.number(place.photos)).foregroundStyle(.secondary).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { focusButton(.place(label: place.name)) }
        }
    }

    private func row(flag: String, name: String, value: String, meta: String, scope: PlaceScope?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(flag).frame(width: 22, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(name).fontWeight(.medium).lineLimit(1)
                        Spacer()
                        Text(value).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(meta).font(.caption).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { if let scope { focusButton(scope) } }
    }

    /// Пункт контекстного меню: фокус на месте строки, карта подвигается к его снимкам в периоде
    @ViewBuilder private func focusButton(_ scope: PlaceScope) -> some View {
        if store.scope == scope {
            Button("All places") {
                store.setScope(nil)
                focus.show(store.summary?.box.map { .box($0) })
            }
        } else {
            Button("Only \(scope.title)") {
                store.setScope(scope)
                focus.show(store.summary?.box.map { .box($0) })
            }
        }
    }
}
