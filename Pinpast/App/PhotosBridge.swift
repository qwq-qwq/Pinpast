import AppKit
import os
import Photos

/// Сами снимки: превью через PhotoKit и показ в приложении Фото. Медиатека только читается.
@MainActor
enum PhotosBridge {
    enum Access { case allowed, notDetermined, denied }

    nonisolated static let log = Logger(subsystem: "app.perek.rest.Pinpast", category: "photos")

    static var access: Access {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited: .allowed
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    static func requestAccess() async -> Access {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return access
    }

    static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!

    /// Идентификатор PhotoKit и AppleScript для ZUUID из базы
    static func localIdentifier(_ uuid: String) -> String { "\(uuid)/L0/001" }

    /// Готовое превью из кеша: показывается сразу, без запроса к PhotoKit
    static func cachedImage(uuid: String, size: CGSize, contentMode: PHImageContentMode = .aspectFill) -> NSImage? {
        PhotoCache.shared.image(uuid: uuid, size: size, contentMode: contentMode)
    }

    /// Грузит ближайшие кадры хронологии заранее: к показу снимок уже лежит в кеше
    static func buffer(uuids: [String], size: CGSize, contentMode: PHImageContentMode) {
        PhotoCache.shared.buffer(uuids: uuids, size: size, contentMode: contentMode)
    }

    static func stopBuffer() {
        PhotoCache.shared.stopBuffer()
    }

    /// Данные обновили: прежние превью могли устареть
    static func clearCache() {
        PhotoCache.shared.clear()
    }

    /// Превью снимка: сначала быстрое, затем точное; с fast только быстрое, для хронологии.
    /// Готовое превью отдаётся из кеша сразу, без запроса, поэтому возвращается nil: отменять нечего.
    /// update(nil) без запроса, если снимка уже нет в медиатеке.
    static func requestImage(uuid: String, size: CGSize, contentMode: PHImageContentMode = .aspectFill, fast: Bool = false,
                             update: @escaping @MainActor (NSImage?) -> Void) -> PHImageRequestID? {
        if let cached = PhotoCache.shared.image(uuid: uuid, size: size, contentMode: contentMode) {
            update(cached)
            return nil
        }
        let identifier = localIdentifier(uuid)
        guard let asset = PhotoCache.shared.asset(uuid: uuid) else {
            log.error("Превью: PhotoKit не нашёл \(identifier, privacy: .public)")
            update(nil)
            return nil
        }
        log.debug("Превью: запрос \(identifier, privacy: .public)")
        let options = PHImageRequestOptions()
        options.deliveryMode = fast ? .fastFormat : .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true // оригинал может лежать только в iCloud
        return PhotoCache.shared.manager.requestImage(for: asset, targetSize: size, contentMode: contentMode, options: options) { image, info in
            let summary = image.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "без изображения"
            let degraded = info?[PHImageResultIsDegradedKey] as? Bool ?? false
            if let error = info?[PHImageErrorKey] as? Error {
                PhotosBridge.log.error("Превью: \(summary, privacy: .public), ошибка \(String(describing: error), privacy: .public)")
            } else {
                PhotosBridge.log.debug("Превью: \(summary, privacy: .public), промежуточное \(degraded)")
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // В кеш только окончательное превью: промежуточное размыто, быстрое годится лишь на время показа
                    if let image, !degraded { PhotoCache.shared.store(image, uuid: uuid, size: size, contentMode: contentMode) }
                    if image == nil { PhotoCache.shared.forget(uuid: uuid) }
                    update(image)
                }
            }
        }
    }

    static func cancel(_ request: PHImageRequestID) {
        PhotoCache.shared.manager.cancelImageRequest(request)
    }

    /// Показывает снимок в Фото. AppleScript идёт отдельным процессом: холодный запуск Фото не держит интерфейс.
    static func openInPhotos(uuid: String, completion: @escaping @MainActor (Bool) -> Void) {
        let identifier = localIdentifier(uuid)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "tell application \"Photos\"",
            "-e", "activate",
            "-e", "spotlight media item id \"\(identifier)\"",
            "-e", "end tell",
        ]
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            PhotosBridge.log.notice("Открыть в Фото: osascript код \(status), \(message, privacy: .public)")
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(status == 0) } }
        }
        log.notice("Открыть в Фото: \(identifier, privacy: .public)")
        do {
            try process.run()
        } catch {
            completion(false)
        }
    }
}
