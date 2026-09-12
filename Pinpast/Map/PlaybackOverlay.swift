import MapKit

/// Слой хронологии поверх карты: показанные снимки, затухающий след последних переходов и текущий снимок.
/// Показанные точки копятся в растре и дорисовываются по несколько за кадр; сдвиг карты строит растр заново.
final class PlaybackOverlayView: NSView {
    /// Снимки ближе 2 pt к уже нарисованному ничего видимого не добавляют
    private static let cell: CGFloat = 2

    weak var map: MKMapView?
    var reserved = CGSize.zero
    private var index: PointIndex?
    private var bands: [Int] = []
    private var sequence: [Int] = []
    private var shown = 0
    private var trailLength = 24
    private var palette = MapPalette.light
    private var fills: [CGColor] = []

    private var cache: CGContext?
    private var cacheRect = MKMapRect.null
    private var cacheSize = CGSize.zero
    private var cacheScale: CGFloat = 0
    private var cached = 0
    private var occupied: [Bool] = []
    private var columns = 1

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil } // щелчки и жесты достаются карте

    func configure(index: PointIndex, bands: [Int], sequence: [Int], palette: MapPalette) {
        self.index = index
        self.bands = bands
        self.sequence = sequence
        self.palette = palette
        fills = palette.bands.map { $0.withAlphaComponent(0.85).cgColor }
        cache = nil
        needsDisplay = true
    }

    func show(_ shown: Int, trailLength: Int) {
        guard shown != self.shown || trailLength != self.trailLength else { return }
        self.shown = shown
        self.trailLength = trailLength
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let map, let index, shown > 0, shown <= sequence.count, bounds.width > 0, bounds.height > 0,
              let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = map.visibleMapRect
        guard rect.width > 0, rect.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? 2
        if cache == nil || !MKMapRectEqualToRect(rect, cacheRect) || bounds.size != cacheSize || scale != cacheScale || shown < cached {
            makeCache(rect: rect, scale: scale)
        }
        guard let cache else { return }
        if cached < shown { drawPoints(into: cache, index: index, rect: rect, upTo: shown) }
        if let image = cache.makeImage() {
            context.saveGState()
            context.translateBy(x: 0, y: bounds.height) // растр рисуется в координатах с осью y вверх
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: bounds.size))
            context.restoreGState()
        }
        drawTrail(in: context, index: index, rect: rect)
    }

    private func makeCache(rect: MKMapRect, scale: CGFloat) {
        let width = Int(bounds.width * scale), height = Int(bounds.height * scale)
        cache = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        cache?.translateBy(x: 0, y: CGFloat(height))
        cache?.scaleBy(x: scale, y: -scale) // ось y вниз и точки вместо пикселей, как у самого вида
        cacheRect = rect
        cacheSize = bounds.size
        cacheScale = scale
        cached = 0
        columns = Int(bounds.width / Self.cell) + 1
        occupied = [Bool](repeating: false, count: columns * (Int(bounds.height / Self.cell) + 1))
    }

    private func drawPoints(into cache: CGContext, index: PointIndex, rect: MKMapRect, upTo end: Int) {
        let zoom = zoomLevel(MKZoomScale(Double(bounds.width) / rect.width))
        let radius = pointRadius(zoom)
        let ring = max(palette.minRing, interpolate(zoom, [(9, 0), (12, 2)]))
        cache.setStrokeColor(palette.ring.cgColor)
        cache.setLineWidth(ring)
        let rows = occupied.count / columns
        for k in cached..<end {
            let i = sequence[k]
            let p = viewPoint(index.points[i], rect: rect)
            guard p.x > -radius, p.y > -radius, p.x < bounds.width + radius, p.y < bounds.height + radius else { continue }
            let cx = Int(p.x / Self.cell), cy = Int(p.y / Self.cell)
            if cx >= 0, cy >= 0, cx < columns, cy < rows {
                if occupied[cy * columns + cx] { continue }
                occupied[cy * columns + cx] = true
            }
            let circle = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
            cache.setFillColor(fills[bands[i]])
            cache.fillEllipse(in: circle)
            if ring > 0 { cache.strokeEllipse(in: circle) }
        }
        cached = end
    }

    private func drawTrail(in context: CGContext, index: PointIndex, rect: MKMapRect) {
        let start = max(0, shown - trailLength)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(2.5)
        let alpha = palette.route.alphaComponent
        var previous = viewPoint(index.points[sequence[start]], rect: rect)
        for k in (start + 1)..<max(start + 1, shown) {
            let p = viewPoint(index.points[sequence[k]], rect: rect)
            let freshness = CGFloat(k - start) / CGFloat(shown - start) // старые переходы бледнее
            context.setStrokeColor(palette.route.withAlphaComponent(alpha * freshness).cgColor)
            context.move(to: previous)
            context.addLine(to: p)
            context.strokePath()
            previous = p
        }
        // Текущий снимок: ореол, кольцо цвета подложки и цвет полосы расстояния
        let i = sequence[shown - 1]
        let head = viewPoint(index.points[i], rect: rect)
        context.setFillColor(palette.route.withAlphaComponent(0.22).cgColor)
        context.fillEllipse(in: CGRect(x: head.x - 16, y: head.y - 16, width: 32, height: 32))
        context.setFillColor(palette.ring.cgColor)
        context.fillEllipse(in: CGRect(x: head.x - 9.5, y: head.y - 9.5, width: 19, height: 19))
        context.setFillColor(palette.bands[bands[i]].cgColor)
        context.fillEllipse(in: CGRect(x: head.x - 7, y: head.y - 7, width: 14, height: 14))
    }

    private func viewPoint(_ point: MKMapPoint, rect: MKMapRect) -> CGPoint {
        var x = point.x
        if x < rect.minX { x += MKMapSize.world.width } // видимая область заходит за антимеридиан
        return CGPoint(x: (x - rect.minX) / rect.width * bounds.width, y: (point.y - rect.minY) / rect.height * bounds.height)
    }

    /// Текущий снимок за пределами середины видимой области: карте пора за ним подвинуться
    func headNeedsFollow() -> CLLocationCoordinate2D? {
        guard let map, let index, shown > 0, shown <= sequence.count else { return nil }
        let point = index.points[sequence[shown - 1]]
        let rect = map.visibleMapRect
        let inner = rect.insetBy(dx: rect.width * 0.12, dy: rect.height * 0.12)
        let covered = CGRect(x: bounds.width - reserved.width, y: 0, width: reserved.width, height: reserved.height) // под панелью снимка
        return inner.contains(point) && !covered.contains(viewPoint(point, rect: rect)) ? nil : point.coordinate
    }
}
