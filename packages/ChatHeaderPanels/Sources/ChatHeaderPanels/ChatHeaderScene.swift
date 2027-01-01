import Foundation
import InputDataUI
import LoomApp
import LoomUI
import PlatformServices

public struct ChatHeaderScene {
    public let view: any LoomPageView
    public let sources: ChatHeaderSceneSources
    public let viewport: () -> NSRect
    public let popup: (any LoomPageView, Bool) -> Void
    public let plugin: (LoomViewSlot?) -> Void

    public init(view: any LoomPageView, sources: ChatHeaderSceneSources, viewport: @escaping () -> NSRect, popup: @escaping (any LoomPageView, Bool) -> Void, plugin: @escaping (LoomViewSlot?) -> Void) {
        self.view = view
        self.sources = sources
        self.viewport = viewport
        self.popup = popup
        self.plugin = plugin
    }
}

public final class ChatHeaderSceneSources: LoomRoutedImages {
    weak var document: ChatHeaderDocumentView?
    private let scene: LoomImageSource
    private let fallback: LoomImageSource?

    public init(scene: LoomImageSource, fallback: LoomImageSource?) {
        self.scene = scene
        self.fallback = fallback
    }

    public func media(_ element: any LoomMediaSlot) -> LoomNativeControl? { document?.media(element) }
    public func layer(_ element: any LoomMediaSlot) -> LoomHostedLayer? { document?.hostedLayer(element) }
    public func perform(_ name: String, _ arguments: [Value]) -> Bool { document?.receive(name, arguments) == true }

    private func panel(_ name: String) -> (source: LoomImageSource, name: String)? {
        guard let routed = ChatHeaderDocumentLayout.route(name), let document, document.routesImages(routed.key),
              let source = document.imageSource(for: routed.key) ?? fallback else { return nil }
        return (source, routed.id)
    }

    override public func route(_ name: String) -> (source: LoomImageSource, name: String)? {
        if let routed = panel(name) { return routed }
        if name.hasPrefix("emoji:"), let routed = panel(String(name.dropFirst("emoji:".count))) { return routed }
        let shared = [scene, fallback].compactMap { $0 }.first { $0.handles(name) }
        return (shared ?? document?.imageSources.first { $0.handles(name) }).map { ($0, name) }
    }

    override public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        if let routed = panel(id) { return routed.source.inlineMedia(routed.name, size: size, tint: tint) }
        let sources = [scene] + (document?.imageSources ?? []) + [fallback].compactMap { $0 }
        return sources.lazy.compactMap { $0.inlineMedia(id, size: size, tint: tint) }.first
    }
}
