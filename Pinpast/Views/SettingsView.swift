import SwiftUI

/// Настройки: какие снимки учитывать и обновление данных из медиатеки Photos.
struct SettingsView: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { store.mineOnly }, set: { store.setMineOnly($0) })) {
                    Text("Only my photos")
                    Text("Photos from your own camera: no messengers, shared albums, or photos added by other participants of a shared library.")
                }
            }
            Section("Photos Library") {
                LabeledContent("Last updated", value: store.generated.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never")
                HStack(spacing: 8) {
                    status
                    Spacer(minLength: 12)
                    Button("Refresh Data") { Task { await store.refresh() } }
                        .disabled(store.phase.isRunning)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var status: some View {
        switch store.phase {
        case .idle:
            Text("Copies the Photos database, rebuilds the map, and deletes the copy.")
                .foregroundStyle(.secondary)
        case .copying:
            ProgressView().controlSize(.small)
            Text("Copying the Photos database…").foregroundStyle(.secondary)
        case let .extracting(fraction):
            ProgressView(value: fraction).frame(width: 100)
            Text("Analyzing \(Int(fraction * 100))%").foregroundStyle(.secondary).monospacedDigit()
        case let .failed(message):
            Text(message).foregroundStyle(.red)
        case .needsFullDiskAccess:
            Text("Pinpast needs Full Disk Access to read the Photos database.").foregroundStyle(.red)
        }
    }
}
