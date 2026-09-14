import AppKit
import SwiftUI

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Цвета карты для одной темы. Шкала расстояния проверена валидатором палитры ещё в веб-версии, тепловая подобрана по снимкам карты.
struct MapPalette {
    let bands: [NSColor]      // дома, регион, рядом, далеко
    /// Тепловая шкала: доля логарифмической плотности и цвет с прозрачностью. Один оттенок, маджента: он дальше всего
    /// и от зелени суши, и от синевы моря. Густое контрастнее подложки: на тёмной карте светлее, на светлой темнее.
    let heat: [(Double, NSColor)]
    let political: [NSColor]  // MAPCOLOR7 = 1...7
    let politicalLine: NSColor
    let foil: NSColor
    let route: NSColor
    let ring: NSColor
    var minRing = 1.0 // кольцо цвета подложки на любом масштабе, pt: перекрывающиеся точки не сливаются

    static let light = MapPalette(
        bands: [NSColor(hex: 0x86B6EF), NSColor(hex: 0x3987E5), NSColor(hex: 0x1C5CAB), NSColor(hex: 0x0D366B)],
        heat: [(0, NSColor(hex: 0xF26BB0, alpha: 0)), (0.01, NSColor(hex: 0xF26BB0, alpha: 0.3)), (0.04, NSColor(hex: 0xEE5DA8, alpha: 0.55)),
               (0.3, NSColor(hex: 0xD62C8A, alpha: 0.75)), (0.6, NSColor(hex: 0xA3136B, alpha: 0.88)), (1, NSColor(hex: 0x6B0A4A, alpha: 0.95))],
        political: [0xF2DFA7, 0xCFE3B4, 0xF5C9A9, 0xD6CBE8, 0xF2BCCB, 0xBCDCEC, 0xE3D1B5].map { NSColor(hex: $0, alpha: 0.9) },
        politicalLine: NSColor(white: 0, alpha: 0.35),
        foil: NSColor(hex: 0xC3C2B7, alpha: 0.5),
        route: NSColor(white: 0.04, alpha: 0.72),
        ring: NSColor(white: 1, alpha: 0.95)
    )

    static let dark = MapPalette(
        bands: [NSColor(hex: 0x184F95), NSColor(hex: 0x2A78D6), NSColor(hex: 0x6DA7EC), NSColor(hex: 0xB7D3F6)],
        heat: [(0, NSColor(hex: 0xC21E7A, alpha: 0)), (0.01, NSColor(hex: 0xC21E7A, alpha: 0.35)), (0.04, NSColor(hex: 0xD02683, alpha: 0.65)),
               (0.3, NSColor(hex: 0xF0479A, alpha: 0.82)), (0.6, NSColor(hex: 0xFF9FCB, alpha: 0.92)), (1, NSColor(hex: 0xFFEAF4, alpha: 0.97))],
        political: [0x7A6A35, 0x56703F, 0x82593B, 0x5F5480, 0x7F4A5C, 0x3F6A80, 0x6F5F45].map { NSColor(hex: $0, alpha: 0.9) },
        politicalLine: NSColor(white: 1, alpha: 0.35),
        foil: NSColor(hex: 0x383835, alpha: 0.75),
        route: NSColor(white: 1, alpha: 0.8),
        ring: NSColor(white: 0.06, alpha: 0.95)
    )

    /// Спутниковый снимок пёстрый и тёмный: точкам всегда нужно светлое кольцо, маршруту светлая линия, тепловой шкале тёмная версия.
    /// Цвета полос остаются от темы, иначе карта разошлась бы с легендой на шкале.
    func onSatellite() -> MapPalette {
        MapPalette(bands: bands, heat: MapPalette.dark.heat, political: political, politicalLine: NSColor(white: 1, alpha: 0.5), foil: foil,
                   route: NSColor(white: 1, alpha: 0.85), ring: NSColor(white: 1, alpha: 0.9), minRing: 1)
    }

    static func current(dark: Bool) -> MapPalette { dark ? .dark : .light }
}

enum Theme {
    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }

    static func band(_ index: Int) -> Color { dynamic(MapPalette.light.bands[index], MapPalette.dark.bands[index]) }
    static let heat = dynamic(MapPalette.light.heat[3].1.withAlphaComponent(1), MapPalette.dark.heat[3].1.withAlphaComponent(1))
    /// Тепловая шкала для легенды, от редкого к частому
    static let heatGradient = zip(MapPalette.light.heat.dropFirst(), MapPalette.dark.heat.dropFirst()).map { light, dark in dynamic(light.1, dark.1) }
    static func political(_ index: Int) -> Color { dynamic(MapPalette.light.political[index], MapPalette.dark.political[index]) }
}
