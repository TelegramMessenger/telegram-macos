import Cocoa
import Foundation
import LoomCore
import LoomUI
import TelegramContext
import UniqueGiftBackground
import StarsUI

public final class GiftCraftingAreaController: GiftCraftingAreaProviding {
    private let context: any AccountContextProtocol
    private let artwork: GiftCraftingAreaArtwork
    private var session: GiftCraftingAreaSession?

    public var onState: ((Value) -> Void)?

    public init(context: any AccountContextProtocol, backdrops: UniqueGiftLoomImages) {
        self.context = context
        self.artwork = GiftCraftingAreaArtwork(context: context, backdrops: backdrops)
    }

    public func apply(_ data: GiftCraftingAreaData?) {
        guard let data else {
            session = nil
            return
        }
        if let session {
            session.apply(data: data, animated: true)
            return
        }
        let created = GiftCraftingAreaSession(context: context, artwork: artwork)
        created.onState = { [weak self] value in
            self?.onState?(value)
        }
        session = created
        created.apply(data: data, animated: false)
    }

    public func handle(_ event: String, _ arguments: [Value]) {
        guard let session else { return }
        session.handle(event, arguments)
    }

    public func handlesImage(_ name: String) -> Bool {
        artwork.handlesImage(name)
    }

    public func loadImage(_ name: String, update: @escaping (CGImage?, Bool) -> Void) {
        update(artwork.loadImage(name), false)
    }

    public func inlineMedia(_ id: String, size: CGSize) -> LoomInlineMedia? {
        artwork.inlineMedia(id, size: size)
    }

    public func makeLayer(_ name: String) -> LoomHostedLayer? {
        artwork.layer(name)
    }

    public func makeMedia(_ name: String) -> LoomNativeControl? {
        name == GiftCraftingAreaArtwork.cubeName ? session?.cube : nil
    }
}
