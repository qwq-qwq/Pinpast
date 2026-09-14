import Foundation
import Observation
import QuartzCore

/// Хронология: снимки периода появляются на карте один за другим в порядке съёмки.
@MainActor @Observable
final class Playback {
    /// Скорости в снимках в секунду: от снимка в 5 секунд до быстрого обзора всей медиатеки
    static let rates: [Double] = [0.2, 0.5, 1, 2, 5, 10, 25, 50, 100, 250, 500, 1000]
    /// Автоматическая скорость проводит период примерно за минуту, но не медленнее снимка в секунду
    private static let autoSeconds = 60.0

    /// Индексы точек периода. Снимок медиатеки отсортирован по времени, поэтому порядок уже хронологический
    private(set) var sequence: [Int] = []
    /// Сколько снимков показано; дробная часть копится между кадрами
    private(set) var position = 0.0
    private(set) var isPlaying = false
    /// День последнего показанного снимка: по нему шкала времени ставит отметку
    private(set) var headDay: Int?
    /// Индекс последнего показанного снимка; меняется при смене снимка, а не каждый кадр
    private(set) var head: Int?
    /// Выбранная скорость в снимках в секунду; nil: автоматическая. Запоминается между запусками
    var chosenRate: Double? = Playback.savedRate() {
        didSet { UserDefaults.standard.set(chosenRate ?? 0, forKey: "playbackRate") }
    }
    var follow = true

    /// Вызывается после каждого сдвига: карта перерисовывает слой хронологии мимо SwiftUI
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTick = 0.0
    @ObservationIgnored private var dayOf: [Int] = []
    @ObservationIgnored private var loadedRevision = -1
    /// Растёт при каждой смене набора снимков: карта по нему перенастраивает слой
    @ObservationIgnored private(set) var generation = 0

    var shown: Int { Int(position) }
    var isAtEnd: Bool { shown >= sequence.count }
    var autoRate: Double { max(1, Double(sequence.count) / Self.autoSeconds) }
    /// Снимков в секунду
    var rate: Double { chosenRate ?? autoRate }

    private static func savedRate() -> Double? {
        let rate = UserDefaults.standard.double(forKey: "playbackRate")
        return rate > 0 ? rate : nil
    }

    /// Берёт снимки текущего периода. Повторный вызов после того же пересчёта показ не сбрасывает
    func load(_ store: LibraryStore) {
        guard store.revision != loadedRevision else { return }
        loadedRevision = store.revision
        pause()
        if let ds = store.dataset, store.scoped.count == ds.count {
            let bounds = store.bounds, scoped = store.scoped
            sequence = (0..<ds.count).filter { scoped[$0] && ds.day[$0] >= bounds.lowerBound && ds.day[$0] <= bounds.upperBound }
            dayOf = ds.day
        } else {
            sequence = []
            dayOf = []
        }
        generation += 1
        move(to: 0)
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard !isPlaying, !sequence.isEmpty else { return }
        if isAtEnd { move(to: 0) }
        isPlaying = true
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common) // не замирает, пока тянут ползунок или карту
        self.timer = timer
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        if isPlaying { isPlaying = false }
    }

    func seek(to value: Double) { move(to: value) }

    private func tick() {
        let now = CACurrentMediaTime()
        let elapsed = min(0.1, now - lastTick) // после долгого кадра или сна не перескакиваем
        lastTick = now
        move(to: position + elapsed * rate)
        if isAtEnd { pause() }
    }

    private func move(to value: Double) {
        position = min(Double(sequence.count), max(0, value))
        let current = shown > 0 ? sequence[shown - 1] : nil
        if current != head { head = current }
        let day = current.map { dayOf[$0] }
        if day != headDay { headDay = day }
        onChange?()
    }
}
