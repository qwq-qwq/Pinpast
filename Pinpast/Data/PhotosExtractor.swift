import Foundation

/// Извлечение точек из копии базы Photos (схема Photos на macOS 15-26).
/// Отбор как в osxphotos: исключается только корзина, скрытые кадры серий входят.
enum PhotosExtractor {
    static let messengerBundles: Set<String> = [
        "net.whatsapp.WhatsApp", "ph.telegra.Telegraph", "org.telegram.messenger", "com.apple.MobileSMS",
        "com.facebook.Messenger", "com.burbn.instagram", "com.hammerandchisel.discord", "com.viber.app",
        "com.skype.skype", "com.google.Gmail", "com.apple.mobilemail", "com.tinyspeck.chatlyio",
        "com.toyopagroup.picaboo", "com.zhiliaoapp.musically",
    ]
    static let cameraBundles: Set<String> = ["com.apple.camera", "com.apple.Camera", "com.apple.cameraapp"]
    static let airdropBundles: Set<String> = ["com.apple.sharingd", "com.apple.AirDrop", "com.apple.sharing"]

    private static let coreDataEpoch = 978_307_200.0 // 2001-01-01 в Unix-секундах
    private static let screenshotSubtype: Int64 = 10
    private static let burstSelected: Int64 = 8, burstKey: Int64 = 16 // ZAVALANCHEPICKTYPE
    private static let noCoordinate = -180.0

    static func extract(databasePath: String, progress: (Double) -> Void = { _ in }) throws -> LibrarySnapshot {
        let db = try SQLiteDatabase(path: databasePath)
        let authors = readAuthors(db)
        var total = 0
        try db.query("SELECT COUNT(*) FROM ZASSET WHERE ZTRASHEDSTATE = 0") { total = Int($0.int(0)) }

        var rows: [(time: Int64, offset: Int16, lat: Double, lon: Double, place: Int32, source: SourceGroup, video: Bool, author: Author, uuid: String)] = []
        var placeIndex: [Place: Int32] = [.unknown: 0]
        var places: [Place] = [.unknown]
        var junk: [String: Int] = [:]
        var noCoordinates = 0, seen = 0, skippedBursts = 0
        var zoneCache: [String: TimeZone?] = [:]

        let sql = """
            SELECT a.Z_PK, a.ZDATECREATED, a.ZLATITUDE, a.ZLONGITUDE, a.ZKIND, a.ZKINDSUBTYPE,
                   a.ZCLOUDBATCHPUBLISHDATE IS NOT NULL, aa.ZSYNDICATIONIDENTIFIER IS NOT NULL,
                   aa.ZTIMEZONEOFFSET, aa.ZIMPORTEDBYBUNDLEIDENTIFIER, aa.ZREVERSELOCATIONDATA, e.ZCAMERAMAKE,
                   a.ZAVALANCHEUUID IS NOT NULL, IFNULL(a.ZAVALANCHEPICKTYPE, 0), aa.ZTIMEZONENAME, a.ZUUID
            FROM ZASSET a
            LEFT JOIN ZADDITIONALASSETATTRIBUTES aa ON aa.ZASSET = a.Z_PK
            LEFT JOIN ZEXTENDEDATTRIBUTES e ON e.ZASSET = a.Z_PK
            WHERE a.ZTRASHEDSTATE = 0
            """
        try db.query(sql) { row in
            seen += 1
            if seen % 5000 == 0, total > 0 { progress(Double(seen) / Double(total)) }
            // Невыбранные кадры серий не входят, как в сетке Photos и в osxphotos
            let pick = row.int(13)
            if row.int(12) != 0, pick & burstSelected == 0, pick & burstKey == 0, pick != 0 { skippedBursts += 1; return }
            guard !row.isNull(2), !row.isNull(3), !row.isNull(1) else { noCoordinates += 1; return }
            let lat = row.double(2), lon = row.double(3)
            guard lat != noCoordinate, lon != noCoordinate else { noCoordinates += 1; return }
            if let reason = junkReason(lat: lat, lon: lon) { junk[reason, default: 0] += 1; return }

            var place = Place.unknown
            if let data = row.blob(10), let decoded = ReverseGeocoding.place(from: data) { place = decoded }
            let index: Int32
            if let existing = placeIndex[place] {
                index = existing
            } else {
                index = Int32(places.count)
                placeIndex[place] = index
                places.append(place)
            }
            let source = sourceGroup(
                subtype: row.int(5), bundle: row.text(9), sharedAlbum: row.int(6) != 0,
                syndicated: row.int(7) != 0, make: row.text(11)
            )
            let unixTime = row.double(1) + coreDataEpoch
            rows.append((
                time: Int64(unixTime.rounded(.down)),
                offset: offsetMinutes(seconds: row.int(8), zoneName: row.text(14), unixTime: unixTime, cache: &zoneCache),
                lat: rounded(lat), lon: rounded(lon), place: index, source: source,
                video: row.int(4) == 1, author: authors[row.int(0)] ?? .unknown, uuid: row.text(15) ?? ""
            ))
        }
        rows.sort { ($0.time, $0.offset, $0.lat, $0.lon) < ($1.time, $1.offset, $1.lat, $1.lon) }
        progress(1)

        return LibrarySnapshot(
            generated: Date(), assetCount: total - skippedBursts, noCoordinates: noCoordinates, junk: junk, places: places,
            time: rows.map(\.time), offsetMinutes: rows.map(\.offset), latitude: rows.map(\.lat),
            longitude: rows.map(\.lon), place: rows.map(\.place), source: rows.map(\.source),
            isVideo: rows.map(\.video), author: rows.map(\.author), uuid: rows.map(\.uuid)
        )
    }

    /// Смещение пояса как у osxphotos: по имени пояса на дату снимка (с летним временем), иначе из колонки.
    private static func offsetMinutes(seconds: Int64, zoneName: String?, unixTime: Double, cache: inout [String: TimeZone?]) -> Int16 {
        if let zoneName, !zoneName.isEmpty {
            let zone: TimeZone?
            if let cached = cache[zoneName] {
                zone = cached
            } else {
                zone = TimeZone(identifier: zoneName) ?? TimeZone(abbreviation: zoneName)
                cache[zoneName] = zone
            }
            if let zone { return Int16(zone.secondsFromGMT(for: Date(timeIntervalSince1970: unixTime)) / 60) }
        }
        return Int16((Double(seconds) / 60).rounded())
    }

    /// Автор в общей медиатеке iCloud по Z_PK ассета. Нет таблиц (старая схема или нет общей медиатеки): пусто.
    private static func readAuthors(_ db: SQLiteDatabase) -> [Int64: Author] {
        var authors: [Int64: Author] = [:]
        try? db.query("""
            SELECT c.Z3LIBRARYSCOPEASSETCONTRIBUTORS, MIN(CASE WHEN p.ZISCURRENTUSER = 1 THEN 1 ELSE 2 END)
            FROM ZASSETCONTRIBUTOR c JOIN ZSHAREPARTICIPANT p ON p.Z_PK = c.ZPARTICIPANT
            WHERE c.Z3LIBRARYSCOPEASSETCONTRIBUTORS IS NOT NULL
            GROUP BY c.Z3LIBRARYSCOPEASSETCONTRIBUTORS
            """) { row in
            authors[row.int(0)] = row.int(1) == 1 ? .me : .otherParticipant
        }
        return authors
    }

    static func sourceGroup(subtype: Int64, bundle: String?, sharedAlbum: Bool, syndicated: Bool, make: String?) -> SourceGroup {
        if subtype == screenshotSubtype { return .screenshot }
        if let bundle, messengerBundles.contains(bundle) { return .messenger }
        if let bundle, airdropBundles.contains(bundle) { return .airdrop }
        if sharedAlbum || syndicated { return .shared }
        if let bundle, cameraBundles.contains(bundle) { return .camera }
        if let make, !make.isEmpty { return .camera }
        return .other
    }

    /// Почему координаты мусорные, или nil, если выглядят правдоподобно.
    static func junkReason(lat: Double, lon: Double) -> String? {
        if !lat.isFinite || !lon.isFinite { return "NaN/Inf" }
        if abs(lat) > 90 || abs(lon) > 180 { return "out of range" }
        if lat == 0, lon == 0 { return "exactly (0, 0)" }
        if abs(lat) < 0.001, abs(lon) < 0.001 { return "Null Island" }
        if lat == lon { return "lat == lon" }
        return nil
    }

    private static func rounded(_ value: Double) -> Double { (value * 100_000).rounded() / 100_000 }
}
