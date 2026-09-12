import Foundation

enum StorageError: LocalizedError {
    case libraryNotFound(String)
    case noPermission
    case notEnoughSpace(neededBytes: Int64)

    var errorDescription: String? {
        switch self {
        case let .libraryNotFound(path): "Медиатека Photos не найдена: \(path)"
        case .noPermission: "Нет доступа к медиатеке Photos. Приложению нужен полный доступ к диску."
        case let .notEnoughSpace(needed):
            "Для копии базы Photos не хватает места: нужно около \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file))."
        }
    }
}

/// Файлы приложения в ~/Library/Application Support/Pinpast и доступ к медиатеке Photos.
struct Storage {
    let directory: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appending(path: "Pinpast", directoryHint: .isDirectory)
        Self.migrateFromPhotoMap(base: base, to: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Приложение называлось PhotoMap (bundle id app.perek.rest.PhotoMap): при первом запуске под новым именем
    /// папка данных переезжает, а настройки вида копируются из прежнего домена
    private static func migrateFromPhotoMap(base: URL, to directory: URL) {
        let fileManager = FileManager.default
        let old = base.appending(path: "PhotoMap", directoryHint: .isDirectory)
        if !fileManager.fileExists(atPath: directory.path), fileManager.fileExists(atPath: old.path) {
            try? fileManager.moveItem(at: old, to: directory)
        }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedFromPhotoMap"), let previous = UserDefaults(suiteName: "app.perek.rest.PhotoMap") else { return }
        for key in ["mapMode", "listTab", "baseMap", "playbackPhoto", "playbackRate"] where defaults.object(forKey: key) == nil {
            if let value = previous.object(forKey: key) { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: "migratedFromPhotoMap")
    }

    var libraryURL: URL { directory.appending(path: "library.json") }
    var manualURL: URL { directory.appending(path: "manual.json") }
    private var copyURL: URL { directory.appending(path: "Photos-copy.sqlite") }

    var photosLibraryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Pictures/Photos Library.photoslibrary", directoryHint: .isDirectory)
    }

    private var photosDatabaseURL: URL { photosLibraryURL.appending(path: "database/Photos.sqlite") }

    func loadLibrary() throws -> LibrarySnapshot? {
        guard FileManager.default.fileExists(atPath: libraryURL.path) else { return nil }
        return try JSONDecoder().decode(LibrarySnapshot.self, from: Data(contentsOf: libraryURL))
    }

    func saveLibrary(_ snapshot: LibrarySnapshot) throws {
        try JSONEncoder().encode(snapshot).write(to: libraryURL, options: .atomic)
    }

    /// manual.json правится руками; при первом запуске создаётся пустой шаблон с подсказкой.
    func loadManual() throws -> ManualData {
        if !FileManager.default.fileExists(atPath: manualURL.path) {
            try Data(Self.manualTemplate.utf8).write(to: manualURL, options: .atomic)
        }
        return try JSONDecoder().decode(ManualData.self, from: Data(contentsOf: manualURL))
    }

    /// Копия базы Photos рядом с данными приложения. Её нужно удалить после извлечения.
    func copyPhotosDatabase() throws -> URL {
        let source = photosDatabaseURL
        guard FileManager.default.fileExists(atPath: source.path) else { throw StorageError.libraryNotFound(photosLibraryURL.path) }
        // Без полного доступа к диску TCC не пускает к библиотеке: проверяем до долгого копирования
        do {
            try FileHandle(forReadingFrom: source).close()
        } catch {
            throw StorageError.noPermission
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size] as? Int64) ?? 0
        let free = (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        let needed = size + 500_000_000
        guard free > needed else { throw StorageError.notEnoughSpace(neededBytes: needed) }

        removeCopy()
        do {
            try SQLiteDatabase.backup(from: source.path, to: copyURL.path)
        } catch {
            // Photos держит эксклюзивную блокировку: копируем файлы базы как есть, вместе с журналом
            removeCopy()
            for suffix in ["", "-wal"] {
                let from = URL(fileURLWithPath: source.path + suffix)
                guard FileManager.default.fileExists(atPath: from.path) else { continue }
                try FileManager.default.copyItem(at: from, to: URL(fileURLWithPath: copyURL.path + suffix))
            }
            try SQLiteDatabase.makeStandalone(copyURL.path)
        }
        return copyURL
    }

    func removeCopy() {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: copyURL.path + suffix)
        }
    }

    private static let manualTemplate = """
    {
      "_": "Поездки без снимков и места, где вас точно не было. Страна: ISO-код (HR, BY). Точность до года; даты можно уточнить полями from и to (ГГГГ-ММ-ДД). days у поездки: сколько дней всего; у мест можно указать days и note.",
      "visits": [],
      "notThere": []
    }

    """
}
