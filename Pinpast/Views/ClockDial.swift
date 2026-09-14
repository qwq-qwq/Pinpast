import AppKit
import SwiftUI

/// Циферблат местного времени снимка. Углы стрелок считаются от абсолютного времени, поэтому между соседними
/// снимками стрелки докручиваются вперёд; через перерыв больше 12 часов переставляются без анимации.
/// 12-часовой циферблат не отличает утро от вечера, поэтому днём (6-20 ч) он белый, ночью чёрный.
struct ClockDial: View {
    let localSeconds: Int64?
    var size: CGFloat = 44

    @State private var shown: Int64?

    var body: some View {
        let seconds = Double(shown ?? 0)
        let ink = self.ink
        ZStack {
            Circle().fill(face)
            Circle().strokeBorder(.separator, lineWidth: 1)
            ForEach(0..<12, id: \.self) { tick in
                let major = tick % 3 == 0
                Capsule()
                    .fill(ink.opacity(major ? 1 : 0.55))
                    .frame(width: major ? 2 : 1, height: size * (major ? 0.12 : 0.07))
                    .offset(y: -size * 0.38)
                    .rotationEffect(.degrees(Double(tick) * 30))
            }
            hand(length: 0.25, width: 3, color: ink).rotationEffect(.degrees(seconds / 43_200 * 360))
            hand(length: 0.36, width: 2, color: ink).rotationEffect(.degrees(seconds / 3_600 * 360))
            Circle().fill(ink).frame(width: 5, height: 5)
        }
        .frame(width: size, height: size)
        .opacity(shown == nil ? 0.45 : 1)
        .onChange(of: localSeconds, initial: true) { _, new in
            if let old = shown, let new, new > old, new - old < 12 * 3600 {
                withAnimation(.easeOut(duration: 0.25)) { shown = new }
            } else {
                shown = new
            }
        }
        .accessibilityElement()
        .accessibilityLabel(shown.map { "Photo taken at \(Format.clock(localSeconds: $0))" } ?? "Photo time")
    }

    /// nil до запуска показа: циферблат нейтральный, в цвет системы
    private var isDay: Bool? {
        shown.map { (6..<20).contains(Int(($0 % Format.secondsPerDay + Format.secondsPerDay) % Format.secondsPerDay / 3600)) }
    }

    private var face: Color {
        guard let isDay else { return Color(nsColor: .controlBackgroundColor) }
        return isDay ? .white : .black
    }

    private var ink: Color {
        guard let isDay else { return .primary }
        return isDay ? .black : .white
    }

    /// Стрелка от центра: капсула сдвинута вверх на половину длины, поворот идёт вокруг центра циферблата
    private func hand(length: CGFloat, width: CGFloat, color: Color) -> some View {
        Capsule()
            .fill(color)
            .frame(width: width, height: size * length)
            .offset(y: -size * length / 2)
    }
}
