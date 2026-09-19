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
    @ObservationIgnored private var wanted: (index: Int, uuid: String?, fast: Bool, size: CGSize)?
    @ObservationIgnored private var loading: Int?
    @ObservationIgnored private var request: PHImageRequestID?
    @ObservationIgnored private var requestedAt = -Double.infinity
    @ObservationIgnored private var pending: DispatchWorkItem?

    func show(_ index: Int?, uuid: String?, fast: Bool, size: CGSize) {
        pending?.cancel()
        pending = nil
        guard let index else {
            cancel()
            wanted = nil
            image = nil
            status = .waiting
            return
        }
        wanted = (index, uuid, fast, size)
        // Уже показанный снимок берём из кеша сразу: ни ожидания, ни запроса ему не нужно
        if let uuid, let cached = PhotosBridge.cachedImage(uuid: uuid, size: size, contentMode: .aspectFit) {
            cancel()
            image = cached
            status = .ready
            return
        }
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
            request = PhotosBridge.requestImage(uuid: uuid, size: wanted.size, contentMode: .aspectFit,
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

/// Положение панели снимка: ближайший угол карты, отступы от его краёв и размер. Панель держится своего угла,
/// поэтому при изменении окна остаётся у того края, куда её отнесли.
struct PhotoPanelPlacement {
    static let minSize = CGSize(width: 200, height: 150)
    static let margin: CGFloat = 10
    static let topInset: CGFloat = 46 // под строкой переключателей карты
    static let bottomInset: CGFloat = 80 // над панелью плеера с зазором
    static let standard = PhotoPanelPlacement(leading: false, top: true, dx: margin, dy: topInset, size: CGSize(width: 320, height: 240))

    var leading: Bool
    var top: Bool
    var dx: CGFloat
    var dy: CGFloat
    var size: CGSize

    /// Где панель не закрывает переключатели карты и плеер
    static func area(in map: CGSize) -> CGRect {
        CGRect(x: margin, y: topInset, width: map.width - 2 * margin, height: map.height - topInset - bottomInset)
    }

    /// Рамка в координатах карты, вписанная в допустимую область: окно могли сузить
    func frame(in map: CGSize) -> CGRect {
        let bounds = Self.area(in: map)
        let width = max(Self.minSize.width, min(size.width, bounds.width))
        let height = max(Self.minSize.height, min(size.height, bounds.height))
        let rect = CGRect(x: leading ? dx : map.width - dx - width, y: top ? dy : map.height - dy - height, width: width, height: height)
        return Self.clamped(rect, in: bounds)
    }

    static func moved(_ start: CGRect, by t: CGSize, in map: CGSize) -> CGRect {
        clamped(start.offsetBy(dx: t.width, dy: t.height), in: area(in: map))
    }

    /// Растягивание за край или угол: -1 левый или верхний край, 1 правый или нижний, 0 не меняется; противоположный край стоит на месте
    static func resized(_ start: CGRect, by t: CGSize, horizontal: Int, vertical: Int, in map: CGSize) -> CGRect {
        let bounds = area(in: map)
        var rect = start
        if horizontal < 0 {
            rect.origin.x = min(max(start.minX + t.width, bounds.minX), start.maxX - minSize.width)
            rect.size.width = start.maxX - rect.minX
        } else if horizontal > 0 {
            rect.size.width = max(min(start.maxX + t.width, bounds.maxX), start.minX + minSize.width) - start.minX
        }
        if vertical < 0 {
            rect.origin.y = min(max(start.minY + t.height, bounds.minY), start.maxY - minSize.height)
            rect.size.height = start.maxY - rect.minY
        } else if vertical > 0 {
            rect.size.height = max(min(start.maxY + t.height, bounds.maxY), start.minY + minSize.height) - start.minY
        }
        return rect
    }

    /// Сдвиг внутрь области; панель крупнее области прижимается к её левому верхнему краю
    private static func clamped(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        var rect = rect
        rect.origin.x = max(bounds.minX, min(rect.minX, bounds.maxX - rect.width))
        rect.origin.y = max(bounds.minY, min(rect.minY, bounds.maxY - rect.height))
        return rect
    }
}

/// Панель текущего снимка в хронологии. Переносится за снимок, растягивается за края и углы; положение и размер запоминаются.
struct PlaybackPhotoView: View {
    /// Скорость, выше которой кадры сменяются быстрее, чем их успевают готовить: буфер выключается
    private static let viewingMaxRate = 5.0

    @Environment(LibraryStore.self) private var store
    let playback: Playback
    let placement: PhotoPanelPlacement
    let mapSize: CGSize
    let onPlace: (PhotoPanelPlacement) -> Void
    @State private var model = PlaybackPhotoModel()
    /// Рамка во время переноса или растягивания: сохраняется только в конце, чтобы окно не пересчитывалось на каждый кадр
    @State private var interaction: (start: CGRect, current: CGRect)?
    @State private var hovering = false

    private var frame: CGRect { placement.frame(in: mapSize) }
    private var shown: CGRect { interaction?.current ?? frame }

    /// Размер превью в пикселях: с запасом на Retina и шагом 200 px, чтобы не перезапрашивать снимок на каждый пункт
    private var requestSize: CGSize {
        CGSize(width: (frame.width * 2 / 200).rounded(.up) * 200, height: (frame.height * 2 / 200).rounded(.up) * 200)
    }

    var body: some View {
        preview
            .frame(width: shown.width, height: shown.height)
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
            .overlay(alignment: .bottomTrailing) {
                if hovering || interaction != nil {
                    ResizeGrip()
                        .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .frame(width: 9, height: 9)
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .pointerStyle(interaction == nil ? PointerStyle.grabIdle : PointerStyle.grabActive)
            .onTapGesture(count: 2) { openInPhotos() }
            .gesture(placing(minimumDistance: 3) { start, t in PhotoPanelPlacement.moved(start, by: t, in: mapSize) })
            .help("Drag to move, double-click to open the photo in Photos")
            .overlay { resizeHandles }
            .onHover { hovering = $0 }
            .position(x: shown.midX, y: shown.midY)
            .onChange(of: playback.head, initial: true) { _, head in
                model.show(head, uuid: uuid(head), fast: playback.isPlaying && playback.rate > 2, size: requestSize) // медленный показ сразу в хорошем качестве
                buffer()
            }
            .onChange(of: playback.isPlaying) { _, playing in
                if !playing { model.show(playback.head, uuid: uuid(playback.head), fast: false, size: requestSize) } // на паузе в хорошем качестве
                buffer()
            }
            .onChange(of: requestSize) { // панель растянули: снимок в новом размере
                model.show(playback.head, uuid: uuid(playback.head), fast: false, size: requestSize)
            }
            .onDisappear {
                model.cancel()
                PhotosBridge.stopBuffer()
            }
    }

    @ViewBuilder private var preview: some View {
        switch model.status {
        case .ready:
            if let image = model.image { Image(nsImage: image).resizable().scaledToFit() }
        case .waiting:
            message(playback.sequence.isEmpty ? "No photos in this period" : "Start playback to see the current photo here")
        case .missing:
            message("This photo is no longer in the library")
        case .noIdentifier:
            message("Refresh data from Photos to see previews")
        case .noAccess:
            VStack(spacing: 8) {
                message("No access to the Photos library")
                Button("Open Settings") { NSWorkspace.shared.open(PhotosBridge.privacySettingsURL) }
                    .controlSize(.small)
            }
        }
    }

    private var isVideo: Bool {
        guard let head = playback.head, let ds = store.dataset, head < ds.count else { return false }
        return ds.snapshot.isVideo[head]
    }

    /// Следующие кадры последовательности грузятся заранее и ждут в кеше, поэтому показ не спотыкается.
    /// На быстром показе кадр сменяется раньше, чем успевает загрузиться, и буфер только отменяет сам себя.
    private func buffer() {
        let sequence = playback.sequence
        guard !sequence.isEmpty, let uuids = store.dataset?.snapshot.uuid,
              !playback.isPlaying || playback.rate <= Self.viewingMaxRate else {
            PhotosBridge.stopBuffer()
            return
        }
        let next = min(max(0, playback.shown), sequence.count) // текущий кадр уже показан, буфер начинается со следующего
        let window = sequence[next..<min(sequence.count, next + PhotoCache.bufferSize)]
        let wanted = window.compactMap { $0 < uuids.count ? uuids[$0] : nil }.filter { !$0.isEmpty }
        PhotosBridge.buffer(uuids: wanted, size: requestSize, contentMode: .aspectFit)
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

    /// Перенос и растягивание считаются от рамки в начале жеста и в координатах окна: панель едет под курсором
    private func placing(minimumDistance: CGFloat, _ change: @escaping (CGRect, CGSize) -> CGRect) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .onChanged { value in
                let start = interaction?.start ?? frame
                interaction = (start, change(start, value.translation))
            }
            .onEnded { _ in
                if let interaction { onPlace(PhotoPanelPlacement(frame: interaction.current, in: mapSize)) }
                interaction = nil
            }
    }

    /// Ручки по краям и в углах панели
    private var resizeHandles: some View {
        ZStack {
            handle(-1, 0, .leading).frame(width: 6).frame(maxWidth: .infinity, alignment: .leading)
            handle(1, 0, .trailing).frame(width: 6).frame(maxWidth: .infinity, alignment: .trailing)
            handle(0, -1, .top).frame(height: 6).frame(maxHeight: .infinity, alignment: .top)
            handle(0, 1, .bottom).frame(height: 6).frame(maxHeight: .infinity, alignment: .bottom)
            handle(-1, -1, .topLeading).frame(width: 14, height: 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            handle(1, -1, .topTrailing).frame(width: 14, height: 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            handle(-1, 1, .bottomLeading).frame(width: 14, height: 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            handle(1, 1, .bottomTrailing).frame(width: 14, height: 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    private func handle(_ horizontal: Int, _ vertical: Int, _ position: FrameResizePosition) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: position))
            .gesture(placing(minimumDistance: 1) { start, t in
                PhotoPanelPlacement.resized(start, by: t, horizontal: horizontal, vertical: vertical, in: mapSize)
            })
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(16)
    }
}

/// Две насечки в правом нижнем углу панели: подсказка, что её можно растянуть
private struct ResizeGrip: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for k in [0.5, 1.0] {
            path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - rect.height * k))
            path.addLine(to: CGPoint(x: rect.maxX - rect.width * k, y: rect.maxY))
        }
        return path
    }
}

extension PhotoPanelPlacement {
    /// Привязка к ближайшему углу по центру панели
    init(frame: CGRect, in map: CGSize) {
        let bounds = Self.area(in: map)
        let leading = frame.midX < bounds.midX, top = frame.midY < bounds.midY
        self.init(leading: leading, top: top, dx: leading ? frame.minX : map.width - frame.maxX,
                  dy: top ? frame.minY : map.height - frame.maxY, size: frame.size)
    }
}

/// В настройках строкой «leading,top,dx,dy,width,height»
extension PhotoPanelPlacement: RawRepresentable {
    init?(rawValue: String) {
        let v = rawValue.split(separator: ",").compactMap { Double($0) }
        guard v.count == 6 else { return nil }
        self.init(leading: v[0] != 0, top: v[1] != 0, dx: v[2], dy: v[3], size: CGSize(width: v[4], height: v[5]))
    }

    var rawValue: String {
        [leading ? 1 : 0, top ? 1 : 0, dx, dy, size.width, size.height].map { "\(Double($0))" }.joined(separator: ",")
    }
}
