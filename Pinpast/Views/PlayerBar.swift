import SwiftUI

/// Управление хронологией: пуск, ползунок по снимкам периода, скорость и ведение карты за снимками.
struct PlayerBar: View {
    @Environment(LibraryStore.self) private var store
    @Bindable var playback: Playback
    @Binding var showsPhoto: Bool

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Button { step(-1) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .help("Previous photo (Left)")
                .disabled(playback.shown <= 0)

                Button { playback.toggle() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.space, modifiers: [])
                .help(playback.isPlaying ? "Pause (Space)" : "Play photos in the order they were taken (Space)")
                .disabled(playback.sequence.isEmpty)

                Button { step(1) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("Next photo (Right)")
                .disabled(playback.shown >= playback.sequence.count)
            }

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
                Picker("Speed", selection: $playback.chosenRate) {
                    Text("Auto: the whole period in about a minute, now \(Self.rateShort(playback.autoRate))").tag(Double?.none)
                    ForEach(Playback.rates, id: \.self) { Text(Self.rateTitle($0)).tag(Double?.some($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(playback.chosenRate.map(Self.rateShort) ?? "Auto").monospacedDigit()
            }
            .fixedSize()
            .help("Playback speed: \(Self.rateTitle(playback.rate))")

            Toggle(isOn: $showsPhoto) { Image(systemName: "photo") }
                .toggleStyle(.button)
                .help("Show the current photo")

            Toggle(isOn: $playback.follow) { Image(systemName: "scope") }
                .toggleStyle(.button)
                .help("Follow the photos on the map")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Шаг по снимкам: показ останавливается, иначе следующий кадр сменит выбранный сам
    private func step(_ delta: Int) {
        playback.pause()
        playback.seek(to: Double(min(playback.sequence.count, max(0, playback.shown + delta))))
    }

    /// Местное время текущего снимка в секундах
    private var headLocalSeconds: Int64? {
        guard let ds = store.dataset, let i = playback.head, i < ds.count else { return nil }
        return ds.snapshot.time[i] + Int64(ds.snapshot.offsetMinutes[i]) * 60
    }

    private var headline: String {
        guard let ds = store.dataset, let i = playback.head, i < ds.count, let local = headLocalSeconds else { return "Photos in the order taken" }
        return "\(Format.dayText(ds.day[i])), \(Format.clock(localSeconds: local))"
    }

    private var detail: String {
        guard let ds = store.dataset, let i = playback.head, i < ds.count else {
            return playback.sequence.isEmpty ? "No photos in this period" : "\(Format.photos(playback.sequence.count)), press Space to play"
        }
        let place = ds.placeLabels[Int(ds.snapshot.place[i])]
        return "\(Format.number(playback.shown)) of \(Format.number(playback.sequence.count)), \(place.isEmpty ? "Unknown place" : place)"
    }

    /// «1 photo every 5 seconds», «25 photos per second»
    static func rateTitle(_ rate: Double) -> String {
        if rate < 1 {
            let seconds = Int((1 / rate).rounded())
            return seconds == 1 ? "1 photo per second" : "1 photo every \(seconds) seconds"
        }
        return "\(Format.photos(Int(rate.rounded()))) per second"
    }

    /// «0.2/s», «25/s»
    static func rateShort(_ rate: Double) -> String {
        (rate < 1 ? String(rate) : Format.number(Int(rate.rounded()))) + "/s"
    }
}
