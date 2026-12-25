import SwiftUI
import UniformTypeIdentifiers

/// Настройки: какие снимки учитывать, какая медиатека Photos читается и обновление данных из неё.
struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    /// Путь к выбранной медиатеке; пусто: приложение находит её само
    @AppStorage(Storage.photosLibraryKey) private var libraryPath = ""
    @AppStorage(CountryGoal.key) private var countryGoal = CountryGoal.world
    @AppStorage(DistanceUnit.key) private var distanceUnit = DistanceUnit.automatic

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { store.mineOnly }, set: { store.setMineOnly($0) })) {
                    Text("Only my photos")
                    Text("Photos from your own camera: no messengers, shared albums, or photos added by other participants of a shared library.")
                }
            }
            Section {
                Picker(selection: $countryGoal) {
                    ForEach(CountryGoal.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("Count countries out of")
                    Text("World: the 193 UN member states plus the Vatican and Palestine. Europe: the 44 states of the UN geoscheme.")
                }
                Picker("Distances", selection: $distanceUnit) {
                    ForEach(DistanceUnit.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Photos Library") {
                LabeledContent("Library") {
                    HStack(spacing: 8) {
                        Text((store.storage.photosLibraryURL.path as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(store.storage.photosLibraryURL.path)
                        if !libraryPath.isEmpty {
                            Button("Reset") { libraryPath = "" }
                                .help("Back to the library in the Pictures folder")
                        }
                        Button("Choose…") { chooseLibrary() }
                    }
                }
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

    /// Выбор пакета медиатеки. Песочницы нет, поэтому хватает пути; данные обновятся при следующем Refresh Data
    private func chooseLibrary() {
        let panel = NSOpenPanel()
        panel.message = "Choose the Photos library to read geotags from"
        panel.prompt = "Choose"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if let type = UTType(filenameExtension: "photoslibrary") { panel.allowedContentTypes = [type] }
        panel.directoryURL = store.storage.photosLibraryURL.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { libraryPath = url.path }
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
