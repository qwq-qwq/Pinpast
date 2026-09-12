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
    @State private var focus = MapFocus()
    @State private var playback = Playback()

    var body: some View {
        NavigationSplitView {
            SidebarView(tab: $tab, focus: focus)
                .navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 460)
        } detail: {
            detail
        }
        .navigationTitle("Pinpast")
        .navigationSubtitle(store.generated.map { "Данные от \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Данных пока нет")
        .toolbar { toolbar }
        .onChange(of: mapMode) { _, mode in
            if mode == .countries { tab = .countries }
            if mode != .sequence { playback.pause() }
        }
        .onChange(of: store.revision, initial: true) { playback.load(store) }
        #if DEBUG
        .task { await DebugSnapshot.runIfRequested(store: store, focus: focus, playback: playback) }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.reloadManual() }
        .alert("Нужен полный доступ к диску", isPresented: accessAlert) {
            Button("Открыть настройки") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
            Button("Позже", role: .cancel) {}
        } message: {
            Text("Pinpast копирует базу медиатеки Photos, а macOS пускает к ней только приложения с полным доступом к диску. Включите Pinpast в разделе «Конфиденциальность и безопасность» → «Полный доступ к диску» и обновите данные ещё раз.")
        }
        .alert("Не удалось обновить данные", isPresented: failureAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failureMessage)
        }
    }

    @ViewBuilder private var detail: some View {
        if store.dataset == nil {
            EmptyStateView()
        } else {
            VStack(spacing: 0) {
                ZStack {
                    MapView(mode: mapMode, base: baseMap, focus: focus, playback: playback,
                            reserved: photoPanelVisible ? PlaybackPhotoView.reserved : .zero, revision: store.revision, dark: colorScheme == .dark)
                    VStack(alignment: .leading) {
                        HStack(alignment: .top) {
                            Picker("Вид карты", selection: $mapMode) {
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
                            .help("Подложка карты")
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
                .overlay(alignment: .topTrailing) {
                    if photoPanelVisible {
                        PlaybackPhotoView(playback: playback)
                            .padding(.top, PlaybackPhotoView.topInset)
                            .padding(.trailing, 10)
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
        ToolbarItemGroup {
            Picker("Период", selection: yearSelection) {
                Text("Все годы").tag(Int?.none)
                ForEach(store.years, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
            }
            .frame(width: 120)
            Toggle("Только мои снимки", isOn: Binding(get: { store.mineOnly }, set: { store.setMineOnly($0) }))
                .toggleStyle(.checkbox)
                .help("Своя камера, без мессенджеров, общих альбомов и снимков других участников общей медиатеки")
            refreshControl
        }
    }

    @ViewBuilder private var refreshControl: some View {
        switch store.phase {
        case .copying:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Копирование базы Photos…")
            }
        case let .extracting(fraction):
            HStack(spacing: 6) {
                ProgressView(value: fraction).frame(width: 80)
                Text("Анализ \(Int(fraction * 100))%")
            }
        default:
            Button { Task { await store.refresh() } } label: {
                Label("Обновить данные", systemImage: "arrow.clockwise")
            }
            .help("Скопировать базу Photos, пересчитать карту и удалить копию")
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
            Text("Данных пока нет").font(.title.weight(.semibold))
            Text("Pinpast строит карту по геометкам снимков из Photos. Для этого приложение копирует базу медиатеки, извлекает из копии координаты, даты и места и удаляет копию. Сами снимки при этом не читаются; превью по щелчку на точку берётся из Фото только для показа. Ничего никуда не отправляется.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460, alignment: .leading)
            Button("Обновить данные") { Task { await store.refresh() } }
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
                Text("Мало дней")
                Capsule()
                    .fill(LinearGradient(colors: [Theme.heat.opacity(0.2), Theme.heat.opacity(0.92)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 96, height: 8)
                Text("много")
            }
            .modifier(LegendStyle())
        case .countries:
            let visited = store.summary?.countries.filter { !$0.code.isEmpty }.count ?? 0
            HStack(spacing: 8) {
                HStack(spacing: 0) { ForEach([0, 2, 5], id: \.self) { Theme.political($0).frame(width: 6, height: 10) } }
                Text("\(visited) \(Format.plural(visited, "посещённая страна", "посещённые страны", "посещённых стран"))")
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
