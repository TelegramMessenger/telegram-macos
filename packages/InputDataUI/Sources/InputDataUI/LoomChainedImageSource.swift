import Foundation
import LoomCore
import LoomUI

public final class LoomChainedImageSource: LoomImageSource {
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

    public enum FallbackOptions { case whenSupported, always, withDefault }
    public typealias Update = (LoomPixelImage?, Bool) -> Void
    public typealias Load = (String, CGSize, CGFloat, LoomImageOptions?, @escaping Update) -> LoomImageRequest?

    private let names: Names
    private let fallback: LoomImageSource?
    private let fallbackOptions: FallbackOptions
    private let forwardsInlineMedia: Bool
    private let localTransforms: (String) -> Bool
    private let localSize: (String, CGFloat) -> CGSize?
    private let loadLocal: Load

    public init(_ names: Names, fallback: LoomImageSource?, fallbackOptions: FallbackOptions = .whenSupported, forwardsInlineMedia: Bool = true, localTransforms: @escaping (String) -> Bool = { _ in false }, localSize: @escaping (String, CGFloat) -> CGSize? = { _, _ in nil }, load: @escaping Load) {
        self.localSize = localSize
        (self.names, self.fallback, self.fallbackOptions, self.forwardsInlineMedia, self.localTransforms, self.loadLocal) = (names, fallback, fallbackOptions, forwardsInlineMedia, localTransforms, load)
    }

    public func handles(_ name: String) -> Bool { names.contains(name) || fallback?.handles(name) == true }
    public func appliesTransforms(_ name: String) -> Bool { names.contains(name) ? localTransforms(name) : fallback?.appliesTransforms(name) == true }
    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { forwardsInlineMedia ? fallback?.inlineMedia(id, size: size, tint: tint) : nil }
    public func drawsRowThumbInWindowSpace(_ name: String) -> Bool { !names.contains(name) && fallback?.drawsRowThumbInWindowSpace(name) == true }
    public func imageSize(_ name: String, scale: CGFloat) -> CGSize? { names.contains(name) ? localSize(name, scale) : fallback?.imageSize(name, scale: scale) }
    public func contentIdentity(_ name: String) -> String { names.contains(name) ? name : (fallback?.contentIdentity(name) ?? name) }
    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping Update) -> LoomImageRequest? { load(name, size: size, scale: scale, options: nil, update: update) }
    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping Update) -> LoomImageRequest? { load(name, size: size, scale: scale, options: options, update: update) }

    private func load(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions?, update: @escaping Update) -> LoomImageRequest? {
        if names.contains(name) { return loadLocal(name, size, scale, options, update) }
        guard let fallback else { return nil }
        let options = options ?? (fallbackOptions == .withDefault ? LoomImageOptions() : nil)
        if let options, fallbackOptions != .whenSupported || fallback.appliesTransforms(name) {
            return fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return fallback.loadImage(name, size: size, scale: scale, update: update)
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
