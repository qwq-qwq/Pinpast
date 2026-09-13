// Генератор иконки Pinpast.
//
// Повторяет дизайн «Росчерк» из Claude Design (Pinpast Icon - Росчерк.dc.html): дуга маршрута снизу слева
// вверх направо и терракотовая точка последнего снимка на чернильной подложке, скругление 229 из 1024
// на весь холст, как у Tuku. Ниже 40 px своя геометрия: дуга толще, точка крупнее.
//
// Запуск из корня репозитория: swift scripts/GenerateIcons.swift

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Дизайн: координаты холста 1024×1024, ось y вниз, как в SVG

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

let inkTop = color(0x20201C)
let inkBottom = color(0x0E0E0C)
let routeColor = color(0xE3DDCC)
let accent = color(0xC6532F)
let cornerRadius: CGFloat = 229

/// Знак: дуга SVG `M start A radius radius 0 0 1 end` и точка на её конце
struct Mark {
    let start: CGPoint
    let end: CGPoint
    let radius: CGFloat
    let width: CGFloat
    let dot: CGPoint
    let dotRadius: CGFloat
}

let regular = Mark(start: CGPoint(x: 220, y: 760), end: CGPoint(x: 790, y: 300), radius: 560, width: 118,
                   dot: CGPoint(x: 790, y: 300), dotRadius: 72)
let small = Mark(start: CGPoint(x: 230, y: 745), end: CGPoint(x: 775, y: 315), radius: 560, width: 150,
                 dot: CGPoint(x: 775, y: 315), dotRadius: 86)

/// Центр и углы дуги SVG с large-arc 0 и sweep 1 (SVG 1.1, приложение F.6.5, окружность без поворота)
func arcGeometry(from p1: CGPoint, to p2: CGPoint, radius r: CGFloat) -> (center: CGPoint, start: CGFloat, end: CGFloat) {
    let x1 = (p1.x - p2.x) / 2, y1 = (p1.y - p2.y) / 2
    let factor = sqrt(max(0, (r * r - x1 * x1 - y1 * y1) / (x1 * x1 + y1 * y1))) // знак «+»: large-arc не равен sweep
    let center = CGPoint(x: factor * y1 + (p1.x + p2.x) / 2, y: -factor * x1 + (p1.y + p2.y) / 2)
    let start = atan2(p1.y - center.y, p1.x - center.x)
    var end = atan2(p2.y - center.y, p2.x - center.x)
    if end < start { end += 2 * .pi } // sweep 1: угол растёт
    return (center, start, end)
}

func renderIcon(size: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(size)
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: s / 1024, y: -s / 1024) // дальше всё в координатах дизайна
    ctx.setShouldAntialias(true)

    ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024),
                       cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
    ctx.clip()
    let ink = CGGradient(colorsSpace: space, colors: [inkTop, inkBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(ink, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 1024), options: [])

    let mark = size < 40 ? small : regular
    let arc = arcGeometry(from: mark.start, to: mark.end, radius: mark.radius)
    let route = CGMutablePath()
    route.addArc(center: arc.center, radius: mark.radius, startAngle: arc.start, endAngle: arc.end, clockwise: false)
    ctx.addPath(route)
    ctx.setStrokeColor(routeColor)
    ctx.setLineWidth(mark.width)
    ctx.setLineCap(.round)
    ctx.strokePath()

    ctx.setFillColor(accent)
    ctx.fillEllipse(in: CGRect(x: mark.dot.x - mark.dotRadius, y: mark.dot.y - mark.dotRadius,
                               width: mark.dotRadius * 2, height: mark.dotRadius * 2))
    return ctx.makeImage()!
}

// MARK: - Файлы

func save(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Не удалось создать \(path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Не удалось записать \(path)") }
}

func write(_ text: String, to path: String) {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { fatalError("Не удалось записать \(path): \(error)") }
}

let repo = FileManager.default.currentDirectoryPath
guard FileManager.default.fileExists(atPath: "\(repo)/Pinpast.xcodeproj") else {
    fatalError("Запускайте из корня репозитория Pinpast")
}
let assets = "\(repo)/Pinpast/Assets.xcassets"
let iconSet = "\(assets)/AppIcon.appiconset"

let sizes: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var entries: [String] = []
for (points, scale) in sizes {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    save(renderIcon(size: points * scale), to: "\(iconSet)/\(name)")
    entries.append("""
        {
          "filename" : "\(name)",
          "idiom" : "mac",
          "scale" : "\(scale)x",
          "size" : "\(points)x\(points)"
        }
    """)
}

let info = """
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
"""
write("{\n  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ],\n\(info)\n}\n", to: "\(iconSet)/Contents.json")
write("{\n\(info)\n}\n", to: "\(assets)/Contents.json")
print("Иконка записана в \(iconSet)")
