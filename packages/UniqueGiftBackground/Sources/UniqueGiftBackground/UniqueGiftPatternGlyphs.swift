import Foundation
import LoomCore; import LoomUI; import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import UniqueGiftRenderer

public final class UniqueGiftPatternGlyphs {
    public typealias PictureLoader = (_ postbox: Postbox, _ file: FileMediaReference, _ size: CGSize, _ fittedSize: CGSize) -> Signal<() -> LoomPixelImage?, NoError>

    public static let shared = UniqueGiftPatternGlyphs()
    public static var loadPicture: PictureLoader = { _, _, _, _ in .complete() }

    private static let queue = Queue(name: "org.telegram.uniqueGiftPatternGlyphs", qos: .userInitiated)

    private let glyphs = UniqueGiftGlyphCache(capacity: 64, idleTimeout: 10.0 * 60.0)
    private var loading: [Int64: (disposable: Disposable, subscribers: Bag<(UniqueGiftGlyph?) -> Void>)] = [:]

    public func cachedGlyph(fileId: Int64) -> UniqueGiftGlyph? {
        assert(Thread.isMainThread)
        return self.glyphs.glyph(for: fileId)
    }

    public func glyph(context: any AccountContextProtocol, pattern: UniqueGiftBackgroundContent.Pattern) -> Signal<UniqueGiftGlyph, NoError> {
        glyph(fileId: pattern.fileId) { UniqueGiftPatternGlyphs.load(context: context, pattern: pattern) }
    }

    func glyph(fileId: Int64, load: @escaping () -> Signal<UniqueGiftGlyph, NoError>) -> Signal<UniqueGiftGlyph, NoError> {
        Signal { [weak self] subscriber in
            assert(Thread.isMainThread)
            guard let self = self else {
                return EmptyDisposable
            }
            if let glyph = self.glyphs.glyph(for: fileId) {
                subscriber.putNext(glyph)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let existing = self.loading[fileId]?.subscribers
            let bag = existing ?? Bag<(UniqueGiftGlyph?) -> Void>()
            let index = bag.add { glyph in
                if let glyph { subscriber.putNext(glyph) }
                subscriber.putCompletion()
            }
            if existing == nil {
                let disposable = MetaDisposable()
                self.loading[fileId] = (disposable, bag)
                disposable.set((load() |> map(Optional.some) |> then(.single(nil)) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] glyph in
                    self?.complete(fileId: fileId, glyph: glyph)
                }))
            }
            return ActionDisposable { [weak self] in
                Queue.mainQueue().async {
                    guard let self = self, let loading = self.loading[fileId], loading.subscribers === bag else {
                        return
                    }
                    loading.subscribers.remove(index)
                    if loading.subscribers.isEmpty {
                        loading.disposable.dispose()
                        self.loading.removeValue(forKey: fileId)
                    }
                }
            }
        } |> runOn(Queue.mainQueue())
    }

    public func removeAll() {
        assert(Thread.isMainThread)
        self.glyphs.removeAll()
    }

    private func complete(fileId: Int64, glyph: UniqueGiftGlyph?) {
        if let glyph { self.glyphs.set(glyph, for: fileId) }
        guard let loading = self.loading.removeValue(forKey: fileId) else {
            return
        }
        loading.disposable.dispose()
        for subscriber in loading.subscribers.copyItems() {
            subscriber(glyph)
        }
    }

    private static func reference(for file: TelegramMediaFile) -> FileMediaReference {
        for attribute in file.attributes {
            switch attribute {
            case let .Sticker(_, packReference, _):
                if let packReference = packReference {
                    return .stickerPack(stickerPack: packReference, media: file)
                }
            case let .CustomEmoji(_, _, _, packReference):
                if let packReference = packReference {
                    return .stickerPack(stickerPack: packReference, media: file)
                }
            default:
                break
            }
        }
        return .standalone(media: file)
    }

    private static func load(context: any AccountContextProtocol, pattern: UniqueGiftBackgroundContent.Pattern) -> Signal<UniqueGiftGlyph, NoError> {
        let file: Signal<TelegramMediaFile?, NoError>
        switch pattern {
        case let .file(value):
            file = .single(value)
        case let .fileId(id):
            file = context.engine.stickers.resolveInlineStickers(fileIds: [id]) |> map { $0[id] } |> take(1)
        }
        let postbox = context.account.postbox
        return file |> mapToSignal { file -> Signal<UniqueGiftGlyph, NoError> in
            guard let file = file else {
                return .never()
            }
            let pixelSize = CGFloat(UniqueGiftBackgroundRenderer.glyphPixelSize)
            let size = CGSize(width: pixelSize, height: pixelSize)
            let fittedSize = file.dimensions.map { CGSize(width: CGFloat($0.width), height: CGFloat($0.height)).aspectFitted(size) } ?? size
            return UniqueGiftPatternGlyphs.glyph(from: UniqueGiftPatternGlyphs.loadPicture(postbox, UniqueGiftPatternGlyphs.reference(for: file), size, fittedSize))
        }
    }

    static func glyph(from pictures: Signal<() -> LoomPixelImage?, NoError>) -> Signal<UniqueGiftGlyph, NoError> {
        pictures
            |> deliverOn(queue)
            |> mapToSignal { picture in picture().flatMap { UniqueGiftGlyph(image: $0) }.map { .single($0) } ?? .complete() }
            |> take(1)
    }
}
