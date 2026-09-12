import Foundation

/// Разбор ZREVERSELOCATIONDATA: архив NSKeyedArchiver с приватными классами Photos.
/// Классы подменяются своими, читаются только нужные ключи.
enum ReverseGeocoding {
    // Типы мест Photos (placeType)
    private static let countryType = 1, stateType = 2, cityType = 4, oceanType = 7, areaOfInterestType = 8
    private static let inlandWaterType = 9, regionType = 11

    static func place(from data: Data) -> Place? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = false
        unarchiver.decodingFailurePolicy = .setErrorAndReturn // исключение NSKeyedUnarchiver из Swift не перехватить
        unarchiver.setClass(LocationInfo.self, forClassName: "PLRevGeoLocationInfo")
        unarchiver.setClass(MapItem.self, forClassName: "PLRevGeoMapItem")
        unarchiver.setClass(PlaceInfo.self, forClassName: "PLRevGeoMapItemAdditionalPlaceInfo")
        unarchiver.setClass(Ignored.self, forClassName: "CNPostalAddress")
        defer { unarchiver.finishDecoding() }
        guard let info = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? LocationInfo else { return nil }

        // Для каждого типа берётся самое мелкое по площади место; при равной площади первое, как в Photos
        var smallest: [Int: PlaceInfo] = [:]
        for item in info.mapItem?.sortedPlaceInfos ?? [] {
            if let current = smallest[item.placeType], current.area <= item.area { continue }
            smallest[item.placeType] = item
        }
        let name = { (type: Int) in smallest[type]?.name ?? "" }

        // Полное имя как у osxphotos для Photos 5+: первое место каждого типа по порядку
        // достопримечательность, регион, город, область, страна, внутренние воды, океан
        let parts = [areaOfInterestType, regionType, cityType, stateType, countryType, inlandWaterType, oceanType]
            .map(name).filter { !$0.isEmpty }

        let code = (info.countryCode ?? "").uppercased()
        return Place(
            name: parts.joined(separator: ", "),
            city: name(cityType),
            country: name(countryType).isEmpty ? code : name(countryType),
            code: code,
            state: name(stateType)
        )
    }
}

@objc(PMRevGeoLocationInfo)
private final class LocationInfo: NSObject, NSCoding {
    let countryCode: String?
    let mapItem: MapItem?

    init?(coder: NSCoder) {
        countryCode = coder.decodeObject(forKey: "countryCode") as? String
        mapItem = coder.decodeObject(forKey: "mapItem") as? MapItem
    }

    func encode(with coder: NSCoder) {}
}

@objc(PMRevGeoMapItem)
private final class MapItem: NSObject, NSCoding {
    let sortedPlaceInfos: [PlaceInfo]

    init?(coder: NSCoder) {
        sortedPlaceInfos = coder.decodeObject(forKey: "sortedPlaceInfos") as? [PlaceInfo] ?? []
    }

    func encode(with coder: NSCoder) {}
}

@objc(PMRevGeoPlaceInfo)
private final class PlaceInfo: NSObject, NSCoding {
    let name: String
    let area: Double
    let placeType: Int

    init?(coder: NSCoder) {
        // name и placeType лежат ссылками на объекты, area простым числом; читаем оба варианта
        name = coder.decodeObject(forKey: "name") as? String ?? ""
        area = (coder.decodeObject(forKey: "area") as? NSNumber)?.doubleValue ?? coder.decodeDouble(forKey: "area")
        placeType = (coder.decodeObject(forKey: "placeType") as? NSNumber)?.intValue ?? coder.decodeInteger(forKey: "placeType")
    }

    func encode(with coder: NSCoder) {}
}

@objc(PMRevGeoIgnored)
private final class Ignored: NSObject, NSCoding {
    init?(coder: NSCoder) {}
    func encode(with coder: NSCoder) {}
}
