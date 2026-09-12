import SwiftUI

/// Управление хронологией: пуск, ползунок по снимкам периода, скорость и ведение карты за снимками.
struct PlayerBar: View {
    @Environment(LibraryStore.self) private var store
    @Bindable var playback: Playback
    @Binding var showsPhoto: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button { playback.toggle() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.space, modifiers: [])
            .help(playback.isPlaying ? "Пауза (пробел)" : "Показать снимки по порядку съёмки (пробел)")
            .disabled(playback.sequence.isEmpty)

            Slider(value: Binding(get: { playback.position }, set: { playback.seek(to: $0) }),
                   in: 0...Double(max(1, playback.sequence.count)))
                .frame(minWidth: 90, maxWidth: 260)
                .disabled(playback.sequence.isEmpty)

            HStack(spacing: 10) {
                ClockDial(localSeconds: headLocalSeconds)
                VStack(alignment: .leading, spacing: 1) {
                    Text(headline).monospacedDigit().lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                .frame(width: 210, alignment: .leading)
            }

            Menu {
                Picker("Скорость", selection: $playback.chosenRate) {
                    Text("Авто: период примерно за минуту, сейчас \(Self.rateShort(playback.autoRate))").tag(Double?.none)
                    ForEach(Playback.rates, id: \.self) { Text(Self.rateTitle($0)).tag(Double?.some($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(playback.chosenRate.map(Self.rateShort) ?? "Авто").monospacedDigit()
            }
            .fixedSize()
            .help("Скорость показа: \(Self.rateTitle(playback.rate))")

            Toggle(isOn: $showsPhoto) { Image(systemName: "photo") }
                .toggleStyle(.button)
                .help("Показывать текущий снимок")

            Toggle(isOn: $playback.follow) { Image(systemName: "scope") }
                .toggleStyle(.button)
                .help("Вести карту за снимками")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Местное время текущего снимка в секундах
    private var headLocalSeconds: Int64? {
        guard let ds = store.dataset, let i = playback.head, i < ds.count else { return nil }
        return ds.snapshot.time[i] + Int64(ds.snapshot.offsetMinutes[i]) * 60
    }

    private var headline: String {
        guard let ds = store.dataset, let i = playback.head, i < ds.count, let local = headLocalSeconds else { return "Снимки по порядку съёмки" }
        return "\(Format.dayText(ds.day[i])), \(Format.clock(localSeconds: local))"
    }

    private var detail: String {
        guard let ds = store.dataset, let i = playback.head, i < ds.count else {
            return playback.sequence.isEmpty ? "В периоде нет снимков" : "\(Format.photos(playback.sequence.count)), пробел запускает показ"
        }
        let place = ds.placeLabels[Int(ds.snapshot.place[i])]
        return "\(place.isEmpty ? "Место не определено" : place), \(Format.number(playback.shown)) из \(Format.number(playback.sequence.count))"
    }

    /// «1 снимок в 5 секунд», «25 снимков в секунду»
    static func rateTitle(_ rate: Double) -> String {
        if rate < 1 {
            let seconds = Int((1 / rate).rounded())
            return "1 снимок в \(seconds) \(Format.plural(seconds, "секунду", "секунды", "секунд"))"
        }
        let count = Int(rate.rounded())
        return "\(Format.number(count)) \(Format.plural(count, "снимок", "снимка", "снимков")) в секунду"
    }

    /// «0,2/с», «25/с»
    static func rateShort(_ rate: Double) -> String {
        (rate < 1 ? String(rate).replacingOccurrences(of: ".", with: ",") : Format.number(Int(rate.rounded()))) + "/с"
    }
}
