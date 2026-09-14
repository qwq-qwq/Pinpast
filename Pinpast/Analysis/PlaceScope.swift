import Foundation

/// Фокус на месте: вторая маска точек поверх фильтра снимков, независимая от периода.
/// По ней строятся шкала времени, тепловая карта, сводка, карта и хронология. Стоянки и поездки
/// считаются по полной хронологии: иначе снимки одного города за годы слились бы в одну стоянку.
enum PlaceScope: Equatable {
    /// Ключ страны как в сводке: ISO-код, а без него имя от Photos
    case country(key: String, title: String)
    case city(name: String, countryKey: String, title: String)
    /// Место по короткому имени, как в списке мест
    case place(label: String)
    case circle(latitude: Double, longitude: Double, km: Double, title: String)

    var title: String {
        switch self {
        case let .country(_, title), let .city(_, _, title), let .circle(_, _, _, title): title
        case let .place(label): label
        }
    }

    /// Поездки без снимков попадают в фокус только по своей стране
    func allows(_ visit: ManualVisit) -> Bool {
        if case let .country(key, _) = self { return visit.code == key }
        return false
    }

    /// Точки в фокусе. Места сравниваются один раз на каждое место из Photos, а не на каждый снимок
    func mask(_ ds: Dataset) -> [Bool] {
        let s = ds.snapshot
        if case let .circle(latitude, longitude, km, _) = self {
            return (0..<ds.count).map { Geo.haversine(latitude, longitude, s.latitude[$0], s.longitude[$0]) <= km }
        }
        let byPlace = s.places.indices.map { matches(s.places[$0], label: ds.placeLabels[$0]) }
        return (0..<ds.count).map { byPlace[Int(s.place[$0])] }
    }

    private func matches(_ place: Place, label: String) -> Bool {
        let countryKey = place.code.isEmpty ? place.country : place.code
        switch self {
        case let .country(key, _): return !key.isEmpty && countryKey == key
        case let .city(name, key, _): return !name.isEmpty && place.city == name && countryKey == key
        case let .place(target): return !target.isEmpty && label == target
        case .circle: return false
        }
    }
}
