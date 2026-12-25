import MapKit

struct CountryShape {
    let code: String
    let name: String
    let continent: String
    let colorIndex: Int // MAPCOLOR7 из Natural Earth: 1...7, у соседей всегда разный
    let polygon: MKMultiPolygon
}

/// Полигоны стран Natural Earth 1:50m (общественное достояние) из ресурсов приложения.
/// С чем сравнивается счётчик посещённых стран на вкладке Countries; выбирается в Settings
enum CountryGoal: String, CaseIterable, Identifiable {
    case world, europe

    static let key = "countryGoal"

    var id: String { rawValue }
    var codes: Set<String> { self == .world ? Countries.world : Countries.europe }
    var title: String { self == .world ? "World (\(codes.count))" : "Europe (\(codes.count))" }

    /// «12 of 195 countries», «12 of 44 European countries»
    func progress(_ visited: Int) -> String {
        "\(visited) of \(codes.count) \(self == .world ? "countries" : "European countries")"
    }

    /// Посещённое вне списка: в мире это территории не из списка ООН (Гонконг, Гренландия, Косово)
    func rest(_ count: Int) -> String {
        self == .world ? "and \(Format.number(count)) more outside the UN list" : "and \(Format.countries(count)) outside Europe"
    }
}

enum Countries {
    /// 44 государства Европы по геосхеме ООН: с Россией и Ватиканом, без Турции, Кипра и Закавказья
    static let europe: Set<String> = [
        "BY", "BG", "CZ", "HU", "MD", "PL", "RO", "RU", "SK", "UA",
        "DK", "EE", "FI", "IS", "IE", "LV", "LT", "NO", "SE", "GB",
        "AL", "AD", "BA", "HR", "GR", "VA", "IT", "MT", "ME", "MK", "PT", "SM", "RS", "SI", "ES",
        "AT", "BE", "FR", "DE", "LI", "LU", "MC", "NL", "CH",
    ]

    /// 195 государств мира: 193 члена ООН и два государства-наблюдателя (Ватикан и Палестина)
    static let world: Set<String> = europe.union([
        "DZ", "AO", "BJ", "BW", "BF", "BI", "CV", "CM", "CF", "TD", "KM", "CG", "CD", "CI", "DJ", "EG", "GQ", "ER", "SZ", "ET",
        "GA", "GM", "GH", "GN", "GW", "KE", "LS", "LR", "LY", "MG", "MW", "ML", "MR", "MU", "MA", "MZ", "NA", "NE", "NG", "RW",
        "ST", "SN", "SC", "SL", "SO", "ZA", "SS", "SD", "TZ", "TG", "TN", "UG", "ZM", "ZW",
        "AF", "AM", "AZ", "BH", "BD", "BT", "BN", "KH", "CN", "CY", "GE", "IN", "ID", "IR", "IQ", "IL", "JP", "JO", "KZ", "KW",
        "KG", "LA", "LB", "MY", "MV", "MN", "MM", "NP", "KP", "OM", "PK", "PH", "QA", "SA", "SG", "KR", "LK", "SY", "TJ", "TH",
        "TL", "TR", "TM", "AE", "UZ", "VN", "YE", "PS",
        "AG", "BS", "BB", "BZ", "CA", "CR", "CU", "DM", "DO", "SV", "GD", "GT", "HT", "HN", "JM", "MX", "NI", "PA", "KN", "LC",
        "VC", "TT", "US",
        "AR", "BO", "BR", "CL", "CO", "EC", "GY", "PY", "PE", "SR", "UY", "VE",
        "AU", "FJ", "KI", "MH", "FM", "NR", "NZ", "PW", "PG", "WS", "SB", "TO", "TV", "VU",
    ])

    static let shapes: [String: CountryShape] = load()

    static func name(_ code: String, fallback: String) -> String {
        shapes[code]?.name ?? (fallback.isEmpty ? code : fallback)
    }

    static func flag(_ code: String) -> String {
        guard code.count == 2, code.unicodeScalars.allSatisfy({ (65...90).contains($0.value) }) else { return "" }
        return String(String.UnicodeScalarView(code.unicodeScalars.compactMap { UnicodeScalar(0x1F1E6 + $0.value - 65) }))
    }

    private static func load() -> [String: CountryShape] {
        guard let url = Bundle.main.url(forResource: "countries", withExtension: "geojson"),
              let data = try? Data(contentsOf: url),
              let objects = try? MKGeoJSONDecoder().decode(data) else { return [:] }
        var polygons: [String: [MKPolygon]] = [:], meta: [String: [String: Any]] = [:]
        for case let feature as MKGeoJSONFeature in objects {
            guard let properties = feature.properties.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }),
                  let code = properties["code"] as? String else { continue }
            for geometry in feature.geometry {
                if let multi = geometry as? MKMultiPolygon { polygons[code, default: []] += multi.polygons }
                if let single = geometry as? MKPolygon { polygons[code, default: []].append(single) }
            }
            meta[code] = meta[code] ?? properties
        }
        return polygons.reduce(into: [:]) { result, entry in
            let properties = meta[entry.key] ?? [:]
            result[entry.key] = CountryShape(code: entry.key, name: properties["name"] as? String ?? entry.key,
                                             continent: properties["continent"] as? String ?? "",
                                             colorIndex: properties["color"] as? Int ?? 1, polygon: MKMultiPolygon(entry.value))
        }
    }
}
