#if DEBUG
import AppKit

/// Отладочный снимок окна без разрешения на запись экрана: приложение рисует своё окно само.
/// Запуск: -PinpastSnapshotPath путь.png, по желанию -mapMode, -listTab, -baseMap satellite, -PinpastAppearance dark, -PinpastYear 2024,
/// -PinpastPlayback 0.6 (доля показанных снимков хронологии).
/// Сохраняет PNG и закрывается.
@MainActor
enum DebugSnapshot {
    static func runIfRequested(store: LibraryStore, focus: MapFocus, playback: Playback) async {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey: "PinpastSnapshotPath") else { return }
        if let appearance = defaults.string(forKey: "PinpastAppearance") {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        NSApp.windows.first { $0.isVisible }?.setContentSize(NSSize(width: 1440, height: 900))
        try? await Task.sleep(for: .milliseconds(600)) // рамку года карта должна считать уже под новый размер окна
        let year = defaults.integer(forKey: "PinpastYear")
        if year > 0 {
            store.selectYear(year)
            focus.show(store.summary?.box.map { .box($0) })
        }
        let played = defaults.double(forKey: "PinpastPlayback")
        if played > 0 {
            playback.load(store)
            playback.seek(to: Double(playback.sequence.count) * min(1, played))
        }
        try? await Task.sleep(for: .seconds(9)) // тайлы подложки грузятся из сети
        if let view = NSApp.windows.first(where: { $0.isVisible })?.contentView,
           let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }
}
#endif
