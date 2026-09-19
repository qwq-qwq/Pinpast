import AppKit
import Photos

/// Кеш превью: готовые снимки в памяти, найденные PHAsset и буфер ближайших кадров хронологии.
/// Менеджер PhotoKit один на приложение: запросы буфера и панели попадают в одну очередь.
@MainActor
final class PhotoCache {
    static let shared = PhotoCache()

    /// Примерно полторы сотни превью панели: держать в памяти больше незачем
    private static let byteLimit = 128 * 1024 * 1024
    /// Сколько кадров хронологии держать наготове перед показом
    static let bufferSize = 5

    let manager = PHCachingImageManager()

    private let images = NSCache<NSString, NSImage>()
    private var assets: [String: PHAsset] = [:]
    /// Снимки буфера, которые грузятся прямо сейчас
    private var loading: [String: PHImageRequestID] = [:]

    private init() {
        images.totalCostLimit = Self.byteLimit
    }

    // MARK: - Готовые превью

    private static func key(uuid: String, size: CGSize, contentMode: PHImageContentMode) -> NSString {
        "\(uuid)|\(Int(size.width))x\(Int(size.height))|\(contentMode.rawValue)" as NSString
    }

    func image(uuid: String, size: CGSize, contentMode: PHImageContentMode) -> NSImage? {
        images.object(forKey: Self.key(uuid: uuid, size: size, contentMode: contentMode))
    }

    func store(_ image: NSImage, uuid: String, size: CGSize, contentMode: PHImageContentMode) {
        images.setObject(image, forKey: Self.key(uuid: uuid, size: size, contentMode: contentMode), cost: Self.cost(image))
    }

    /// Байты пикселей, а не логический размер: превью приходит в масштабе экрана
    private static func cost(_ image: NSImage) -> Int {
        guard let rep = image.representations.first else { return Int(image.size.width * image.size.height) * 4 }
        return rep.pixelsWide * rep.pixelsHigh * 4
    }

    // MARK: - Снимки медиатеки

    /// PHAsset по uuid. Найденные держим у себя: иначе каждый показ идёт в базу PhotoKit
    func asset(uuid: String) -> PHAsset? {
        if let asset = assets[uuid] { return asset }
        let identifier = PhotosBridge.localIdentifier(uuid)
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil }
        assets[uuid] = asset
        return asset
    }

    /// Снимка нет или он изменился: следующий запрос пойдёт в PhotoKit заново
    func forget(uuid: String) {
        assets[uuid] = nil
    }

    func clear() {
        stopBuffer()
        images.removeAllObjects()
        assets.removeAll()
    }

    // MARK: - Буфер хронологии

    /// Грузит ближайшие кадры заранее и оставляет их в кеше: к моменту показа снимок уже готов.
    /// Снимки, вышедшие из окна, догружать незачем: их запросы отменяются.
    func buffer(uuids: [String], size: CGSize, contentMode: PHImageContentMode) {
        let wanted = Set(uuids.prefix(Self.bufferSize))
        for (uuid, request) in loading where !wanted.contains(uuid) {
            manager.cancelImageRequest(request)
            loading[uuid] = nil
        }
        for uuid in uuids.prefix(Self.bufferSize) {
            guard loading[uuid] == nil, image(uuid: uuid, size: size, contentMode: contentMode) == nil else { continue }
            let request = PhotosBridge.requestImage(uuid: uuid, size: size, contentMode: contentMode) { [weak self] _ in
                // Промежуточное превью в кеш не кладётся, и пока снимка там нет, запрос ещё идёт
                guard let self, self.image(uuid: uuid, size: size, contentMode: contentMode) != nil else { return }
                self.loading[uuid] = nil
            }
            if let request { loading[uuid] = request }
        }
    }

    func stopBuffer() {
        for request in loading.values { manager.cancelImageRequest(request) }
        loading.removeAll()
    }
}
