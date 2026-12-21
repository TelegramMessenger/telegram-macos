import TelegramContext
import TelegramTheme

final class GalleryLivePhotoBadge: GalleryBadge {
    init?(context: any AccountContextProtocol) {
        super.init(context: context, id: "gallery.live_photo", event: "toggle", images: GalleryChromeImages([
            "galleryLivePhoto:play": { theme.icons[.galleryLivePhotoPlay] },
            "galleryLivePhoto:playing": { theme.icons[.galleryLivePhotoPlaying] },
        ]))
    }

    func update(isPlaying: Bool) {
        screen.handle("playback", [.bool(isPlaying)])
        fitContent()
    }
}
