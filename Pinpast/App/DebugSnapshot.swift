#if DEBUG
import AppKit

/// Отладочный снимок окна без разрешения на запись экрана: приложение рисует своё окно само.
/// Запуск: -PinpastSnapshotPath путь.png, по желанию -mapMode, -listTab, -baseMap satellite, -PinpastAppearance dark, -PinpastYear 2024,
/// -PinpastSettings YES (снять окно настроек), -PinpastPlayback 0.6 (доля показанных снимков хронологии), -PinpastTripDay 2025-08-24 (поездка, в которую входит этот день),
/// -PinpastRange 2025-08-21,2025-08-27 (период), -PinpastScope country:UA (фокус на месте: country:KEY, city:NAME|KEY, place:LABEL,
/// circle:LAT,LON,KM). Боковая панель на снимке всегда развёрнута.
/// Сохраняет PNG и закрывается.
@MainActor
enum DebugSnapshot {
    /// Просьба к окну развернуть боковую панель: сохранённое состояние может её прятать
    static let showSidebar = Notification.Name("PinpastDebugShowSidebar")

    static func runIfRequested(store: LibraryStore, focus: MapFocus, playback: Playback) async {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey: "PinpastSnapshotPath") else { return }
        if let appearance = defaults.string(forKey: "PinpastAppearance") {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if let window = NSApp.windows.first(where: { $0.isVisible }) {
            window.setContentSize(NSSize(width: 1440, height: 900))
            window.ignoresMouseEvents = true // курсор над окном не должен включать подсказки наведения
            NotificationCenter.default.post(name: showSidebar, object: nil)
        }
        try? await Task.sleep(for: .milliseconds(600)) // рамку года карта должна считать уже под новый размер окна
        NotificationCenter.default.post(name: showSidebar, object: nil) // первое уведомление бывает раньше, чем окно на него подпишется
        let year = defaults.integer(forKey: "PinpastYear")
        if year > 0 {
            store.selectYear(year)
            focus.show(store.summary?.box.map { .box($0) })
        }
        if let iso = defaults.string(forKey: "PinpastTripDay"), let day = Format.day(iso: iso),
           let trip = store.trips.first(where: { $0.startDay <= day && day <= $0.endDay }) {
            store.open(trip)
            focus.show(trip.box.map { .box($0) })
        }
        if let span = defaults.string(forKey: "PinpastRange")?.split(separator: ","), span.count == 2,
           let from = Format.day(iso: String(span[0])), let to = Format.day(iso: String(span[1])), from <= to {
            store.select(range: from...to)
            focus.show(store.summary?.box.map { .box($0) })
        }
        if let spec = defaults.string(forKey: "PinpastScope"), let scope = scope(from: spec) {
            store.setScope(scope)
            focus.show(store.summary?.box.map { .box($0) })
        }
        let played = defaults.double(forKey: "PinpastPlayback")
        if played > 0 {
            playback.load(store)
            playback.seek(to: Double(playback.sequence.count) * min(1, played))
        }
        try? await Task.sleep(for: .seconds(9)) // тайлы подложки грузятся из сети
        let settings = defaults.bool(forKey: "PinpastSettings")
        if settings, let menu = NSApp.mainMenu?.items.first?.submenu, let item = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) {
            menu.performActionForItem(at: item) // селектор showSettingsWindow: в macOS 14+ окно не открывает, пункт меню открывает
            try? await Task.sleep(for: .seconds(1))
        }
        let visible = NSApp.windows.filter(\.isVisible)
        let target = settings ? visible.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height } : visible.first // настройки меньше главного окна
        if let window = target {
            let url = URL(fileURLWithPath: path)
            if let image = captureWindow(window), image.width > 100 {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            } else if let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap) // без боковой панели и заголовка, но хоть что-то
                try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
        NSApp.terminate(nil)
    }

    /// Фокус на месте из аргумента запуска: country:UA, city:Lviv|UA, place:LABEL, circle:49.84,24.03,25
    private static func scope(from spec: String) -> PlaceScope? {
        guard let colon = spec.firstIndex(of: ":") else { return nil }
        let kind = spec[..<colon], value = String(spec[spec.index(after: colon)...])
        switch kind {
        case "country": return .country(key: value, title: Countries.name(value, fallback: value))
        case "city":
            let parts = value.components(separatedBy: "|")
            guard parts.count == 2 else { return nil }
            return .city(name: parts[0], countryKey: parts[1], title: "\(parts[0]), \(Countries.name(parts[1], fallback: parts[1]))")
        case "place": return .place(label: value)
        case "circle":
            let numbers = value.components(separatedBy: ",").compactMap(Double.init)
            guard numbers.count == 3 else { return nil }
            return .circle(latitude: numbers[0], longitude: numbers[1], km: numbers[2],
                           title: "Within \(Format.threshold(km: numbers[2])) \(Format.unitName) of \(numbers[0]), \(numbers[1])")
        default: return nil
        }
    }

    /// Окно целиком, с боковой панелью и заголовком. CGWindowListCreateImage в SDK macOS 15 недоступен из Swift,
    /// поэтому берётся через dlsym; своё окно он снимает без разрешения на запись экрана.
    private static func captureWindow(_ window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // только это окно (IncludingWindow), без тени (BoundsIgnoreFraming), в разрешении экрана (BestResolution)
        return capture(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue()
    }
}
#endif
