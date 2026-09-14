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
                Button("Check for Updates…") { updaterController.checkForUpdates(nil) }
            }
            CommandGroup(after: .newItem) {
                Button("Refresh Data from Photos") { Task { await store.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(store.phase.isRunning)
                Divider()
                Button("Open Trips Without Photos (manual.json)") { NSWorkspace.shared.open(store.storage.manualURL) }
                Button("Reload manual.json") { store.reloadManual(force: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
        Settings {
            SettingsView()
                .environment(store)
        }
    }
}
