import MapKit

struct CountryShape {
    let code: String
    let nameRU: String
    let continent: String
    let colorIndex: Int // MAPCOLOR7 из Natural Earth: 1...7, у соседей всегда разный
    let polygon: MKMultiPolygon
}

/// Полигоны стран Natural Earth 1:50m (общественное достояние) из ресурсов приложения.
enum Countries {
    /// 44 государства Европы по геосхеме ООН: с Россией и Ватиканом, без Турции, Кипра и Закавказья
    static let europe: Set<String> = [
        "BY", "BG", "CZ", "HU", "MD", "PL", "RO", "RU", "SK", "UA",
        "DK", "EE", "FI", "IS", "IE", "LV", "LT", "NO", "SE", "GB",
        "AL", "AD", "BA", "HR", "GR", "VA", "IT", "MT", "ME", "MK", "PT", "SM", "RS", "SI", "ES",
        "AT", "BE", "FR", "DE", "LI", "LU", "MC", "NL", "CH",
    ]

    static let shapes: [String: CountryShape] = load()

    static func name(_ code: String, fallback: String) -> String {
        shapes[code]?.nameRU ?? (fallback.isEmpty ? code : fallback)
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
            result[entry.key] = CountryShape(code: entry.key, nameRU: properties["name_ru"] as? String ?? entry.key,
                                             continent: properties["continent"] as? String ?? "",
                                             colorIndex: properties["color"] as? Int ?? 1, polygon: MKMultiPolygon(entry.value))
        }
    }
}
