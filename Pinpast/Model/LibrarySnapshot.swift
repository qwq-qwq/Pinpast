import Foundation

/// Группа источника снимка. «Только мои снимки» оставляет camera.
enum SourceGroup: UInt8, Codable, CaseIterable {
    case camera, messenger, airdrop, shared, screenshot, other

    var title: String {
        switch self {
        case .camera: "Своя камера"
        case .messenger: "Мессенджер"
        case .airdrop: "AirDrop"
        case .shared: "Общий альбом"
        case .screenshot: "Скриншот"
        case .other: "Прочее"
        }
    }
}

/// Кто добавил снимок в общую медиатеку iCloud.
enum Author: UInt8, Codable {
    case unknown = 0      // нет записи: личная медиатека или общий альбом
    case me = 1
    case otherParticipant = 2
}

/// Место из reverse-geocoding Photos.
struct Place: Codable, Hashable {
    var name = ""     // как в Photos: «Rynok Square, Lviv, Ukraine»
    var city = ""
    var country = ""
    var code = ""     // ISO 3166-1 alpha-2
    var state = ""    // область или штат

    static let unknown = Place()
}

/// Всё, что извлечено из копии базы Photos. Точки хранятся колонками и отсортированы по времени:
/// так файл компактнее, а анализ идёт по массивам без лишних объектов.
struct LibrarySnapshot: Codable {
    var generated: Date
    var assetCount: Int
    var noCoordinates: Int
    var junk: [String: Int]

    /// places[0] = неизвестное место
    var places: [Place]

    var time: [Int64]          // Unix-секунды UTC
    var offsetMinutes: [Int16] // местное время = time + offset * 60
    var latitude: [Double]
    var longitude: [Double]
    var place: [Int32]
    var source: [SourceGroup]
    var isVideo: [Bool]
    var author: [Author]
    /// ZUUID ассета: по нему PhotoKit и Фото находят сам снимок. В данных, сохранённых до появления поля, его нет
    var uuid: [String]?

    var count: Int { time.count }
}
