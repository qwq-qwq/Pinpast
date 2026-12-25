import Foundation

struct DistanceBand {
    let label: String
    let minKm: Double
    let maxKm: Double

    /// «under 30 km», «30-300 km», «over 1,500 km» в выбранных единицах
    var range: String {
        if minKm == 0 { return "under \(Format.threshold(km: maxKm)) \(Format.unitName)" }
        if maxKm == .infinity { return "over \(Format.threshold(km: minKm)) \(Format.unitName)" }
        return "\(Format.threshold(km: minKm))-\(Format.threshold(km: maxKm)) \(Format.unitName)"
    }
}

struct BoundingBox: Equatable {
    var minLatitude: Double
    var minLongitude: Double
    var maxLatitude: Double
    var maxLongitude: Double
}

struct Home {
    let latitude: Double
    let longitude: Double
    let days: Int
    let isFallback: Bool
}

enum Geo {
    static let bands = [
        DistanceBand(label: "home", minKm: 0, maxKm: 30),
        DistanceBand(label: "region", minKm: 30, maxKm: 300),
        DistanceBand(label: "nearby", minKm: 300, maxKm: 1500),
        DistanceBand(label: "far", minKm: 1500, maxKm: .infinity),
    ]
    static let awayKm = bands[0].maxKm

    static func band(forKm km: Double) -> Int { bands.firstIndex { km < $0.maxKm } ?? bands.count - 1 }

    static func haversine(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = Double.pi / 180
        let a = pow(sin((lat2 - lat1) * r / 2), 2) + cos(lat1 * r) * cos(lat2 * r) * pow(sin((lon2 - lon1) * r / 2), 2)
        return 12_742 * asin(min(1, a.squareRoot()))
    }

    /// Рамка без крайних 0.5% точек: одинокий дальний снимок не сжимает остальную карту.
    static func robustBox(latitudes: [Double], longitudes: [Double]) -> BoundingBox? {
        guard !latitudes.isEmpty else { return nil }
        let trim = latitudes.count > 200 ? latitudes.count * 5 / 1000 : 0
        let lat = latitudes.sorted(), lon = longitudes.sorted()
        return BoundingBox(minLatitude: lat[trim], minLongitude: lon[trim],
                           maxLatitude: lat[lat.count - 1 - trim], maxLongitude: lon[lon.count - 1 - trim])
    }

    /// Короткое имя места: первая часть полного имени от Photos плюс город (или страна, если это сам город).
    static func label(_ place: Place) -> String {
        let first = place.name.components(separatedBy: ", ").first ?? ""
        if first.isEmpty { return [place.city, place.country].filter { !$0.isEmpty }.joined(separator: ", ") }
        if first == place.city || place.city.isEmpty { return [first, place.country].filter { !$0.isEmpty }.joined(separator: ", ") }
        return "\(first), \(place.city)"
    }
}

/// Точки снимка, готовые к анализу: местный день, год, расстояние от дома своего года и полоса.
final class Dataset {
    static let minHomeDays = 15          // год, где в лучшей клетке меньше дней, берёт общий дом
    private static let homeCellsPerDegree = 20.0 // сетка поиска дома: около 5 км

    let snapshot: LibrarySnapshot
    let count: Int
    let day: [Int]
    let year: [Int]
    let distance: [Double]
    let band: [Int]
    let homes: [Int: Home]
    let homeOverall: Home
    let homeCountry: String
    let placeLabels: [String]
    let firstDay: Int
    let lastDay: Int

    init(_ snapshot: LibrarySnapshot) {
        self.snapshot = snapshot
        count = snapshot.count
        var day = [Int](repeating: 0, count: count), year = [Int](repeating: 0, count: count)
        var cachedDay = Int.min, cachedYear = 0
        for i in 0..<count {
            let d = Format.day(localSeconds: snapshot.time[i] + Int64(snapshot.offsetMinutes[i]) * 60)
            if d != cachedDay { cachedDay = d; cachedYear = Format.year(d) }
            day[i] = d
            year[i] = cachedYear
        }
        self.day = day
        self.year = year
        firstDay = day.min() ?? 0
        lastDay = day.max() ?? 0

        let found = Dataset.findHomes(snapshot, day: day, year: year)
        homes = found.homes
        homeOverall = found.overall

        var distance = [Double](repeating: 0, count: count), band = [Int](repeating: 0, count: count)
        for i in 0..<count {
            let home = found.homes[year[i]] ?? found.overall
            distance[i] = Geo.haversine(home.latitude, home.longitude, snapshot.latitude[i], snapshot.longitude[i])
            band[i] = Geo.band(forKm: distance[i])
        }
        self.distance = distance
        self.band = band
        placeLabels = snapshot.places.map(Geo.label)
        homeCountry = Dataset.mostCommonCountry(snapshot, band: band)
    }

    func home(forYear year: Int) -> Home { homes[year] ?? homeOverall }

    /// Дом года: клетка сетки с наибольшим числом разных дней со снимками.
    private static func findHomes(_ s: LibrarySnapshot, day: [Int], year: [Int]) -> (homes: [Int: Home], overall: Home) {
        struct Cell { var days = 0, lastDay = Int.min, sumLat = 0.0, sumLon = 0.0, count = 0 }
        struct Grid {
            var index: [Int: Int] = [:]
            var cells: [Cell] = [] // в порядке появления: при равенстве дней побеждает первая клетка

            mutating func add(key: Int, day: Int, lat: Double, lon: Double) {
                let at: Int
                if let existing = index[key] { at = existing } else { at = cells.count; index[key] = at; cells.append(Cell()) }
                if cells[at].lastDay != day { cells[at].days += 1; cells[at].lastDay = day }
                cells[at].sumLat += lat
                cells[at].sumLon += lon
                cells[at].count += 1
            }

            func best() -> Home? {
                var top: Cell?
                for cell in cells where cell.days > (top?.days ?? -1) { top = cell }
                return top.map { Home(latitude: $0.sumLat / Double($0.count), longitude: $0.sumLon / Double($0.count), days: $0.days, isFallback: false) }
            }
        }
        let cell = { (value: Double) in Int((value * homeCellsPerDegree + 0.5).rounded(.down)) } // как Math.round
        var perYear: [Int: Grid] = [:], all = Grid()
        for i in 0..<s.count {
            let key = cell(s.latitude[i]) * 10_000 + cell(s.longitude[i])
            perYear[year[i], default: Grid()].add(key: key, day: day[i], lat: s.latitude[i], lon: s.longitude[i])
            all.add(key: key, day: day[i], lat: s.latitude[i], lon: s.longitude[i])
        }
        let overall = all.best() ?? Home(latitude: 0, longitude: 0, days: 0, isFallback: true)
        var homes: [Int: Home] = [:]
        for (y, grid) in perYear {
            if let home = grid.best(), home.days >= minHomeDays {
                homes[y] = home
            } else {
                homes[y] = Home(latitude: overall.latitude, longitude: overall.longitude, days: overall.days, isFallback: true)
            }
        }
        return (homes, overall)
    }

    /// Страна дома: чаще всего встречается у снимков в полосе «дома».
    private static func mostCommonCountry(_ s: LibrarySnapshot, band: [Int]) -> String {
        var counts: [String: Int] = [:], order: [String] = []
        for i in 0..<s.count where band[i] == 0 {
            let country = s.places[Int(s.place[i])].country
            guard !country.isEmpty else { continue }
            if counts[country] == nil { order.append(country) }
            counts[country, default: 0] += 1
        }
        var best = "", bestCount = 0
        for country in order where counts[country, default: 0] > bestCount {
            best = country
            bestCount = counts[country, default: 0]
        }
        return best
    }
}
