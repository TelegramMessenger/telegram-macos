import Foundation; import LoomCore
import LoomUI
import TelegramMediaImages
import TelegramMedia

final class InstantPageMediaImages: LoomImageSource {
    private let base: LoomMediaImages
    private let hold: (String) -> Void
    private let release: (String) -> Void

    init(base: LoomMediaImages, hold: @escaping (String) -> Void, release: @escaping (String) -> Void) {
        self.base = base
        self.hold = hold
        self.release = release
    }

    func handles(_ name: String) -> Bool {
        base.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        base.appliesTransforms(name)
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        base.imageSize(name, scale: scale)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        tracked(name, base.loadImage(name, size: size, scale: scale, update: update))
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        tracked(name, base.loadImage(name, size: size, scale: scale, options: options, update: update))
    }

    private func tracked(_ name: String, _ request: LoomImageRequest?) -> LoomImageRequest? {
        guard let request, name.hasPrefix(LoomMediaImages.prefix) else { return request }
        let key = String(name.dropFirst(LoomMediaImages.prefix.count))
        hold(key)
        let release = self.release
        return LoomImageRequest(cancel: {
            request.cancel()
            release(key)
        })
    }
}
