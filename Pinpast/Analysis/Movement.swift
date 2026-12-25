import Foundation

/// Поездки без снимков и места, где вас не было: manual.json, правится руками.
struct ManualData: Codable {
    struct ManualPlace: Codable {
        var name: String
        var lat: Double
        var lon: Double
        var days: Int?
        var note: String?
    }

    struct Visit: Codable {
        var country: String
        var year: Int?
        var from: String?
        var to: String?
        var days: Int?
        var places: [ManualPlace]
    }

    struct NotThere: Codable {
        var country: String
        var region: String?
        var from: String?
        var to: String?
        var note: String?
    }

    var visits: [Visit]?
    var notThere: [NotThere]?
}

struct ManualVisit: Identifiable {
    let id: Int
    let code: String
    let year: Int
    let firstDay: Int
    let lastDay: Int
    let days: Int
    let places: [ManualData.ManualPlace]
}

struct Exclusion {
    let code: String
    let region: String
    let note: String
    let fromDay: Int
    let toDay: Int
}

extension ManualData {
    func resolved() -> (visits: [ManualVisit], exclusions: [Exclusion]) {
        let visits = (visits ?? []).enumerated().compactMap { index, visit -> ManualVisit? in
            guard visit.year != nil || visit.from != nil,
                  let first = Format.day(iso: visit.from ?? "\(visit.year ?? 0)-01-01"),
                  let last = Format.day(iso: visit.to ?? "\(visit.year ?? 0)-12-31") else { return nil }
            let placeDays = visit.places.reduce(0) { $0 + ($1.days ?? 0) }
            // дни поездки целиком важнее суммы по местам: однодневные выезды входят в общий срок
            let days = (visit.days ?? 0) > 0 ? visit.days! : placeDays
            return ManualVisit(id: index, code: visit.country, year: Format.year(first), firstDay: first, lastDay: last, days: days, places: visit.places)
        }
        let exclusions = (notThere ?? []).map { rule in
            Exclusion(code: rule.country, region: (rule.region ?? "").lowercased(), note: rule.note ?? "",
                      fromDay: rule.from.flatMap(Format.day(iso:)) ?? .min, toDay: rule.to.flatMap(Format.day(iso:)) ?? .max)
        }
        return (visits, exclusions)
    }
}

struct Glitch {
    let date: String
    var points: Int
    let place: String
    let km: Int
    let reason: String
}

struct PointFilter {
    var include: [Bool]
    var excluded: [Int]
    var glitches: [Glitch]
}

struct Stay {
    var first: Int
    var last: Int
    var count: Int
    var latitude: Double
    var longitude: Double
    var startTime: Int64
    var endTime: Int64
    var startDay: Int
    var endDay: Int
    var distance = 0.0
    var band = 0
}

struct Trip: Identifiable, Equatable {
    let isManual: Bool
    let startDay: Int
    let endDay: Int
    /// Индексы первого и последнего снимка поездки; у поездки без снимков диапазон пустой
    let first: Int
    let last: Int
    let points: Int
    let days: Int
    let maxDistance: Double
    /// Путь поездки по прямым между снимками, с дорогой из дома и обратно; у поездки без снимков nil
    let pathKm: Double?
    let band: Int
    let city: String
    let country: String
    let countries: [String]
    let box: BoundingBox?
    let places: [String]

    var id: String { "\(isManual ? "m" : "p")\(startDay)-\(endDay)-\(country)" }
    var length: Int { endDay - startDay + 1 }

    /// Есть ли в поездке снимки из маски: при фокусе на месте в списке остаются поездки через него
    func intersects(_ mask: [Bool]) -> Bool { first <= last && mask[first...last].contains(true) }
}

/// Счётчик по убыванию; при равенстве сохраняет порядок появления.
struct RankedCounter {
    private var counts: [String: Int] = [:]
    private var order: [String] = []

    mutating func add(_ key: String) {
        if counts[key] == nil { order.append(key) }
        counts[key, default: 0] += 1
    }

    func ranked() -> [String] {
        order.enumerated().sorted {
            let a = counts[$0.element, default: 0], b = counts[$1.element, default: 0]
            return a != b ? a > b : $0.offset < $1.offset
        }.map(\.element)
    }
}

enum Movement {
    static let stayKm = 25.0            // точки ближе к центру стоянки считаются одной стоянкой
    static let minTripPoints = 3
    static let outingKm = 100.0         // выезд без ночёвки ближе этого не поездка, а прогулка
    static let pathStepKm = 0.3         // сдвиг короче в путь поездки не идёт: это разброс геометки, а не перемещение
    static let maxKmh = 900.0           // быстрее между снимками не перемещаются: сбой геометки или чужое фото
    static let glitchKm = 300.0         // короткие переезды не проверяются: там скорость легко исказить часами камеры
    static let glitchMaxPoints = 150    // сбоем считается только короткая стоянка
    static let tzMismatchHours = 4.5    // пояс снимка и долгота расходятся сильнее: геометка не с этого устройства

    /// Свои снимки минус сбои геометки: правила manual.json, пояс против долготы, невозможная скорость.
    static func filter(_ ds: Dataset, mineOnly: Bool, exclusions: [Exclusion]) -> PointFilter {
        let s = ds.snapshot
        var include = [Bool](repeating: true, count: ds.count)
        if mineOnly {
            for i in 0..<ds.count { include[i] = s.source[i] == .camera && s.author[i] != .otherParticipant }
        }
        var excluded: [Int] = [], glitches: [Glitch] = []
        func note(_ i: Int, points: Int, km: Double, reason: String = "") {
            let place = s.places[Int(s.place[i])]
            glitches.append(Glitch(date: Format.dayText(ds.day[i]), points: points,
                                   place: [place.city, place.country].filter { !$0.isEmpty }.joined(separator: ", "),
                                   km: Int(km.rounded()), reason: reason))
        }

        for rule in exclusions {
            var ruleDay: Int?
            for i in 0..<ds.count where include[i] && ds.day[i] >= rule.fromDay && ds.day[i] <= rule.toDay {
                let place = s.places[Int(s.place[i])]
                guard place.code == rule.code, place.state.lowercased().contains(rule.region) else { continue }
                include[i] = false
                excluded.append(i)
                if ds.day[i] == ruleDay { glitches[glitches.count - 1].points += 1; continue }
                note(i, points: 1, km: ds.distance[i], reason: rule.note)
                ruleDay = ds.day[i]
            }
        }

        // Нулевой пояс не проверяется: так пишут камеры, которые пояса не знают
        var lastDay: Int?
        for i in 0..<ds.count where include[i] && s.offsetMinutes[i] != 0 {
            guard abs(Double(s.offsetMinutes[i]) / 60 - s.longitude[i] / 15) > tzMismatchHours else { continue }
            include[i] = false
            excluded.append(i)
            if ds.day[i] == lastDay { glitches[glitches.count - 1].points += 1; continue }
            note(i, points: 1, km: ds.distance[i])
            lastDay = ds.day[i]
        }

        // Из двух концов невозможного переезда убирается более далёкая от дома короткая стоянка; повтор, пока находятся
        for _ in 0..<10 {
            let stays = self.stays(ds, include)
            guard stays.count > 1 else { break }
            var removed = [Bool](repeating: false, count: stays.count), removedCount = 0
            for k in 1..<stays.count where !removed[k - 1] && !removed[k] {
                let a = stays[k - 1], b = stays[k]
                let km = Geo.haversine(a.latitude, a.longitude, b.latitude, b.longitude)
                let hours = max(Double(b.startTime - a.endTime) / 3600, 1.0 / 60)
                guard km > glitchKm, km / hours > maxKmh else { continue }
                let short = [k - 1, k].filter { stays[$0].count <= glitchMaxPoints && stays[$0].endTime - stays[$0].startTime < Format.secondsPerDay }
                guard var bad = short.first else { continue }
                if short.count == 2, stays[short[1]].distance > stays[bad].distance { bad = short[1] }
                removed[bad] = true
                removedCount += 1
                for i in stays[bad].first...stays[bad].last where include[i] {
                    include[i] = false
                    excluded.append(i)
                }
                note(stays[bad].first, points: stays[bad].count, km: stays[bad].distance)
            }
            if removedCount == 0 { break }
        }
        return PointFilter(include: include, excluded: excluded, glitches: glitches)
    }

    /// Стоянки: подряд идущие снимки в пределах stayKm от бегущего центра.
    static func stays(_ ds: Dataset, _ include: [Bool]) -> [Stay] {
        let s = ds.snapshot
        var result: [Stay] = []
        var current: Stay?
        for i in 0..<ds.count where include[i] {
            if var stay = current, Geo.haversine(stay.latitude, stay.longitude, s.latitude[i], s.longitude[i]) <= stayKm {
                stay.count += 1
                stay.latitude += (s.latitude[i] - stay.latitude) / Double(stay.count)
                stay.longitude += (s.longitude[i] - stay.longitude) / Double(stay.count)
                stay.last = i
                stay.endTime = s.time[i]
                stay.endDay = max(stay.endDay, ds.day[i])
                current = stay
                continue
            }
            if let stay = current { result.append(finish(stay, ds)) }
            current = Stay(first: i, last: i, count: 1, latitude: s.latitude[i], longitude: s.longitude[i],
                           startTime: s.time[i], endTime: s.time[i], startDay: ds.day[i], endDay: ds.day[i])
        }
        if let stay = current { result.append(finish(stay, ds)) }
        return result
    }

    private static func finish(_ stay: Stay, _ ds: Dataset) -> Stay {
        var stay = stay
        let home = ds.home(forYear: ds.year[stay.first])
        stay.distance = Geo.haversine(home.latitude, home.longitude, stay.latitude, stay.longitude)
        stay.band = Geo.band(forKm: stay.distance)
        return stay
    }

    /// Поездка: непрерывная цепочка стоянок дальше awayKm от дома своего года.
    static func trips(_ ds: Dataset, _ include: [Bool], _ stays: [Stay]) -> [Trip] {
        var trips: [Trip] = [], run: [Stay] = []
        func flush() {
            defer { run.removeAll() }
            guard !run.isEmpty else { return }
            let trip = summarize(ds, include, run)
            if trip.points >= minTripPoints, trip.endDay > trip.startDay || trip.maxDistance >= outingKm { trips.append(trip) }
        }
        for stay in stays {
            if stay.distance >= Geo.awayKm { run.append(stay) } else { flush() }
        }
        flush()
        return trips
    }

    private static func summarize(_ ds: Dataset, _ include: [Bool], _ run: [Stay]) -> Trip {
        let s = ds.snapshot
        var cities = RankedCounter(), countries = RankedCounter()
        var daySet = Set<Int>(), points = 0, maxDistance = 0.0
        var box = BoundingBox(minLatitude: 90, minLongitude: 180, maxLatitude: -90, maxLongitude: -180)
        for i in run[0].first...run[run.count - 1].last where include[i] {
            points += 1
            daySet.insert(ds.day[i])
            let place = s.places[Int(s.place[i])]
            if !place.city.isEmpty { cities.add("\(place.city)|\(place.country)") }
            if !place.country.isEmpty { countries.add(place.country) }
            maxDistance = max(maxDistance, ds.distance[i])
            box.minLatitude = min(box.minLatitude, s.latitude[i])
            box.maxLatitude = max(box.maxLatitude, s.latitude[i])
            box.minLongitude = min(box.minLongitude, s.longitude[i])
            box.maxLongitude = max(box.maxLongitude, s.longitude[i])
        }
        let all = countries.ranked()
        let abroad = all.filter { $0 != ds.homeCountry }
        let shown = abroad.isEmpty ? all : abroad // заграничная поездка не перечисляет страну дома
        let top = cities.ranked().first { key in shown.contains(key.components(separatedBy: "|").last ?? "") }
        let parts = top?.components(separatedBy: "|") ?? []
        return Trip(isManual: false, startDay: run.map(\.startDay).min() ?? 0, endDay: run.map(\.endDay).max() ?? 0,
                    first: run[0].first, last: run[run.count - 1].last,
                    points: points, days: daySet.count, maxDistance: maxDistance,
                    pathKm: pathKm(ds, include, first: run[0].first, last: run[run.count - 1].last), band: Geo.band(forKm: maxDistance),
                    city: parts.first ?? "", country: parts.count > 1 ? parts[1] : (shown.first ?? ""), countries: shown,
                    box: points > 0 ? box : nil, places: [])
    }

    /// Путь поездки: сумма прямых между снимками от последнего снимка перед поездкой (он дома) до первого после неё.
    /// Опорная точка сдвигается, только когда снимок ушёл от неё на pathStepKm: разброс геометки на месте километров не набирает.
    /// У поездки на краю данных дороги с этой стороны нет: неоткуда или ещё не вернулся.
    private static func pathKm(_ ds: Dataset, _ include: [Bool], first: Int, last: Int) -> Double {
        let s = ds.snapshot
        var total = 0.0
        var anchor = (0..<first).last { include[$0] }
        for i in first...last where include[i] {
            guard let from = anchor else { anchor = i; continue }
            let km = Geo.haversine(s.latitude[from], s.longitude[from], s.latitude[i], s.longitude[i])
            if km >= pathStepKm {
                total += km
                anchor = i
            }
        }
        if let from = anchor, let home = (last + 1..<ds.count).first(where: { include[$0] }) {
            total += Geo.haversine(s.latitude[from], s.longitude[from], s.latitude[home], s.longitude[home])
        }
        return total
    }

    /// Поездки без снимков в форме поездок для списка: границы года (или from/to), дни из manual.json.
    static func manualTrips(_ ds: Dataset, _ visits: [ManualVisit]) -> [Trip] {
        visits.map { visit in
            let home = ds.home(forYear: visit.year)
            let maxDistance = visit.places.map { Geo.haversine(home.latitude, home.longitude, $0.lat, $0.lon) }.max() ?? 0
            return Trip(isManual: true, startDay: visit.firstDay, endDay: visit.lastDay, first: 0, last: -1, points: 0, days: visit.days,
                        maxDistance: maxDistance, pathKm: nil, band: Geo.band(forKm: maxDistance), city: "", country: visit.code,
                        countries: [visit.code], box: Geo.robustBox(latitudes: visit.places.map(\.lat), longitudes: visit.places.map(\.lon)),
                        places: visit.places.map(\.name))
        }
    }
}
