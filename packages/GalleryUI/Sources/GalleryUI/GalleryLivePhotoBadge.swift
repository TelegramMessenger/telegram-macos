import AppKit
import InputDataUI
import LoomUI
import TelegramContext
import TelegramTheme

private final class GalleryLivePhotoImages: LoomImageSource {
    func handles(_ name: String) -> Bool {
        name == "galleryLivePhoto:play" || name == "galleryLivePhoto:playing"
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name) else { return nil }
        update(name == "galleryLivePhoto:playing" ? theme.icons.galleryLivePhotoPlaying : theme.icons.galleryLivePhotoPlay, false)
        return nil
    }
}

final class GalleryLivePhotoBadge {
    private let screen: LoomEmbeddedScreen
    var view: NSView { screen.view }
    var onToggle: (() -> Void)?

    init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.live_photo", bundle: .module), environment: environment, account: context, frame: CGRect(x: 0, y: 0, width: 200, height: 30), images: GalleryLivePhotoImages(), prefetchImages: false) else {
            return nil
        }
        self.screen = screen
        screen.onEvent = { [weak self] event, _ in
            if event == "toggle" {
                self?.onToggle?()
            }
        }
    }

    func update(isPlaying: Bool) {
        screen.handle("playback", [.bool(isPlaying)])
        let size = LoomMenuLayout.naturalSize(screen.view)
        if view.frame.size != size {
            view.setFrameSize(size)
        }
        screen.view.updateNow()
    }
}
