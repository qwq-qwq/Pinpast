import Foundation

/// Даты как номер дня от 1970-01-01 (местное время снимка) и русские подписи.
enum Format {
    static let secondsPerDay: Int64 = 86_400

    private static let monthsGenitive = ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]
    static let monthsShort = ["янв", "фев", "мар", "апр", "май", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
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

    static func dayText(_ dayNumber: Int, withYear: Bool = true) -> String {
        let c = civil(dayNumber)
        let text = "\(c.day) \(monthsGenitive[c.month - 1])"
        return withYear ? "\(text) \(c.year)" : text
    }

    static func range(_ d0: Int, _ d1: Int) -> String {
        if d0 == d1 { return dayText(d0) }
        let a = civil(d0), b = civil(d1)
        if a.year != b.year { return "\(dayText(d0)) - \(dayText(d1))" }
        if a.month != b.month { return "\(dayText(d0, withYear: false)) - \(dayText(d1))" }
        return "\(a.day)-\(dayText(d1))"
    }

    static func number(_ value: Int) -> String {
        numberFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func km(_ km: Double) -> String {
        let value = km < 10 ? String(format: "%.1f", km).replacingOccurrences(of: ".", with: ",") : number(Int(km.rounded()))
        return "\(value) км"
    }

    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let m10 = n % 10, m100 = n % 100
        if m10 == 1, m100 != 11 { return one }
        if (2...4).contains(m10), !(12...14).contains(m100) { return few }
        return many
    }

    static func days(_ n: Int) -> String { "\(number(n)) \(plural(n, "день", "дня", "дней"))" }
    static func photos(_ n: Int) -> String { "\(number(n)) \(plural(n, "снимок", "снимка", "снимков"))" }
    static func cities(_ n: Int) -> String { "\(number(n)) \(plural(n, "город", "города", "городов"))" }
    static func countries(_ n: Int) -> String { "\(number(n)) \(plural(n, "страна", "страны", "стран"))" }

    /// «около 23 дней»: после «около» родительный падеж; один день без «около»
    static func aboutDays(_ n: Int) -> String {
        n == 1 ? "1 день" : "около \(number(n)) \(n % 10 == 1 && n % 100 != 11 ? "дня" : "дней")"
    }
}
