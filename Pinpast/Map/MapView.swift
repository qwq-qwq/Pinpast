import MapKit
import SwiftUI

/// Карта на MKMapView: точки по расстоянию от дома, тепловая карта дней, скретч-карта стран,
/// маршрут между стоянками и места без снимков.
struct MapView: NSViewRepresentable {
    @Environment(LibraryStore.self) private var store
    let mode: MapMode
    let base: BaseMap
    let focus: MapFocus
    let playback: Playback
    /// Часть карты под панелью снимка: хронология ведёт карту так, чтобы текущий снимок под ней не прятался
    let reserved: CGRect
    let revision: Int
    let dark: Bool

    func makeCoordinator() -> MapCoordinator { MapCoordinator() }

    func makeNSView(context: Context) -> MapContainerView {
        let container = MapContainerView()
        let map = container.map
        map.delegate = context.coordinator
        map.onSized = { [weak coordinator = context.coordinator] in coordinator?.fitIfReady() }
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsZoomControls = true
        map.addGestureRecognizer(NSClickGestureRecognizer(target: context.coordinator, action: #selector(MapCoordinator.handleClick(_:))))
        let rightClick = NSClickGestureRecognizer(target: context.coordinator, action: #selector(MapCoordinator.handleRightClick(_:)))
        rightClick.buttonMask = 0x2 // правая кнопка: меню фокуса на месте
        map.addGestureRecognizer(rightClick)
        context.coordinator.map = map
        context.coordinator.playbackView = container.playback
        return container
    }

    func updateNSView(_ container: MapContainerView, context: Context) {
        context.coordinator.update(store: store, mode: mode, base: base, revision: revision, dark: dark, focus: focus, playback: playback)
        container.playback.reserved = reserved
    }
}

/// Карта и слой хронологии над ней. Слой лежит отдельным видом рядом с картой: подвидом MKMapView его не было видно
final class MapContainerView: NSView {
    let map = SizedMapView()
    let playback = PlaybackOverlayView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        for view in [map, playback] as [NSView] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        playback.map = map
        playback.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Карта, которая сообщает о первом ненулевом размере
final class SizedMapView: MKMapView {
    var onSized: (() -> Void)?

    override func layout() {
        super.layout()
        if bounds.width > 0, bounds.height > 0, let onSized {
            self.onSized = nil
            onSized()
        }
    }
}

@MainActor
final class MapCoordinator: NSObject, MKMapViewDelegate, NSPopoverDelegate {
    weak var map: MKMapView?
    private weak var store: LibraryStore?
    private var mode: MapMode?
    private var revision = -1
    private var dark: Bool?
    private var palette = MapPalette.light
    private var focusToken = 0
    private var didInitialFit = false
    private var index: PointIndex?
    private weak var indexedDataset: Dataset?
    private var countryCodes: [ObjectIdentifier: String] = [:]
    private var visited: Set<String> = []
    private var popup: MKAnnotation?
    private var photoPopover: NSPopover?
    private var photoPoint: MKMapPoint?
    private var photoModel: PhotoCalloutModel?
    weak var playbackView: PlaybackOverlayView?
    private weak var playback: Playback?
    private var playbackGeneration = -1
    private var base: BaseMap?
    private var lastFollow = 0.0

    func update(store: LibraryStore, mode: MapMode, base: BaseMap, revision: Int, dark: Bool, focus: MapFocus, playback: Playback) {
        guard let map else { return }
        self.store = store
        if self.playback !== playback {
            self.playback = playback
            playback.onChange = { [weak self] in self?.playbackChanged() }
        }
        let baseChanged = base != self.base
        let styleChanged = dark != self.dark || baseChanged
        if styleChanged {
            self.dark = dark
            self.base = base
            palette = base == .satellite ? MapPalette.current(dark: dark).onSatellite() : .current(dark: dark)
            if baseChanged { configure(map, base: base) }
        }
        if revision != self.revision || mode != self.mode || styleChanged {
            self.revision = revision
            self.mode = mode
            rebuild(map, store: store, mode: mode)
        }
        if focus.token != focusToken {
            focusToken = focus.token
            if let target = focus.target { show(target, in: map, animated: true) }
        }
        fitIfReady()
    }

    /// Первое вписывание данных. Ждёт, пока у карты появится размер: область, вписанная в вид нулевого размера,
    /// получает случайный масштаб (то вся Европа, то одна область)
    func fitIfReady() {
        guard !didInitialFit, let map, map.bounds.width > 0, map.bounds.height > 0, let box = store?.summary?.box else { return }
        didInitialFit = true
        show(.box(box), in: map, animated: false)
    }

    private func configure(_ map: MKMapView, base: BaseMap) {
        if base == .satellite {
            let configuration = MKHybridMapConfiguration(elevationStyle: .flat)
            configuration.pointOfInterestFilter = .excludingAll
            map.preferredConfiguration = configuration
        } else { // у политической та же приглушённая подложка, цвета дают полигоны стран
            let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            configuration.pointOfInterestFilter = .excludingAll
            map.preferredConfiguration = configuration
        }
    }

    private func rebuild(_ map: MKMapView, store: LibraryStore, mode: MapMode) {
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        popup = nil
        closePhoto()
        playbackView?.isHidden = mode != .sequence
        guard let ds = store.dataset, store.scoped.count == ds.count else { return }
        if index == nil || indexedDataset !== ds {
            index = PointIndex(ds)
            indexedDataset = ds
        }
        guard let index else { return }

        let bounds = store.bounds
        var visible = store.scoped
        for i in 0..<ds.count where visible[i] {
            visible[i] = ds.day[i] >= bounds.lowerBound && ds.day[i] <= bounds.upperBound
        }

        // Страны раньше всего остального: тепловая на том же уровне должна лечь поверх
        if mode == .countries || base == .political {
            visited = Set(store.summary?.countries.map(\.code) ?? [])
            countryCodes = [:]
            for shape in Countries.shapes.values {
                countryCodes[ObjectIdentifier(shape.polygon)] = shape.code
                map.addOverlay(shape.polygon, level: .aboveRoads) // под подписями подложки
            }
        }

        // Маршрут добавляется раньше точек: на одном уровне позже добавленный оверлей рисуется сверху,
        // а линия не должна закрывать снимки. В хронологии маршрут заменяет след
        let route = mode == .sequence ? [] : store.route
        for k in route.indices.dropFirst() {
            let a = CLLocationCoordinate2D(latitude: route[k - 1].latitude, longitude: route[k - 1].longitude)
            let b = CLLocationCoordinate2D(latitude: route[k].latitude, longitude: route[k].longitude)
            let far = Geo.haversine(a.latitude, a.longitude, b.latitude, b.longitude) > 300 // перелёт рисуется дугой большого круга
            map.addOverlay(far ? MKGeodesicPolyline(coordinates: [a, b], count: 2) : MKPolyline(coordinates: [a, b], count: 2), level: .aboveLabels)
        }

        switch mode {
        case .countries:
            break
        case .sequence:
            playbackGeneration = -1 // палитра или индекс могли смениться
            playbackChanged()
        case .heat:
            map.addOverlay(PointsOverlay(index: index, visible: visible, bands: ds.band, weights: store.weights, palette: palette, style: .heat), level: .aboveRoads)
            map.addOverlay(PointsOverlay(index: index, visible: visible, bands: ds.band, weights: [], palette: palette, style: .pointsWhenZoomed), level: .aboveLabels)
        case .points:
            map.addOverlay(PointsOverlay(index: index, visible: visible, bands: ds.band, weights: [], palette: palette, style: .points), level: .aboveLabels)
        }

        map.addAnnotations(route.filter { $0.count >= 3 }.map {
            MarkAnnotation(kind: .stay, coordinate: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude))
        })
        if mode != .heat, mode != .sequence { // тепловая и хронология строятся по снимкам, места без снимков в них не входят
            for visit in store.periodVisits {
                let country = Countries.name(visit.code, fallback: visit.code)
                map.addAnnotations(visit.places.map { place in
                    MarkAnnotation(kind: .manual, coordinate: CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon),
                                   title: place.name,
                                   subtitle: ["\(country), \(visit.year)", place.days.map(Format.aboutDays) ?? "", place.note ?? "", "no photos"]
                                       .filter { !$0.isEmpty }.joined(separator: ", "))
                })
            }
        }
    }

    private func show(_ target: MapFocus.Target, in map: MKMapView, animated: Bool) {
        switch target {
        case let .box(box):
            let a = MKMapPoint(CLLocationCoordinate2D(latitude: box.maxLatitude, longitude: box.minLongitude))
            let b = MKMapPoint(CLLocationCoordinate2D(latitude: box.minLatitude, longitude: box.maxLongitude))
            var rect = MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            let minSide = MKMapPointsPerMeterAtLatitude(box.minLatitude) * 4000 // ближе 4 км не приближаем
            rect = rect.insetBy(dx: -max(0, minSide - rect.width) / 2, dy: -max(0, minSide - rect.height) / 2)
            map.setVisibleMapRect(rect, edgePadding: NSEdgeInsets(top: 60, left: 40, bottom: 40, right: 40), animated: animated)
        case let .point(latitude, longitude, km):
            let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            map.setRegion(MKCoordinateRegion(center: center, latitudinalMeters: km * 1000, longitudinalMeters: km * 1000), animated: animated)
        }
    }

    // MARK: - Клики

    @objc func handleClick(_ gesture: NSClickGestureRecognizer) {
        guard let map, let store, let ds = store.dataset, let index else { return }
        let location = gesture.location(in: map)
        // Щелчок по месту без снимков обрабатывает сама карта: у него своя выноска
        let hitsMark = map.annotations.contains { annotation in
            guard let mark = annotation as? MarkAnnotation, mark.kind != .info else { return false }
            let p = map.convert(mark.coordinate, toPointTo: map)
            return hypot(p.x - location.x, p.y - location.y) < 10
        }
        guard !hitsMark else { return }
        if let popup { map.removeAnnotation(popup) }
        popup = nil
        closePhoto()
        let coordinate = map.convert(location, toCoordinateFrom: map)

        if mode == .countries {
            let point = MKMapPoint(coordinate)
            guard let shape = Countries.shapes.values.first(where: { visited.contains($0.code) && contains($0.polygon, point) }),
                  let stat = store.summary?.countries.first(where: { $0.code == shape.code }) else { return }
            let body = stat.photos > 0
                ? "\(Format.days(stat.days)) with photos\(Labels.citiesSuffix(stat.cities)), \(Format.range(stat.firstDay, stat.lastDay))"
                : "No photos\(stat.days > 0 ? ", \(Format.aboutDays(stat.days))" : "")\(Labels.citiesSuffix(stat.cities)), \(Labels.years(stat.firstDay, stat.lastDay))"
            present(MarkAnnotation(kind: .info, coordinate: coordinate, title: "\(Countries.flag(shape.code)) \(shape.name)", subtitle: body), in: map)
            return
        }

        let scoped = store.scoped
        guard scoped.count == ds.count, map.region.span.latitudeDelta > 0 else { return }
        let bounds = store.bounds
        let metersPerPoint = map.visibleMapRect.width / Double(map.bounds.width) / MKMapPointsPerMeterAtLatitude(coordinate.latitude)
        let radius = MKMapPointsPerMeterAtLatitude(coordinate.latitude) * metersPerPoint * 12 // промах до 12 pt
        let center = MKMapPoint(coordinate)
        // В хронологии щёлкаются только уже показанные снимки
        let shown = mode == .sequence ? playback.map { Set($0.sequence.prefix($0.shown)) } : nil
        var found: [(index: Int, distance: Double)] = []
        index.forEach(in: MKMapRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)) { i in
            guard scoped[i], ds.day[i] >= bounds.lowerBound, ds.day[i] <= bounds.upperBound, shown?.contains(i) ?? true else { return }
            let distance = hypot(index.points[i].x - center.x, index.points[i].y - center.y)
            if distance <= radius { found.append((i, distance)) }
        }
        guard let nearest = found.min(by: { $0.distance < $1.distance })?.index else { return }
        // Под щелчком у дома бывают тысячи снимков: листаются ближайшие, по порядку съёмки
        let limit = 200
        let chosen = (found.count > limit ? Array(found.sorted { $0.distance < $1.distance }.prefix(limit)) : found).map(\.index).sorted()
        let model = PhotoCalloutModel(items: chosen.map { calloutItem($0, ds: ds) }, start: chosen.firstIndex(of: nearest) ?? 0,
                                      isTruncated: found.count > limit)
        model.load()
        showPhoto(model, at: index.points[nearest], in: map)
    }

    // MARK: - Фокус на месте

    @objc func handleRightClick(_ gesture: NSClickGestureRecognizer) {
        guard let map else { return }
        let location = gesture.location(in: map)
        contextMenu(at: location)?.popUp(positioning: nil, at: location, in: map)
    }

    /// Правый щелчок: фокус на городе или стране ближайшего снимка либо на круге вокруг точки.
    /// Обратного геокодирования в приложении нет, имена берутся у ближайшего снимка из фильтра
    private func contextMenu(at location: NSPoint) -> NSMenu? {
        guard let map, let store, let ds = store.dataset, let filter = store.filter, let index else { return nil }
        let coordinate = map.convert(location, toCoordinateFrom: map)
        let near = nearest(to: coordinate, ds: ds, include: filter.include, index: index, withinKm: 100)
        let place = near.map { ds.snapshot.places[Int(ds.snapshot.place[$0.index])] }
        let countryKey = place.map { $0.code.isEmpty ? $0.country : $0.code } ?? ""
        let countryName = place.map { Countries.name($0.code, fallback: $0.country) } ?? ""
        let menu = NSMenu()
        var spot = String(format: "%.2f, %.2f", coordinate.latitude, coordinate.longitude)
        if let near, let place, near.km <= 25, !place.city.isEmpty {
            spot = place.city
            add(to: menu, "Only \(place.city), \(countryName)", .city(name: place.city, countryKey: countryKey, title: "\(place.city), \(countryName)"))
        }
        if !countryKey.isEmpty {
            add(to: menu, ["Only", Countries.flag(place?.code ?? ""), countryName].filter { !$0.isEmpty }.joined(separator: " "),
                .country(key: countryKey, title: countryName))
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        for km in [5.0, 25.0, 100.0] {
            add(to: menu, "Only within \(Format.threshold(km: km)) \(Format.unitName)",
                .circle(latitude: coordinate.latitude, longitude: coordinate.longitude, km: km, title: "Within \(Format.threshold(km: km)) \(Format.unitName) of \(spot)"))
        }
        if store.scope != nil {
            menu.addItem(.separator())
            add(to: menu, "All places", nil)
        }
        return menu
    }

    private func add(to menu: NSMenu, _ title: String, _ scope: PlaceScope?) {
        let item = NSMenuItem(title: title, action: #selector(applyScope(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = scope.map(ScopeBox.init)
        menu.addItem(item)
    }

    @objc private func applyScope(_ sender: NSMenuItem) {
        guard let store, let map else { return }
        let scope = (sender.representedObject as? ScopeBox)?.scope
        store.setScope(scope)
        if case let .circle(latitude, longitude, km, _)? = scope {
            show(.point(latitude: latitude, longitude: longitude, km: km * 2.4), in: map, animated: true)
        } else if let box = store.summary?.box {
            show(.box(box), in: map, animated: true)
        }
    }

    /// Ближайший снимок из фильтра не дальше km от точки
    private func nearest(to coordinate: CLLocationCoordinate2D, ds: Dataset, include: [Bool], index: PointIndex,
                         withinKm km: Double) -> (index: Int, km: Double)? {
        let center = MKMapPoint(coordinate)
        let radius = MKMapPointsPerMeterAtLatitude(coordinate.latitude) * km * 1000
        var best: (index: Int, km: Double)?
        index.forEach(in: MKMapRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)) { i in
            guard include[i] else { return }
            let distance = Geo.haversine(coordinate.latitude, coordinate.longitude, ds.snapshot.latitude[i], ds.snapshot.longitude[i])
            if distance <= km, distance < (best?.km ?? .infinity) { best = (i, distance) }
        }
        return best
    }

    private func calloutItem(_ i: Int, ds: Dataset) -> PhotoCalloutItem {
        let s = ds.snapshot
        let place = s.places[Int(s.place[i])]
        let placeName = place.name.isEmpty ? [place.city, place.country].filter { !$0.isEmpty }.joined(separator: ", ") : place.name
        let details = [placeName.isEmpty ? "Unknown place" : placeName, s.source[i].title + (s.isVideo[i] ? ", video" : ""),
                       s.author[i] == .otherParticipant ? "added by another library participant" : "", "\(Format.distance(km: ds.distance[i])) from home"]
        let local = s.time[i] + Int64(s.offsetMinutes[i]) * 60
        return PhotoCalloutItem(uuid: s.uuid.flatMap { i < $0.count ? $0[i] : nil },
                                title: "\(Format.dayText(ds.day[i])), \(Format.clock(localSeconds: local))",
                                details: details.filter { !$0.isEmpty }.joined(separator: ", "), isVideo: s.isVideo[i])
    }

    private func present(_ annotation: MKAnnotation, in map: MKMapView) {
        popup = annotation
        map.addAnnotation(annotation)
        map.selectAnnotation(annotation, animated: true)
    }

    /// Снимок в собственном поповере. Во встроенной выноске MapKit раскладка SwiftUI срывалась
    /// («NSHostingView is being laid out reentrantly»): превью не обновлялось, кнопки не срабатывали
    private func showPhoto(_ model: PhotoCalloutModel, at point: MKMapPoint, in map: MKMapView) {
        let controller = NSHostingController(rootView: PhotoCalloutView(model: model))
        controller.sizingOptions = [.preferredContentSize]
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.delegate = self
        photoPopover = popover
        photoModel = model
        photoPoint = point
        popover.show(relativeTo: anchor(for: point, in: map), of: map, preferredEdge: .maxY)
    }

    private func anchor(for point: MKMapPoint, in map: MKMapView) -> NSRect {
        let p = map.convert(point.coordinate, toPointTo: map)
        return NSRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)
    }

    private func closePhoto() {
        let popover = photoPopover
        photoModel?.cancel()
        photoPopover = nil
        photoModel = nil
        photoPoint = nil
        popover?.close()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover, popover === photoPopover else { return }
        closePhoto()
    }

    private func contains(_ polygon: MKMultiPolygon, _ point: MKMapPoint) -> Bool {
        let renderer = MKMultiPolygonRenderer(multiPolygon: polygon)
        renderer.invalidatePath()
        guard let path = renderer.path else { return false }
        return path.contains(renderer.point(for: point))
    }

    // MARK: - MKMapViewDelegate

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        switch overlay {
        case let points as PointsOverlay:
            return points.style == .heat ? HeatRenderer(overlay: points) : PointsRenderer(overlay: points)
        case let polygon as MKMultiPolygon:
            let renderer = MKMultiPolygonRenderer(multiPolygon: polygon)
            guard let code = countryCodes[ObjectIdentifier(polygon)], let shape = Countries.shapes[code] else { return renderer }
            if mode == .countries, !visited.contains(code) {
                renderer.fillColor = palette.foil // скретч-карта: непосещённые страны под фольгой
            } else {
                renderer.fillColor = palette.political[max(0, min(6, shape.colorIndex - 1))]
                renderer.strokeColor = palette.politicalLine
                renderer.lineWidth = 0.8
            }
            return renderer
        case let line as MKPolyline:
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = palette.route
            renderer.lineWidth = 2
            renderer.lineCap = .round
            return renderer
        default:
            return MKOverlayRenderer(overlay: overlay)
        }
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let mark = annotation as? MarkAnnotation else { return nil }
        let view = MKAnnotationView(annotation: mark, reuseIdentifier: nil)
        view.image = MarkAnnotation.image(for: mark.kind, palette: palette)
        view.canShowCallout = mark.kind != .stay
        return view
    }

    func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
        guard let annotation = view.annotation, annotation === popup else { return }
        mapView.removeAnnotation(annotation)
        popup = nil
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        if mode == .sequence { playbackView?.needsDisplay = true } // растр хронологии привязан к видимой области
        if let popover = photoPopover, let point = photoPoint { // поповер едет за своим снимком, ушедший за край закрывается
            let rect = anchor(for: point, in: mapView)
            if mapView.bounds.contains(NSPoint(x: rect.midX, y: rect.midY)) { popover.positioningRect = rect } else { closePhoto() }
        }
    }

    // MARK: - Хронология

    /// Переносит состояние показа в слой карты. Модель вызывает это после каждого сдвига, мимо SwiftUI
    private func playbackChanged() {
        guard mode == .sequence, let map, let view = playbackView, let playback, let ds = store?.dataset,
              let index, indexedDataset === ds else { return }
        if playback.generation != playbackGeneration {
            playbackGeneration = playback.generation
            view.configure(index: index, bands: ds.band, sequence: playback.sequence, palette: palette)
        }
        view.show(playback.shown, trailLength: Int(min(400, max(12, playback.rate * 1.5)))) // след примерно за полторы секунды показа
        let now = ProcessInfo.processInfo.systemUptime
        if playback.follow, playback.isPlaying, now - lastFollow > 0.7, let coordinate = view.headNeedsFollow() {
            lastFollow = now
            map.setCenter(coordinate, animated: true)
        }
    }
}

/// Фокус в representedObject пункта меню: enum туда напрямую не положить
private final class ScopeBox {
    let scope: PlaceScope
    init(_ scope: PlaceScope) { self.scope = scope }
}

// MARK: - Аннотации

final class MarkAnnotation: NSObject, MKAnnotation {
    enum Kind { case stay, manual, info }

    let kind: Kind
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let subtitle: String?

    init(kind: Kind, coordinate: CLLocationCoordinate2D, title: String? = nil, subtitle: String? = nil) {
        self.kind = kind
        self.coordinate = coordinate
        self.title = title
        self.subtitle = subtitle
    }

    static func image(for kind: Kind, palette: MapPalette) -> NSImage {
        let size: CGFloat = kind == .info ? 2 : 14
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            switch kind {
            case .stay: // точка стоянки с кольцом цвета подложки
                palette.ring.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
                palette.route.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 4, dy: 4)).fill()
            case .manual: // полое кольцо: место без снимков
                palette.ring.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5)).fill()
                palette.route.setStroke()
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 2.5, dy: 2.5))
                ring.lineWidth = 2
                ring.stroke()
            case .info:
                break
            }
            return true
        }
    }
}

// MARK: - Точки и тепловая карта

/// Пространственный индекс точек в координатах MKMapPoint: рендеры плиток спрашивают только свой участок.
final class PointIndex {
    let points: [MKMapPoint]
    private let cellSize = MKMapSize.world.width / 1024
    private var cells: [Int: [Int32]] = [:]

    init(_ ds: Dataset) {
        let s = ds.snapshot
        points = (0..<ds.count).map { MKMapPoint(CLLocationCoordinate2D(latitude: s.latitude[$0], longitude: s.longitude[$0])) }
        for (i, point) in points.enumerated() { cells[key(Int(point.x / cellSize), Int(point.y / cellSize)), default: []].append(Int32(i)) }
    }

    private func key(_ x: Int, _ y: Int) -> Int { x * 4096 + y }

    func forEach(in rect: MKMapRect, _ body: (Int) -> Void) {
        let x0 = max(0, Int(rect.minX / cellSize)), x1 = min(1023, Int(rect.maxX / cellSize))
        let y0 = max(0, Int(rect.minY / cellSize)), y1 = min(1023, Int(rect.maxY / cellSize))
        guard x0 <= x1, y0 <= y1 else { return }
        if (x1 - x0 + 1) * (y1 - y0 + 1) > cells.count { // крупный участок: быстрее обойти занятые клетки
            for (cellKey, list) in cells {
                let x = cellKey / 4096, y = cellKey % 4096
                guard (x0...x1).contains(x), (y0...y1).contains(y) else { continue }
                for i in list where rect.contains(points[Int(i)]) { body(Int(i)) }
            }
            return
        }
        for x in x0...x1 {
            for y in y0...y1 {
                guard let list = cells[key(x, y)] else { continue }
                for i in list where rect.contains(points[Int(i)]) { body(Int(i)) }
            }
        }
    }
}

final class PointsOverlay: NSObject, MKOverlay {
    enum Style { case points, pointsWhenZoomed, heat }

    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world
    let index: PointIndex
    let visible: [Bool]
    let bands: [Int]
    let weights: [Double]
    let palette: MapPalette
    let style: Style

    init(index: PointIndex, visible: [Bool], bands: [Int], weights: [Double], palette: MapPalette, style: Style) {
        self.index = index
        self.visible = visible
        self.bands = bands
        self.weights = weights
        self.palette = palette
        self.style = style
    }
}

/// Уровень масштаба плитки как в веб-картах: 0 = весь мир в 256 pt.
func zoomLevel(_ zoomScale: MKZoomScale) -> Double { log2(Double(zoomScale) * MKMapSize.world.width / 256) }

/// Радиус точки снимка в pt: общий для плиток и хронологии
func pointRadius(_ zoom: Double) -> Double { interpolate(zoom, [(2, 4), (8, 5), (14, 7)]) }

/// Линейная интерполяция по опорным точкам (x, y), как interpolate в стилях MapLibre.
func interpolate(_ x: Double, _ stops: [(Double, Double)]) -> Double {
    guard let first = stops.first, let last = stops.last else { return 0 }
    if x <= first.0 { return first.1 }
    if x >= last.0 { return last.1 }
    for (a, b) in zip(stops, stops.dropFirst()) where x <= b.0 {
        return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
    }
    return last.1
}

final class PointsRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let overlay = overlay as? PointsOverlay else { return }
        let zoom = zoomLevel(zoomScale)
        if overlay.style == .pointsWhenZoomed, zoom < 12 { return } // в тепловой точки проявляются при приближении
        let radius = pointRadius(zoom) / Double(zoomScale)
        let ring = max(overlay.palette.minRing, interpolate(zoom, [(9, 0), (12, 2)])) / Double(zoomScale)
        var byBand: [[MKMapPoint]] = [[], [], [], []]
        overlay.index.forEach(in: mapRect.insetBy(dx: -radius * 2, dy: -radius * 2)) { i in
            if overlay.visible[i] { byBand[overlay.bands[i]].append(overlay.index.points[i]) }
        }
        context.setStrokeColor(overlay.palette.ring.cgColor)
        context.setLineWidth(ring)
        for band in 0..<4 { // дальние полосы поверх ближних
            context.setFillColor(overlay.palette.bands[band].withAlphaComponent(0.85).cgColor)
            // Каждый кружок отдельным путём: заливка одного пути из тысяч перекрывающихся эллипсов
            // в Core Graphics деградирует почти квадратично, и плитка с домом рисуется минутами
            for mapPoint in byBand[band] {
                let center = point(for: mapPoint)
                let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                context.fillEllipse(in: circle)
                if ring > 0 { context.strokeEllipse(in: circle) }
            }
        }
    }
}

final class HeatRenderer: MKOverlayRenderer {
    private static let grid = 128 // клетки плитки: при 64 пятна выходят квадратными
    // Плотность в днях, при которой цвет становится полным. Шкала логарифмическая: при линейной
    // один день в новом месте закрашивается так же густо, как дом с тысячами дней
    private static let saturationDays = 300.0

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let overlay = overlay as? PointsOverlay, !overlay.weights.isEmpty else { return }
        let zoom = zoomLevel(zoomScale)
        let scale = Double(zoomScale)
        let grid = Self.grid
        let tilePixels = mapRect.size.width * scale
        let cell = tilePixels / Double(grid)
        let radius = interpolate(zoom, [(2, 10), (9, 24), (14, 34)]) // место на пару дней должно читаться и в масштабе страны
        // Вблизи снимки дня расходятся по разным улицам и дробят его вес, усиление это возмещает
        let intensity = interpolate(zoom, [(2, 1), (9, 2), (14, 4)])
        let fade = interpolate(zoom, [(11, 1), (13, 0.3)])
        let sigma2 = 2 * pow(radius / 3, 2) // на границе ядра (три сигмы) вклад почти нулевой, без ступеньки
        var density = [Double](repeating: 0, count: grid * grid)

        overlay.index.forEach(in: mapRect.insetBy(dx: -radius / scale, dy: -radius / scale)) { i in
            guard overlay.visible[i], overlay.weights[i] > 0 else { return }
            let px = (overlay.index.points[i].x - mapRect.minX) * scale
            let py = (overlay.index.points[i].y - mapRect.minY) * scale
            let x0 = max(0, Int((px - radius) / cell)), x1 = min(grid - 1, Int((px + radius) / cell))
            let y0 = max(0, Int((py - radius) / cell)), y1 = min(grid - 1, Int((py + radius) / cell))
            guard x0 <= x1, y0 <= y1 else { return }
            for y in y0...y1 {
                for x in x0...x1 {
                    let dx = (Double(x) + 0.5) * cell - px, dy = (Double(y) + 0.5) * cell - py
                    let d2 = dx * dx + dy * dy
                    if d2 <= radius * radius { density[y * grid + x] += overlay.weights[i] * exp(-d2 / sigma2) }
                }
            }
        }

        let table = Self.colorTable(overlay.palette.heat)
        var pixels = [UInt8](repeating: 0, count: grid * grid * 4)
        for y in 0..<grid {
            for x in 0..<grid {
                let value = min(1, log1p(density[y * grid + x] * intensity) / log1p(Self.saturationDays))
                guard value > 0 else { continue }
                let color = table[Int(value * 255)]
                let alpha = color.a * fade
                let o = ((grid - 1 - y) * grid + x) * 4 // строки снизу вверх: CGImage рисуется с началом внизу
                pixels[o] = UInt8(color.r * alpha * 255)
                pixels[o + 1] = UInt8(color.g * alpha * 255)
                pixels[o + 2] = UInt8(color.b * alpha * 255)
                pixels[o + 3] = UInt8(alpha * 255)
            }
        }
        guard let bitmap = CGContext(data: &pixels, width: grid, height: grid, bitsPerComponent: 8, bytesPerRow: grid * 4,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = bitmap.makeImage() else { return }
        context.interpolationQuality = .high
        context.draw(image, in: rect(for: mapRect))
    }

    /// Шкала на 256 ступеней: между опорными точками цвет и прозрачность меняются линейно
    private static func colorTable(_ stops: [(Double, NSColor)]) -> [(r: Double, g: Double, b: Double, a: Double)] {
        let points = stops.map { value, color in
            let c = color.usingColorSpace(.sRGB) ?? color
            return (value, Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
        }
        return (0..<256).map { step in
            let t = Double(step) / 255
            let upper = points.firstIndex { $0.0 >= t } ?? points.count - 1
            guard upper > 0 else { return (points[0].1, points[0].2, points[0].3, points[0].4) }
            let a = points[upper - 1], b = points[upper]
            let k = b.0 > a.0 ? min(1, (t - a.0) / (b.0 - a.0)) : 1
            return (a.1 + (b.1 - a.1) * k, a.2 + (b.2 - a.2) * k, a.3 + (b.3 - a.3) * k, a.4 + (b.4 - a.4) * k)
        }
    }
}
