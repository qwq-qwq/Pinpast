import AppKit
import Sparkle
import SwiftUI

@main
struct PinpastApp: App {
    // Автообновление Sparkle: адрес ленты и публичный ключ лежат в Info.plist в корне репозитория
    private let updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    @State private var store = LibraryStore()

    private static let website = URL(string: "https://pinpast.perek.rest")!
    private static let repository = URL(string: "https://github.com/qwq-qwq/Pinpast")!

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
            // Справки в приложении нет: вместо пустого окна Help ведёт на сайт, исходники и трекер
            CommandGroup(replacing: .help) {
                Button("Pinpast Website") { NSWorkspace.shared.open(Self.website) }
                Button("Privacy") { NSWorkspace.shared.open(Self.website.appending(path: "privacy.html")) }
                Divider()
                Button("Source Code on GitHub") { NSWorkspace.shared.open(Self.repository) }
                Button("Report a Problem…") { NSWorkspace.shared.open(Self.repository.appending(path: "issues")) }
            }
        }
        Settings {
            SettingsView()
                .environment(store)
        }
    }
}
