import AppKit
import MapKit
import Photos
import SwiftUI

/// Снимок под щелчком
struct PhotoCalloutItem {
    let uuid: String?
    let title: String   // дата и местное время
    let details: String // место, источник, расстояние от дома
    let isVideo: Bool
}

/// Выноска со снимками под щелчком: превью текущего, листание соседних и показ в Фото.
@MainActor @Observable
final class PhotoCalloutModel {
    enum Status { case loading, ready, missing, noAccess, noIdentifier }

    /// Размер запроса превью: выноска показывает его в 280 пунктов, с запасом на Retina
    private static let previewSize = CGSize(width: 560, height: 380)

    let items: [PhotoCalloutItem]
    let isTruncated: Bool
    private(set) var position: Int
    private(set) var image: NSImage?
    private(set) var status = Status.loading
    private(set) var openFailed = false
    @ObservationIgnored private var request: PHImageRequestID?

    init(items: [PhotoCalloutItem], start: Int, isTruncated: Bool) {
        self.items = items
        self.isTruncated = isTruncated
        position = min(max(0, start), items.count - 1)
    }

    var current: PhotoCalloutItem { items[position] }

    func step(_ delta: Int) {
        let next = min(items.count - 1, max(0, position + delta))
        guard next != position else { return }
        position = next
        load()
    }

    func load() {
        cancel()
        image = nil
        openFailed = false
        guard let uuid = current.uuid, !uuid.isEmpty else { status = .noIdentifier; return }
        // Соседний снимок, который уже смотрели, показывается сразу
        if let cached = PhotosBridge.cachedImage(uuid: uuid, size: Self.previewSize) {
            image = cached
            status = .ready
            return
        }
        let access = PhotosBridge.access
        PhotosBridge.log.notice("Выноска: доступ \(String(describing: access), privacy: .public)")
        switch access {
        case .allowed:
            status = .loading
            let wanted = position
            request = PhotosBridge.requestImage(uuid: uuid, size: Self.previewSize) { [weak self] image in
                guard let self, self.position == wanted else { return }
                if let image {
                    self.image = image
                    self.status = .ready
                } else if self.image == nil {
                    self.status = .missing
                }
            }
        case .notDetermined:
            status = .loading
            Task {
                if await PhotosBridge.requestAccess() == .notDetermined { status = .noAccess } else { load() }
            }
        case .denied:
            status = .noAccess
        }
    }

    func cancel() {
        if let request { PhotosBridge.cancel(request) }
        request = nil
    }

    func openInPhotos() {
        guard let uuid = current.uuid, !uuid.isEmpty else { return }
        PhotosBridge.openInPhotos(uuid: uuid) { [weak self] succeeded in self?.openFailed = !succeeded }
    }
}

struct PhotoCalloutView: View {
    let model: PhotoCalloutModel
    private static let width: CGFloat = 280

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.current.title).font(.headline).monospacedDigit()
            preview
            Text(model.current.details)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if model.items.count > 1 {
                    Button { model.step(-1) } label: { Image(systemName: "chevron.left") }
                        .disabled(model.position == 0)
                    Text("\(model.position + 1) of \(model.items.count)\(model.isTruncated ? " nearest" : "")")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button { model.step(1) } label: { Image(systemName: "chevron.right") }
                        .disabled(model.position == model.items.count - 1)
                }
                Spacer()
                Button("Open in Photos") { model.openInPhotos() }
                    .disabled(model.current.uuid?.isEmpty ?? true)
            }
            .controlSize(.small)
            if model.openFailed {
                Text("Photos did not open. Allow Pinpast to control Photos in System Settings > Privacy & Security > Automation.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: Self.width)
        .padding(12)
    }

    private var preview: some View {
        Color.clear
            .frame(width: Self.width, height: 190)
            .background(.quaternary)
            .overlay {
                switch model.status {
                case .ready:
                    if let image = model.image { Image(nsImage: image).resizable().scaledToFill() }
                case .loading:
                    ProgressView().controlSize(.small)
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
            .overlay(alignment: .topLeading) {
                if model.current.isVideo {
                    Image(systemName: "video.fill")
                        .font(.caption)
                        .padding(5)
                        .background(.regularMaterial, in: Capsule())
                        .padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.openInPhotos() }
            .help("Double-click to open the photo in Photos")
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(12)
    }
}
