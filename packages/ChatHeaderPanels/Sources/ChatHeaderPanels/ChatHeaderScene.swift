import Foundation
import LoomCore
import LoomUI
import PlatformServices

public struct ChatHeaderScene {
    public let view: LoomView
    public let sources: ChatHeaderSceneSources
    public let viewport: () -> NSRect
    public let popup: (LoomSplitSlot) -> Void
    public let plugin: (LoomViewSlot?) -> Void

    public init(view: LoomView, sources: ChatHeaderSceneSources, viewport: @escaping () -> NSRect, popup: @escaping (LoomSplitSlot) -> Void, plugin: @escaping (LoomViewSlot?) -> Void) {
        self.view = view
        self.sources = sources
        self.viewport = viewport
        self.popup = popup
        self.plugin = plugin
    }
}

public final class ChatHeaderSceneSources: LoomImageSource {
    weak var document: ChatHeaderDocumentView?
    private let scene: LoomImageSource
    private let fallback: LoomImageSource?

    public init(scene: LoomImageSource, fallback: LoomImageSource?) {
        self.scene = scene
        self.fallback = fallback
    }

    public static func claims(_ element: Element) -> Bool {
        let image = element.style.image
        return image.hasPrefix("title:") || image.hasPrefix("pinned:") || image.hasPrefix("searchtag:")
    }

    public func media(_ element: Element) -> LoomNativeControl? { document?.media(element) }
    public func layer(_ element: Element) -> LoomHostedLayer? { document?.hostedLayer(element) }

    private func route(_ name: String) -> (source: LoomImageSource, name: String)? {
        guard let routed = ChatHeaderDocumentLayout.route(name), let document, document.routesImages(routed.key),
              let source = document.imageSource(for: routed.key) ?? fallback else { return nil }
        return (source, routed.id)
    }

    private func source(_ name: String) -> (source: LoomImageSource, name: String)? {
        if let routed = route(name) { return routed }
        let shared = [scene, fallback].compactMap { $0 }
        return (shared + (document?.imageSources ?? [])).first { $0.handles(name) }.map { ($0, name) }
    }

    public func handles(_ name: String) -> Bool {
        source(name).map { $0.source.handles($0.name) } == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        source(name).map { $0.source.appliesTransforms($0.name) } == true
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        source(name).flatMap { $0.source.loadImage($0.name, size: size, scale: scale, update: update) }
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        source(name).flatMap { $0.source.loadImage($0.name, size: size, scale: scale, options: options, update: update) }
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        if let routed = route(id) { return routed.source.inlineMedia(routed.name, size: size, tint: tint) }
        let sources = [scene] + (document?.imageSources ?? []) + [fallback].compactMap { $0 }
        return sources.lazy.compactMap { $0.inlineMedia(id, size: size, tint: tint) }.first
    }
}
