// Генератор иконки Pinpast.
//
// Повторяет дизайн «Перекрёсток в аксонометрии» из Claude Design (Pinpast Icon v5.dc.html): квартал в изометрии 2:1,
// улицы и дома почти в цвет чернильной подложки, поверх него трейс маршрута идёт по улице, поворачивает на перекрёстке
// и кончается розовой точкой последнего снимка. Скругление 229 из 1024 на весь холст, как у Tuku.
// Ниже 40 px город убирается: остаётся трейс из трёх точек с более толстой линией.
//
// Пути и координаты взяты из SVG артборда без изменений: холст 1024×1024, ось y вниз.
// Запуск из корня репозитория: swift scripts/GenerateIcons.swift

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Дизайн

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

let inkTop = color(0x20201C)
let inkBottom = color(0x0E0E0C)
let streetColor = color(0x2B2B24)
let wallLine = color(0x2E2E27)
let faceRight = color(0x181814)
let faceLeft = color(0x1C1C17)
let faceTop = color(0x22221C)
let traceColor = color(0xF2EDE0)
let accent = color(0xF0479B)
let cornerRadius: CGFloat = 229

/// Улицы: восемь отрезков вдоль осей изометрии, выходят за холст и обрезаются скруглением
let streets = "M87.7 197L512 442M633.2 512L1057.6 757M-33.6 267L390.8 512M512 582L936.3 827M936.3 197L512 442M390.8 512L-33.6 757M1057.6 267L633.2 512M512 582L87.7 827"

/// Дома: у каждого правая грань, левая грань и крыша, в порядке рисования из SVG
let buildings: [(path: String, fill: CGColor)] = [
    ("M884.4 97L884.4 167L719.8 262L719.8 192Z", faceRight), ("M572.6 107L572.6 177L719.8 262L719.8 192Z", faceLeft), ("M737.2 12L884.4 97L719.8 192L572.6 107Z", faceTop),
    ("M434.1 127L434.1 187L304.2 262L304.2 202Z", faceRight), ("M139.6 107L139.6 167L304.2 262L304.2 202Z", faceLeft), ("M269.5 32L434.1 127L304.2 202L139.6 107Z", faceTop),
    ("M685.2 192L685.2 282L512 382L512 292Z", faceRight), ("M338.8 192L338.8 282L512 382L512 292Z", faceLeft), ("M512 92L685.2 192L512 292L338.8 192Z", faceTop),
    ("M278.2 397L278.2 507L96.3 612L96.3 502Z", faceRight), ("M-76.9 402L-76.9 512L96.3 612L96.3 502Z", faceLeft), ("M105 297L278.2 397L96.3 502L-76.9 402Z", faceTop),
    ("M1083.6 412L1083.6 512L919 607L919 507Z", faceRight), ("M745.8 407L745.8 507L919 607L919 507Z", faceLeft), ("M910.4 312L1083.6 412L919 507L745.8 407Z", faceTop),
    ("M693.9 667L693.9 747L512 852L512 772Z", faceRight), ("M330.1 667L330.1 747L512 852L512 772Z", faceLeft), ("M512 562L693.9 667L512 772L330.1 667Z", faceTop),
    ("M875.7 802L875.7 862L737.2 942L737.2 882Z", faceRight), ("M581.3 792L581.3 852L737.2 942L737.2 882Z", faceLeft), ("M719.8 712L875.7 802L737.2 882L581.3 792Z", faceTop),
    ("M442.7 792L442.7 852L286.8 942L286.8 882Z", faceRight), ("M148.3 802L148.3 862L286.8 942L286.8 882Z", faceLeft), ("M304.2 712L442.7 792L286.8 882L148.3 802Z", faceTop),
]

/// Трейс: ломаная по улице, точки остановок и точка последнего снимка
struct Trace {
    let line: String
    let lineWidth: CGFloat
    let dots: [CGPoint]
    let dotRadius: CGFloat
    let head: CGPoint
    let headRadius: CGFloat
}

let regular = Trace(line: "M234.9 352L373.4 432L512 512L650.6 432L789.1 352", lineWidth: 34,
                    dots: [CGPoint(x: 234.9, y: 352), CGPoint(x: 373.4, y: 432), CGPoint(x: 512, y: 512), CGPoint(x: 650.6, y: 432)],
                    dotRadius: 46, head: CGPoint(x: 789.1, y: 352), headRadius: 72)
let small = Trace(line: "M234.9 352L512 512L789.1 352", lineWidth: 44,
                  dots: [CGPoint(x: 234.9, y: 352), CGPoint(x: 512, y: 512)],
                  dotRadius: 66, head: CGPoint(x: 789.1, y: 352), headRadius: 94)

// MARK: - Рисование

/// Путь SVG из команд M, L и Z с абсолютными координатами
func path(_ d: String) -> CGPath {
    let result = CGMutablePath()
    var command: Character = "M", numbers: [CGFloat] = [], token = ""
    func flush() {
        guard !token.isEmpty else { return }
        guard let value = Double(token) else { fatalError("Не число в пути: \(token)") }
        numbers.append(CGFloat(value))
        token = ""
    }
    func apply() {
        flush()
        switch command {
        case "M": if numbers.count >= 2 { result.move(to: CGPoint(x: numbers[0], y: numbers[1])) }
        case "L": for k in stride(from: 0, to: numbers.count - 1, by: 2) { result.addLine(to: CGPoint(x: numbers[k], y: numbers[k + 1])) }
        case "Z": result.closeSubpath()
        default: fatalError("Команда \(command) не поддерживается")
        }
        numbers = []
    }
    for character in d {
        switch character {
        case "M", "L", "Z": apply(); command = character
        case " ", ",": flush()
        case "-": flush(); token = "-"
        default: token.append(character)
        }
    }
    apply()
    return result
}

func fillCircle(_ ctx: CGContext, at center: CGPoint, radius: CGFloat, color: CGColor) {
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
}

func drawCity(_ ctx: CGContext) {
    ctx.setStrokeColor(streetColor)
    ctx.setLineWidth(8)
    ctx.setLineCap(.round)
    ctx.addPath(path(streets))
    ctx.strokePath()
    ctx.setStrokeColor(wallLine)
    ctx.setLineWidth(5)
    for face in buildings {
        ctx.setFillColor(face.fill)
        ctx.addPath(path(face.path))
        ctx.drawPath(using: .fillStroke)
    }
}

func drawTrace(_ ctx: CGContext, _ trace: Trace) {
    ctx.setStrokeColor(traceColor)
    ctx.setLineWidth(trace.lineWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addPath(path(trace.line))
    ctx.strokePath()
    for dot in trace.dots { fillCircle(ctx, at: dot, radius: trace.dotRadius, color: traceColor) }
    fillCircle(ctx, at: trace.head, radius: trace.headRadius, color: accent)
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
    ctx.clip() // город и улицы обрезаются по скруглению вместе со всем остальным
    let ink = CGGradient(colorsSpace: space, colors: [inkTop, inkBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(ink, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 1024), options: [])

    if size >= 40 { drawCity(ctx) }
    drawTrace(ctx, size < 40 ? small : regular)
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
