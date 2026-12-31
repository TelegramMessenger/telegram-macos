import Foundation
import LoomApp; import LoomCore
import LoomUI

public protocol LoomLayeredImageSource: LoomImageSource {
    var fallback: LoomImageSource? { get }
    func owns(_ name: String) -> Bool
    func below(_ name: String) -> LoomImageSource?
    func ownSize(_ name: String, scale: CGFloat) -> CGSize?
    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest?
}

public extension LoomLayeredImageSource {
    func owns(_ name: String) -> Bool { false }
    func below(_ name: String) -> LoomImageSource? { owns(name) ? nil : fallback }
    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? { nil }

    func ownSize(_ name: String, scale: CGFloat) -> CGSize? {
        var delivered: LoomPixelImage?
        let request = loadOwn(name, size: .zero, scale: scale, options: LoomImageOptions()) { image, _ in delivered = image }
        request?.cancel()
        return request == nil ? delivered?.pointSize(scale: max(1, scale)) : nil
    }

    func handles(_ name: String) -> Bool { owns(name) || below(name)?.handles(name) == true }
    func appliesTransforms(_ name: String) -> Bool { below(name)?.appliesTransforms(name) == true }
    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { fallback?.inlineMedia(id, size: size, tint: tint) }
    func drawsRowThumbInWindowSpace(_ name: String) -> Bool { below(name)?.drawsRowThumbInWindowSpace(name) == true }
    func contentIdentity(_ name: String) -> String { below(name)?.contentIdentity(name) ?? name }
    func thumbnailImage(_ name: String, size: CGSize, scale: CGFloat) -> LoomPixelImage? { below(name)?.thumbnailImage(name, size: size, scale: scale) }
    func imageSize(_ name: String, scale: CGFloat) -> CGSize? { owns(name) ? ownSize(name, scale: scale) : below(name)?.imageSize(name, scale: scale) }

    func hasReadyImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions) -> Bool {
        below(name)?.hasReadyImage(name, size: size, scale: scale, options: options) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        owns(name) ? loadOwn(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
            : below(name)?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) { return loadOwn(name, size: size, scale: scale, options: options, update: update) }
        guard let next = below(name) else { return nil }
        return next.appliesTransforms(name) ? next.loadImage(name, size: size, scale: scale, options: options, update: update)
            : next.loadImage(name, size: size, scale: scale, update: update)
    }
}
