import Foundation

struct CountryStat: Identifiable {
    let code: String
    let name: String      // от Photos (по-английски) или код для поездок без снимков
    let days: Int
    let photos: Int
    let firstDay: Int
    let lastDay: Int
    let cities: Int
    let isManual: Bool
    let box: BoundingBox?

    var id: String { code.isEmpty ? name : code }
}

struct CityStat: Identifiable {
    let name: String
    let code: String
    let country: String
    let days: Int
    let photos: Int
    let firstDay: Int
    let lastDay: Int
    let latitude: Double
    let longitude: Double
    let isManual: Bool
    let note: String

    var id: String { "\(name)|\(code.isEmpty ? country : code)" }
}

struct PlaceStat: Identifiable {
    let name: String
    let photos: Int
    let latitude: Double
    let longitude: Double

    var id: String { name }
}

struct PeriodSummary {
    let points: Int
    let days: Int
    let countries: [CountryStat]
    let cities: [CityStat]
    let places: [PlaceStat]
    let box: BoundingBox?
}

struct DayAggregate {
    var band: Int     // самая дальняя полоса за день
    var photos: Int
}

enum TimelineUnit { case week, month }

struct TimelineBin: Identifiable {
    let id: Int
    let startDay: Int
    var endDay: Int
    var days: [Int]   // дней со снимками по полосам расстояния
    var photos: Int
}

enum Summary {
    private final class Accumulator {
        let order: Int
        var days = Set<Int>()
        var photos = 0
        var firstDay: Int
        var lastDay: Int
        var sumLat = 0.0, sumLon = 0.0
        var manualDays = 0, manualLat = 0.0, manualLon = 0.0
        var isManual = false
        var cityNames = Set<String>()
        var lats: [Double] = [], lons: [Double] = []
        var code = "", name = "", country = "", note = ""

        init(order: Int, firstDay: Int, lastDay: Int) {
            self.order = order
            self.firstDay = firstDay
            self.lastDay = lastDay
        }

        func add(day: Int, lat: Double, lon: Double) {
            days.insert(day)
            photos += 1
            firstDay = min(firstDay, day)
            lastDay = max(lastDay, day)
            sumLat += lat
            sumLon += lon
        }

        func cover(_ first: Int, _ last: Int) {
            firstDay = min(firstDay, first)
            lastDay = max(lastDay, last)
        }

        var totalDays: Int { days.count + manualDays }
    }

    /// Сводка периода. Страны и города ранжируются по дням со снимками (плюс дни поездок без снимков), места по числу снимков.
    static func summarize(_ ds: Dataset, include: [Bool], from d0: Int, to d1: Int, visits: [ManualVisit]) -> PeriodSummary {
        let s = ds.snapshot
        var byCountry: [String: Accumulator] = [:], byCity: [String: Accumulator] = [:], byPlace: [String: Accumulator] = [:]
        var order = 0
        func entry(_ map: inout [String: Accumulator], _ key: String, _ first: Int, _ last: Int) -> (Accumulator, created: Bool) {
            if let existing = map[key] { return (existing, false) }
            let created = Accumulator(order: order, firstDay: first, lastDay: last)
            order += 1
            map[key] = created
            return (created, true)
        }

        var points = 0, daySet = Set<Int>(), lats: [Double] = [], lons: [Double] = []
        for i in 0..<ds.count where include[i] && ds.day[i] >= d0 && ds.day[i] <= d1 {
            let day = ds.day[i], lat = s.latitude[i], lon = s.longitude[i]
            points += 1
            daySet.insert(day)
            lats.append(lat)
            lons.append(lon)
            let place = s.places[Int(s.place[i])]
            let countryKey = place.code.isEmpty ? place.country : place.code
            if !countryKey.isEmpty {
                let (country, created) = entry(&byCountry, countryKey, day, day)
                if created { country.code = place.code; country.name = place.country }
                country.add(day: day, lat: lat, lon: lon)
                country.lats.append(lat)
                country.lons.append(lon)
                if !place.city.isEmpty {
                    country.cityNames.insert(place.city)
                    let (city, cityCreated) = entry(&byCity, "\(place.city)|\(countryKey)", day, day)
                    if cityCreated { city.name = place.city; city.code = place.code; city.country = place.country }
                    city.add(day: day, lat: lat, lon: lon)
                }
            }
            if s.place[i] != 0 {
                let label = ds.placeLabels[Int(s.place[i])]
                if !label.isEmpty {
                    let (spot, created) = entry(&byPlace, label, day, day)
                    if created { spot.name = label }
                    spot.add(day: day, lat: lat, lon: lon)
                }
            }
        }

        for visit in visits {
            let (country, created) = entry(&byCountry, visit.code, visit.firstDay, visit.lastDay)
            if created { country.code = visit.code; country.name = visit.code }
            country.isManual = true
            country.cover(visit.firstDay, visit.lastDay)
            country.manualDays += visit.days
            for place in visit.places {
                country.cityNames.insert(place.name)
                country.lats.append(place.lat)
                country.lons.append(place.lon)
                let (city, cityCreated) = entry(&byCity, "\(place.name)|\(visit.code)", visit.firstDay, visit.lastDay)
                if cityCreated { city.name = place.name; city.code = visit.code; city.country = visit.code; city.note = place.note ?? "" }
                city.isManual = true
                city.cover(visit.firstDay, visit.lastDay)
                city.manualDays += place.days ?? 0
                city.manualLat = place.lat
                city.manualLon = place.lon
            }
        }

        func ranked(_ map: [String: Accumulator], by key: (Accumulator) -> Int) -> [Accumulator] {
            map.values.sorted {
                let a = key($0), b = key($1)
                if a != b { return a > b }
                if $0.photos != $1.photos { return $0.photos > $1.photos }
                return $0.order < $1.order
            }
        }
        let countries = ranked(byCountry, by: \.totalDays).map {
            CountryStat(code: $0.code, name: $0.name, days: $0.totalDays, photos: $0.photos, firstDay: $0.firstDay, lastDay: $0.lastDay,
                        cities: $0.cityNames.count, isManual: $0.isManual, box: Geo.robustBox(latitudes: $0.lats, longitudes: $0.lons))
        }
        let cities = ranked(byCity, by: \.totalDays).map {
            CityStat(name: $0.name, code: $0.code, country: $0.country, days: $0.totalDays, photos: $0.photos,
                     firstDay: $0.firstDay, lastDay: $0.lastDay,
                     latitude: $0.photos > 0 ? $0.sumLat / Double($0.photos) : $0.manualLat,
                     longitude: $0.photos > 0 ? $0.sumLon / Double($0.photos) : $0.manualLon,
                     isManual: $0.isManual, note: $0.note)
        }
        let places = ranked(byPlace, by: \.photos).prefix(10).map {
            PlaceStat(name: $0.name, photos: $0.photos, latitude: $0.sumLat / Double($0.photos), longitude: $0.sumLon / Double($0.photos))
        }
        return PeriodSummary(points: points, days: daySet.count, countries: countries, cities: cities, places: Array(places),
                             box: Geo.robustBox(latitudes: lats, longitudes: lons))
    }

    static func dayAggregates(_ ds: Dataset, include: [Bool]) -> [Int: DayAggregate] {
        var days: [Int: DayAggregate] = [:]
        for i in 0..<ds.count where include[i] {
            if var day = days[ds.day[i]] {
                day.photos += 1
                day.band = max(day.band, ds.band[i])
                days[ds.day[i]] = day
            } else {
                days[ds.day[i]] = DayAggregate(band: ds.band[i], photos: 1)
            }
        }
        return days
    }

    /// Столбцы шкалы по всему диапазону снимков, включая пустые недели или месяцы.
    static func timeline(_ ds: Dataset, days: [Int: DayAggregate], unit: TimelineUnit) -> [TimelineBin] {
        guard ds.count > 0 else { return [] }
        var bins: [TimelineBin] = []
        for day in ds.firstDay...ds.lastDay {
            let key = unit == .week ? Int((Double(day + 3) / 7).rounded(.down)) : Format.monthKey(day) // неделя с понедельника
            if bins.last?.id != key { bins.append(TimelineBin(id: key, startDay: day, endDay: day, days: [0, 0, 0, 0], photos: 0)) }
            bins[bins.count - 1].endDay = day
            if let aggregate = days[day] {
                bins[bins.count - 1].days[aggregate.band] += 1
                bins[bins.count - 1].photos += aggregate.photos
            }
        }
        return bins
    }

    /// Вес точки для тепловой карты: каждый день со снимками весит 1, сколько бы кадров в нём ни было.
    static func dayWeights(_ ds: Dataset, include: [Bool], days: [Int: DayAggregate]) -> [Double] {
        var weights = [Double](repeating: 0, count: ds.count)
        for i in 0..<ds.count where include[i] {
            if let day = days[ds.day[i]] { weights[i] = 1 / Double(day.photos) }
        }
        return weights
    }

    /// Стоянки периода. Если период начинается или заканчивается переездом, добавляется соседняя стоянка:
    /// видно, откуда приехал и куда уехал. Период посреди стоянки чужих поездок не подтягивает.
    static func routeStays(_ stays: [Stay], from d0: Int, to d1: Int) -> [Stay] {
        guard let first = stays.firstIndex(where: { $0.endDay >= d0 }), stays[first].startDay <= d1 else { return [] }
        var last = first
        while last + 1 < stays.count, stays[last + 1].startDay <= d1 { last += 1 }
        let from = first > 0 && stays[first].startDay >= d0 ? first - 1 : first
        let to = last + 1 < stays.count && stays[last].endDay <= d1 ? last + 1 : last
        return Array(stays[from...to])
    }
}
