import AppKit
import Photos
import SwiftUI

/// Превью текущего снимка хронологии. Во время показа снимки сменяются быстрее, чем грузятся, поэтому запрос
/// уходит не чаще пяти раз в секунду, а прежний отменяется; на паузе превью догружается в хорошем качестве.
@MainActor @Observable
final class PlaybackPhotoModel {
    enum Status { case waiting, ready, missing, noAccess, noIdentifier }

    private static let minInterval = 0.2

    private(set) var image: NSImage?
    private(set) var status = Status.waiting
    @ObservationIgnored private var wanted: (index: Int, uuid: String?, fast: Bool)?
    @ObservationIgnored private var loading: Int?
    @ObservationIgnored private var request: PHImageRequestID?
    @ObservationIgnored private var requestedAt = -Double.infinity
    @ObservationIgnored private var pending: DispatchWorkItem?

    func show(_ index: Int?, uuid: String?, fast: Bool) {
        pending?.cancel()
        pending = nil
        guard let index else {
            cancel()
            wanted = nil
            image = nil
            status = .waiting
            return
        }
        wanted = (index, uuid, fast)
        let wait = Self.minInterval - (ProcessInfo.processInfo.systemUptime - requestedAt)
        if wait <= 0 {
            startWanted()
        } else {
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.startWanted() } }
            pending = item
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: item)
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        if let request { PhotosBridge.cancel(request) }
        request = nil
        loading = nil
    }

    private func startWanted() {
        pending = nil
        guard let wanted else { return }
        guard let uuid = wanted.uuid, !uuid.isEmpty else {
            image = nil
            status = .noIdentifier
            return
        }
        switch PhotosBridge.access {
        case .denied:
            image = nil
            status = .noAccess
        case .notDetermined:
            Task {
                if await PhotosBridge.requestAccess() == .notDetermined { status = .noAccess } else { startWanted() }
            }
        case .allowed:
            if let request { PhotosBridge.cancel(request) } // прежнее превью уже не нужно
            requestedAt = ProcessInfo.processInfo.systemUptime
            let index = wanted.index
            loading = index
            request = PhotosBridge.requestImage(uuid: uuid, size: CGSize(width: 640, height: 480), contentMode: .aspectFit,
                                                fast: wanted.fast) { [weak self] image in
                guard let self, self.loading == index else { return }
                if let image {
                    self.image = image
                    self.status = .ready
                } else {
                    self.image = nil
                    self.status = .missing
                }
            }
        }
    }
}

/// Панель текущего снимка в хронологии, в правом верхнем углу карты
struct PlaybackPhotoView: View {
    static let size = CGSize(width: 320, height: 240)
    static let topInset: CGFloat = 46 // под строкой переключателей карты
    /// Часть карты, которую закрывает панель вместе с отступами
    static let reserved = CGSize(width: size.width + 20, height: topInset + size.height + 10)

    @Environment(LibraryStore.self) private var store
    let playback: Playback
    @State private var model = PlaybackPhotoModel()

    var body: some View {
        preview
            .frame(width: Self.size.width, height: Self.size.height)
            .background(.regularMaterial)
            .overlay(alignment: .topLeading) {
                if isVideo {
                    Image(systemName: "video.fill")
                        .font(.caption)
                        .padding(5)
                        .background(.regularMaterial, in: Capsule())
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { openInPhotos() }
            .help("Двойной щелчок открывает снимок в Фото")
            .onChange(of: playback.head, initial: true) { _, head in
                model.show(head, uuid: uuid(head), fast: playback.isPlaying && playback.rate > 2) // медленный показ сразу в хорошем качестве
            }
            .onChange(of: playback.isPlaying) { _, playing in
                if !playing { model.show(playback.head, uuid: uuid(playback.head), fast: false) } // на паузе в хорошем качестве
            }
            .onDisappear { model.cancel() }
    }

    @ViewBuilder private var preview: some View {
        switch model.status {
        case .ready:
            if let image = model.image { Image(nsImage: image).resizable().scaledToFit() }
        case .waiting:
            message(playback.sequence.isEmpty ? "В периоде нет снимков" : "Запустите показ: здесь появится текущий снимок")
        case .missing:
            message("Снимка больше нет в медиатеке")
        case .noIdentifier:
            message("Обновите данные из Photos, чтобы видеть снимки")
        case .noAccess:
            VStack(spacing: 8) {
                message("Нет доступа к медиатеке Фото")
                Button("Открыть настройки") { NSWorkspace.shared.open(PhotosBridge.privacySettingsURL) }
                    .controlSize(.small)
            }
        }
    }

    private var isVideo: Bool {
        guard let head = playback.head, let ds = store.dataset, head < ds.count else { return false }
        return ds.snapshot.isVideo[head]
    }

    private func uuid(_ index: Int?) -> String? {
        guard let index, let uuids = store.dataset?.snapshot.uuid, index < uuids.count else { return nil }
        return uuids[index]
    }

    private func openInPhotos() {
        guard let uuid = uuid(playback.head), !uuid.isEmpty else { return }
        playback.pause()
        PhotosBridge.openInPhotos(uuid: uuid) { _ in }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(16)
    }
}
