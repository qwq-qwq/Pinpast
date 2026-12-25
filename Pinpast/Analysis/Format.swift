import Foundation

/// Единицы расстояния в подписях; расчёты всегда в километрах. Выбирается в Settings
enum DistanceUnit: String, CaseIterable, Identifiable {
    case automatic, kilometers, miles

    static let key = "distanceUnit"

    static var current: DistanceUnit {
        UserDefaults.standard.string(forKey: key).flatMap(DistanceUnit.init) ?? .automatic
    }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .kilometers: "Kilometers"
        case .miles: "Miles"
        }
    }

    /// Automatic берёт систему мер из настроек macOS: мили там, где она не метрическая (США, Великобритания)
    var usesMiles: Bool {
        switch self {
        case .automatic: Locale.current.measurementSystem != .metric
        case .kilometers: false
        case .miles: true
        }
    }
}

/// Даты как номер дня от 1970-01-01 (местное время снимка) и английские подписи.
enum Format {
    static let secondsPerDay: Int64 = 86_400

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    static func day(localSeconds: Int64) -> Int {
        Int(localSeconds >= 0 ? localSeconds / secondsPerDay : (localSeconds - secondsPerDay + 1) / secondsPerDay)
    }

    /// «14:32» по местному времени снимка
    static func clock(localSeconds: Int64) -> String {
        let minutes = Int((localSeconds % secondsPerDay + secondsPerDay) % secondsPerDay) / 60
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// Гражданская дата по номеру дня (алгоритм Говарда Хиннанта): без Calendar, быстро на десятках тысяч точек.
    static func civil(_ dayNumber: Int) -> (year: Int, month: Int, day: Int) {
        let z = dayNumber + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (month <= 2 ? 1 : 0), month, doy - (153 * mp + 2) / 5 + 1)
    }

    static func day(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }

    /// «ГГГГ-ММ-ДД» из manual.json
    static func day(iso: String) -> Int? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? day(year: parts[0], month: parts[1], day: parts[2]) : nil
    }

    static func year(_ dayNumber: Int) -> Int { civil(dayNumber).year }
    static func yearStart(_ year: Int) -> Int { day(year: year, month: 1, day: 1) }
    static func monthKey(_ dayNumber: Int) -> Int { let c = civil(dayNumber); return c.year * 12 + c.month - 1 }

    /// «Aug 25, 2025», без года «Aug 25»
    static func dayText(_ dayNumber: Int, withYear: Bool = true) -> String {
        let c = civil(dayNumber)
        let text = "\(months[c.month - 1]) \(c.day)"
        return withYear ? "\(text), \(c.year)" : text
    }

    /// «Aug 25-31, 2025», «Aug 25 - Sep 3, 2025», «Dec 28, 2024 - Jan 3, 2025»
    static func range(_ d0: Int, _ d1: Int) -> String {
        if d0 == d1 { return dayText(d0) }
        let a = civil(d0), b = civil(d1)
        if a.year != b.year { return "\(dayText(d0)) - \(dayText(d1))" }
        if a.month != b.month { return "\(dayText(d0, withYear: false)) - \(dayText(d1))" }
        return "\(dayText(d0, withYear: false))-\(b.day), \(b.year)"
    }

    static func number(_ value: Int) -> String {
        numberFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private static let kmPerMile = 1.609_344

    /// Расстояние в выбранных единицах: «3,912 km» или «2,431 mi»; меньше 10 с одним знаком после запятой
    static func distance(km: Double) -> String {
        let miles = DistanceUnit.current.usesMiles
        let amount = miles ? km / kmPerMile : km
        let value = amount < 10 ? String(format: "%.1f", amount) : number(Int(amount.rounded()))
        return "\(value) \(miles ? "mi" : "km")"
    }

    /// Порог из правил расчёта (30, 300, 1500 км): в километрах как есть, в милях округлён до двух значащих цифр («19», «190», «930»)
    static func threshold(km: Double) -> String {
        guard DistanceUnit.current.usesMiles else { return number(Int(km.rounded())) }
        let miles = km / kmPerMile
        let step = pow(10, max(0, (log10(miles)).rounded(.down) - 1))
        return number(Int((miles / step).rounded() * step))
    }

    static var unitName: String { DistanceUnit.current.usesMiles ? "mi" : "km" }

    static func plural(_ n: Int, _ one: String, _ other: String) -> String { n == 1 ? one : other }

    static func days(_ n: Int) -> String { "\(number(n)) \(plural(n, "day", "days"))" }
    static func photos(_ n: Int) -> String { "\(number(n)) \(plural(n, "photo", "photos"))" }
    static func cities(_ n: Int) -> String { "\(number(n)) \(plural(n, "city", "cities"))" }
    static func countries(_ n: Int) -> String { "\(number(n)) \(plural(n, "country", "countries"))" }

    /// «about 23 days»; один день без «about»
    static func aboutDays(_ n: Int) -> String { n == 1 ? "1 day" : "about \(number(n)) days" }
}
