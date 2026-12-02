import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TGUIKit


final class ChatHeaderDocumentImages: LoomImageSource {
    weak var document: ChatHeaderDocumentView?
    let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    private func route(_ name: String) -> (source: LoomImageSource, name: String)? {
        guard let routed = ChatHeaderDocumentLayout.route(name), let document, document.routesImages(routed.key) else { return nil }
        guard let source = document.imageSource(for: routed.key) ?? fallback else { return nil }
        return (source, routed.id)
    }

    private func owner(_ name: String) -> LoomImageSource? {
        if fallback?.handles(name) == true {
            return fallback
        }
        return document?.imageSources.first(where: { $0.handles(name) })
    }

    func handles(_ name: String) -> Bool {
        if let routed = route(name) {
            return routed.source.handles(routed.name)
        }
        return owner(name) != nil
    }

    func appliesTransforms(_ name: String) -> Bool {
        if let routed = route(name) {
            return routed.source.appliesTransforms(routed.name)
        }
        return owner(name)?.appliesTransforms(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let routed = route(name) {
            return routed.source.loadImage(routed.name, size: size, scale: scale, update: update)
        }
        return owner(name)?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let routed = route(name) {
            return routed.source.loadImage(routed.name, size: size, scale: scale, options: options, update: update)
        }
        return owner(name)?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        if let routed = route(id) {
            return routed.source.inlineMedia(routed.name, size: size, tint: tint)
        }
        for source in document?.imageSources ?? [] {
            if let media = source.inlineMedia(id, size: size, tint: tint) {
                return media
            }
        }
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }
}
