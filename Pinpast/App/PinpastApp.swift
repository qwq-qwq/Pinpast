import AppKit
import Sparkle
import SwiftUI

@main
struct PinpastApp: App {
    // Автообновление Sparkle: адрес ленты и публичный ключ лежат в Info.plist в корне репозитория
    private let updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    @State private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .frame(minWidth: 980, minHeight: 640)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Проверить обновления…") { updaterController.checkForUpdates(nil) }
            }
            CommandGroup(after: .newItem) {
                Button("Обновить данные из Photos") { Task { await store.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(store.phase.isRunning)
                Divider()
                Button("Открыть поездки без снимков (manual.json)") { NSWorkspace.shared.open(store.storage.manualURL) }
                Button("Перечитать manual.json") { store.reloadManual(force: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}
