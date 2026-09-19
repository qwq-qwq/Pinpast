import Foundation
import Observation

enum MapMode: String, CaseIterable, Identifiable {
    case points, heat, countries, sequence
    var id: String { rawValue }
    var title: String {
        switch self {
        case .points: "Points"
        case .heat: "Heat map"
        case .countries: "Countries"
        case .sequence: "Chronology"
        }
    }
}

/// Подложка под данными. Политической карты в MapKit нет: её рисуют полигоны стран поверх приглушённой.
enum BaseMap: String, CaseIterable, Identifiable {
    case physical, satellite, political
    var id: String { rawValue }
    var title: String {
        switch self {
        case .physical: "Physical"
        case .satellite: "Satellite"
        case .political: "Political"
        }
    }
    var symbol: String {
        switch self {
        case .physical: "mountain.2"
        case .satellite: "globe.europe.africa.fill"
        case .political: "flag"
        }
    }
}

enum ListTab: String, CaseIterable, Identifiable {
    case trips, countries, cities, places
    var id: String { rawValue }
    var title: String {
        switch self {
        case .trips: "Trips"
        case .countries: "Countries"
        case .cities: "Cities"
        case .places: "Places"
        }
    }
}

enum RefreshPhase: Equatable {
    case idle
    case copying
    case extracting(Double)
    case failed(String)
    case needsFullDiskAccess

    var isRunning: Bool {
        switch self {
        case .copying, .extracting: true
        default: false
        }
    }
}

/// Состояние приложения: снимок медиатеки, поездки без снимков, фильтры и всё, что из них считается.
@MainActor @Observable
final class LibraryStore {
    static let routeMaxDays = 400 // на более длинном периоде маршрут превращается в клубок
    private static let mineOnlyKey = "mineOnly"

    let storage = Storage()

    private(set) var dataset: Dataset?
    private(set) var generated: Date?
    private(set) var visits: [ManualVisit] = []
    private(set) var exclusions: [Exclusion] = []
    private(set) var manualError: String?
    private var manualStamp: Date?
    var phase: RefreshPhase = .idle

    private(set) var mineOnly = UserDefaults.standard.object(forKey: LibraryStore.mineOnlyKey) as? Bool ?? true
    private(set) var range: ClosedRange<Int>?
    private(set) var selectedTrip: Trip?
    /// Период, из которого открыли поездку: кнопка «назад» возвращает к нему
    private(set) var periodBeforeTrip: ClosedRange<Int>?

    private(set) var filter: PointFilter?
    /// Фокус на месте; nil: все места
    private(set) var scope: PlaceScope?
    /// Фильтр плюс фокус: по этой маске строятся шкала, тепловая, сводка, карта и хронология
    private(set) var scoped: [Bool] = []
    private(set) var stays: [Stay] = []
    private(set) var trips: [Trip] = []
    private(set) var days: [Int: DayAggregate] = [:]
    private(set) var weights: [Double] = []
    private(set) var summary: PeriodSummary?
    private(set) var periodTrips: [Trip] = []
    private(set) var periodVisits: [ManualVisit] = []
    private(set) var route: [Stay] = []
    /// Меняется при каждом пересчёте: карта по нему понимает, что данные надо перерисовать
    private(set) var revision = 0

    init() {
        reloadManual(recalculate: false)
        if let snapshot = try? storage.loadLibrary() { apply(snapshot) }
    }

    var bounds: ClosedRange<Int> {
        range ?? (dataset.map { $0.firstDay...$0.lastDay } ?? 0...0)
    }

    /// Годы для выбора: со снимками и с поездками без снимков
    var years: [Int] {
        var result = Set(visits.map(\.year))
        if let ds = dataset { result.formUnion(Format.year(ds.firstDay)...Format.year(ds.lastDay)) }
        return result.sorted(by: >)
    }

    func setMineOnly(_ value: Bool) {
        guard value != mineOnly else { return }
        mineOnly = value
        UserDefaults.standard.set(value, forKey: Self.mineOnlyKey)
        recompute()
    }

    func select(range: ClosedRange<Int>?) {
        self.range = range
        selectedTrip = nil
        updatePeriod()
    }

    func open(_ trip: Trip) {
        if selectedTrip == nil { periodBeforeTrip = range } // из поездки в поездку: назад всё равно к исходному периоду
        range = trip.startDay...trip.endDay
        selectedTrip = trip
        updatePeriod()
    }

    /// Назад из поездки к периоду, из которого её открыли
    func closeTrip() {
        guard selectedTrip != nil else { return }
        select(range: periodBeforeTrip)
    }

    func selectYear(_ year: Int?) {
        guard let year else { select(range: nil); return }
        select(range: Format.yearStart(year)...(Format.yearStart(year + 1) - 1))
    }

    /// Фокус на месте. Период и открытая поездка остаются; если в периоде нет снимков из этого места, берутся все годы
    func setScope(_ scope: PlaceScope?) {
        guard scope != self.scope else { return }
        self.scope = scope
        rescope()
        if scope != nil, summary?.points == 0, range != nil { select(range: nil) }
    }

    /// Перечитывает manual.json. При активации окна пересчёт только если файл изменился: иначе сбросился бы выбор поездки.
    func reloadManual(recalculate: Bool = true, force: Bool = false) {
        let stamp = try? FileManager.default.attributesOfItem(atPath: storage.manualURL.path)[.modificationDate] as? Date
        if recalculate, !force, stamp != nil, stamp == manualStamp { return }
        defer { manualStamp = try? FileManager.default.attributesOfItem(atPath: storage.manualURL.path)[.modificationDate] as? Date }
        do {
            let resolved = try storage.loadManual().resolved()
            visits = resolved.visits
            exclusions = resolved.exclusions
            manualError = nil
        } catch {
            manualError = "Could not read manual.json: \(error.localizedDescription)"
        }
        if recalculate { recompute() }
    }

    /// Обновление по запросу: копия базы Photos, извлечение, сохранение; копия удаляется в любом случае.
    func refresh() async {
        guard !phase.isRunning else { return }
        phase = .copying
        let storage = self.storage
        do {
            let snapshot = try await Task.detached(priority: .userInitiated) {
                let copy = try storage.copyPhotosDatabase()
                defer { storage.removeCopy() }
                return try PhotosExtractor.extract(databasePath: copy.path) { fraction in
                    Task { @MainActor in if self.phase.isRunning { self.phase = .extracting(fraction) } }
                }
            }.value
            try storage.saveLibrary(snapshot)
            apply(snapshot)
            phase = .idle
        } catch StorageError.noPermission {
            phase = .needsFullDiskAccess
        } catch let error as SQLiteError where error.isNoPermission {
            phase = .needsFullDiskAccess
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func apply(_ snapshot: LibrarySnapshot) {
        PhotosBridge.clearCache() // медиатеку перечитали: прежние превью и найденные снимки могли устареть
        dataset = Dataset(snapshot)
        generated = snapshot.generated
        recompute()
    }

    private func recompute() {
        guard let ds = dataset else { return }
        let filter = Movement.filter(ds, mineOnly: mineOnly, exclusions: exclusions)
        self.filter = filter
        stays = Movement.stays(ds, filter.include)
        trips = Movement.trips(ds, filter.include, stays)
        selectedTrip = nil
        rescope()
    }

    /// Маска фокуса поверх фильтра и всё, что считается по ней. Стоянки и поездки не трогает: они по полной хронологии
    private func rescope() {
        guard let ds = dataset, let filter else { return }
        if let scope {
            let mask = scope.mask(ds)
            scoped = (0..<ds.count).map { filter.include[$0] && mask[$0] }
        } else {
            scoped = filter.include
        }
        days = Summary.dayAggregates(ds, include: scoped)
        weights = Summary.dayWeights(ds, include: scoped, days: days)
        updatePeriod()
    }

    private func updatePeriod() {
        guard let ds = dataset, scoped.count == ds.count else { return }
        let bounds = self.bounds
        periodVisits = visits.filter { visit in
            (range == nil || (visit.lastDay >= bounds.lowerBound && visit.firstDay <= bounds.upperBound)) && (scope?.allows(visit) ?? true)
        }
        summary = Summary.summarize(ds, include: scoped, from: bounds.lowerBound, to: bounds.upperBound, visits: periodVisits)
        let photoTrips = trips.filter { $0.endDay >= bounds.lowerBound && $0.startDay <= bounds.upperBound && (scope == nil || $0.intersects(scoped)) }
        periodTrips = (photoTrips + Movement.manualTrips(ds, periodVisits)).sorted { $0.startDay < $1.startDay }
        // При фокусе на месте маршрут не рисуется: он шёл бы через стоянки, снимков которых на карте нет
        route = scope == nil && bounds.upperBound - bounds.lowerBound <= Self.routeMaxDays
            ? Summary.routeStays(stays, from: bounds.lowerBound, to: bounds.upperBound) : []
        revision += 1
    }
}
