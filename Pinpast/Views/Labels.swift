import Foundation

/// Подписи поездок и строк списков.
enum Labels {
    static func trip(_ trip: Trip) -> String {
        if trip.isManual { return Countries.name(trip.country, fallback: trip.country) }
        if trip.countries.count >= 3 { return trip.countries.joined(separator: ", ") }
        let rest = trip.countries.filter { $0 != trip.country }
        let label = ([trip.city, trip.country] + rest).filter { !$0.isEmpty }.joined(separator: ", ")
        return label.isEmpty ? "Место не определено" : label
    }

    static func tripMeta(_ trip: Trip) -> String {
        if trip.isManual {
            return [String(Format.year(trip.startDay)), trip.places.joined(separator: ", "),
                    trip.days > 0 ? Format.aboutDays(trip.days) : "", "без снимков"].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        return "\(Format.range(trip.startDay, trip.endDay)), \(Format.days(trip.length)), до \(Format.km(trip.maxDistance))"
    }

    static func years(_ first: Int, _ last: Int) -> String {
        let a = Format.year(first), b = Format.year(last)
        return a == b ? String(a) : "\(a)-\(b)"
    }

    /// «, 21 город»; у Ватикана города нет, и пустой счётчик не показывается
    static func citiesSuffix(_ n: Int) -> String { n > 0 ? ", \(Format.cities(n))" : "" }
}
