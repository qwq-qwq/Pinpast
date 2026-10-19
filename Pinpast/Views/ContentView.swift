import AppKit
import SwiftUI

/// Запрос на показ области карты: списки и выбор периода просят карту подвинуться.
@MainActor @Observable
final class MapFocus {
    enum Target: Equatable {
        case box(BoundingBox)
        case point(latitude: Double, longitude: Double, km: Double)
    }

    private(set) var target: Target?
    private(set) var token = 0

    func show(_ target: Target?) {
        guard let target else { return }
        self.target = target
        token += 1
    }
}

struct ContentView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("mapMode") private var mapMode: MapMode = .points
    @AppStorage("listTab") private var tab: ListTab = .trips
    @AppStorage("baseMap") private var baseMap: BaseMap = .physical
    @AppStorage("playbackPhoto") private var showsPlaybackPhoto = true
    @AppStorage("playbackPhotoPlacement") private var photoPlacement = PhotoPanelPlacement.standard
    @State private var mapSize = CGSize.zero
    @State private var focus = MapFocus()
    @State private var playback = Playback()
    @State private var columns = NavigationSplitViewVisibility.automatic // automatic: состояние окна восстанавливается как обычно

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(tab: $tab, focus: focus)
                .navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 460)
        } detail: {
            detail
        }
        .navigationTitle("Pinpast")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .onChange(of: mapMode) { _, mode in
            if mode == .countries { tab = .countries }
            if mode != .sequence { playback.pause() }
        }
        .onChange(of: store.revision, initial: true) { playback.load(store) }
        #if DEBUG
        .task { await DebugSnapshot.runIfRequested(store: store, focus: focus, playback: playback) }
        .onReceive(NotificationCenter.default.publisher(for: DebugSnapshot.showSidebar)) { _ in columns = .all }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.reloadManual() }
        .alert("Full Disk Access required", isPresented: accessAlert) {
            Button("Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text("Pinpast copies the Photos library database, and macOS lets only apps with Full Disk Access read it. Turn on Pinpast in System Settings > Privacy & Security > Full Disk Access, then refresh the data again.")
        }
        .alert("Could not refresh data", isPresented: failureAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failureMessage)
        }
    }

    /// Часть карты под панелью снимка вместе с отступом: хронология ведёт карту так, чтобы текущий снимок под ней не прятался
    private var photoReserved: CGRect {
        guard photoPanelVisible, mapSize.width > 0 else { return .zero }
        return photoPlacement.frame(in: mapSize).insetBy(dx: -PhotoPanelPlacement.margin, dy: -PhotoPanelPlacement.margin)
    }

    @ViewBuilder private var detail: some View {
        if store.dataset == nil {
            EmptyStateView()
        } else {
            VStack(spacing: 0) {
                ZStack {
                    MapView(mode: mapMode, base: baseMap, focus: focus, playback: playback,
                            reserved: photoReserved, revision: store.revision, dark: colorScheme == .dark)
                    VStack(alignment: .leading) {
                        HStack(alignment: .top) {
                            Picker("Map view", selection: $mapMode) {
                                ForEach(MapMode.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            Spacer()
                            Picker(selection: $baseMap) {
                                ForEach(BaseMap.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                            } label: {
                                Image(systemName: "square.2.layers.3d")
                            }
                            .pickerStyle(.menu)
                            .fixedSize()
                            .help("Base map")
                        }
                        Spacer()
                        if mapMode == .sequence {
                            PlayerBar(playback: playback, showsPhoto: $showsPlaybackPhoto)
                        } else {
                            MapLegend(mode: mapMode)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { mapSize = $0 }
                .overlay {
                    if photoPanelVisible, mapSize.width > 0 {
                        PlaybackPhotoView(playback: playback, placement: photoPlacement, mapSize: mapSize) { photoPlacement = $0 }
                    }
                }
                Divider()
                TimelineView(playback: playback, showsPlayhead: mapMode == .sequence) { range in
                    store.select(range: range)
                    focus.show(store.summary?.box.map { .box($0) })
                }
                .frame(height: 160)
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Picker("Period", selection: yearSelection) {
                Text("All years").tag(Int?.none)
                ForEach(store.years, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
            }
            // В сборке с SDK macOS 26 метки в тулбаре по умолчанию только иконкой,
            // и без иконок у пунктов popup показывает один шеврон
            .labelStyle(.titleOnly)
            .frame(width: 120)
        }
    }

    /// Под заголовком окна: ход обновления, пока оно идёт (кнопка обновления в настройках), иначе дата данных
    private var subtitle: String {
        switch store.phase {
        case .copying: "Copying the Photos database…"
        case let .extracting(fraction): "Analyzing \(Int(fraction * 100))%"
        default: store.generated.map { "Updated \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "No data yet"
        }
    }

    private var photoPanelVisible: Bool { mapMode == .sequence && showsPlaybackPhoto }

    private var yearSelection: Binding<Int?> {
        Binding(get: {
            guard store.selectedTrip == nil, let range = store.range else { return nil }
            let year = Format.year(range.lowerBound)
            return range == Format.yearStart(year)...(Format.yearStart(year + 1) - 1) ? year : nil
        }, set: { year in
            store.selectYear(year)
            focus.show(store.summary?.box.map { .box($0) })
        })
    }

    private var accessAlert: Binding<Bool> {
        Binding(get: { store.phase == .needsFullDiskAccess }, set: { if !$0 { store.phase = .idle } })
    }

    private var failureAlert: Binding<Bool> {
        Binding(get: { if case .failed = store.phase { return true } else { return false } }, set: { if !$0 { store.phase = .idle } })
    }

    private var failureMessage: String {
        if case let .failed(message) = store.phase { return message }
        return ""
    }
}

struct EmptyStateView: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No data yet").font(.title.weight(.semibold))
            Text("Pinpast builds a map from the geotags of your photos in Photos. To do that, it copies the library database, extracts coordinates, dates, and places from the copy, and deletes the copy. The photos themselves are not read; the preview you see when you click a point comes from Photos for display only. Nothing is sent anywhere.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460, alignment: .leading)
            Button("Refresh Data") { Task { await store.refresh() } }
                .buttonStyle(.borderedProminent)
                .disabled(store.phase.isRunning)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MapLegend: View {
    @Environment(LibraryStore.self) private var store
    let mode: MapMode

    var body: some View {
        switch mode {
        case .points, .sequence:
            EmptyView() // у точек и хронологии легенда общая со шкалой времени
        case .heat:
            HStack(spacing: 8) {
                Text("Fewer days")
                Capsule()
                    .fill(LinearGradient(colors: Theme.heatGradient, startPoint: .leading, endPoint: .trailing))
                    .frame(width: 96, height: 8)
                Text("more")
            }
            .modifier(LegendStyle())
        case .countries:
            let visited = store.summary?.countries.filter { !$0.code.isEmpty }.count ?? 0
            HStack(spacing: 8) {
                HStack(spacing: 0) { ForEach([0, 2, 5], id: \.self) { Theme.political($0).frame(width: 6, height: 10) } }
                Text("\(visited) \(Format.plural(visited, "country visited", "countries visited"))")
            }
            .modifier(LegendStyle())
        }
    }
}

private struct LegendStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}
