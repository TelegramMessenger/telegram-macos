import Foundation
import LoomApp; import LoomCore
@_exported import protocol LoomUI.LoomImageSource
import protocol LoomUI.LoomInlineMedia
import TelegramUtils

public final class LoomChainedImageSource: LoomLayeredImageSource {
    public enum Names {
        case prefix(String), exact(String), matching((String) -> Bool)
        fileprivate func contains(_ name: String) -> Bool {
            switch self {
            case let .prefix(prefix): name.hasPrefix(prefix)
            case let .exact(key): name == key
            case let .matching(matches): matches(name)
            }
        }
    }

    public typealias Load = (String, CGSize, CGFloat, LoomImageOptions, @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest?

    private let names: Names
    public let fallback: LoomImageSource?
    private let forwardsInlineMedia: Bool
    private let localTransforms: (String) -> Bool
    private let localSize: (String, CGFloat) -> CGSize?
    private let loadLocal: Load

    public init(_ names: Names, fallback: LoomImageSource? = nil, forwardsInlineMedia: Bool = true, localTransforms: @escaping (String) -> Bool = { _ in false }, localSize: @escaping (String, CGFloat) -> CGSize? = { _, _ in nil }, load: @escaping Load) {
        self.localSize = localSize
        (self.names, self.fallback, self.forwardsInlineMedia, self.localTransforms, self.loadLocal) = (names, fallback, forwardsInlineMedia, localTransforms, load)
    }

    public convenience init(prefix: String, _ image: @escaping (String) -> LoomPixelImage?) {
        self.init(.prefix(prefix), localSize: { image($0)?.pointSize(scale: max(1, $1)) }) { name, _, _, _, update in
            update(image(name), false)
            return nil
        }
    }

    public func owns(_ name: String) -> Bool { names.contains(name) }
    public func ownSize(_ name: String, scale: CGFloat) -> CGSize? { localSize(name, scale) }
    public func appliesTransforms(_ name: String) -> Bool { owns(name) ? localTransforms(name) : fallback?.appliesTransforms(name) == true }
    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { forwardsInlineMedia ? fallback?.inlineMedia(id, size: size, tint: tint) : nil }

    public func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        loadLocal(name, size, scale, options, update)
    }
}

open class LoomRoutedImages: LoomImageSource {
    public init() {}

    open func route(_ name: String) -> (source: LoomImageSource, name: String)? { nil }
    open func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { nil }

    public func handles(_ name: String) -> Bool { route(name).map { $0.source.handles($0.name) } == true }
    public func appliesTransforms(_ name: String) -> Bool { route(name).map { $0.source.appliesTransforms($0.name) } == true }
    public func imageSize(_ name: String, scale: CGFloat) -> CGSize? { route(name).flatMap { $0.source.imageSize($0.name, scale: scale) } }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        route(name).flatMap { $0.source.loadImage($0.name, size: size, scale: scale, update: update) }
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        route(name).flatMap { $0.source.loadImage($0.name, size: size, scale: scale, options: options, update: update) }
    }
}
