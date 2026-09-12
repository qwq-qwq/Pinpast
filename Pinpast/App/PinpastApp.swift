import AppKit
import SwiftUI

@main
struct PinpastApp: App {
    @State private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .frame(minWidth: 980, minHeight: 640)
        }
        .commands {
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
