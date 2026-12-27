import Foundation
import LoomCore; import LoomUI; import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramUtils
import TelegramContext
import UniqueGiftRenderer

public final class UniqueGiftPatternGlyphs {
    public static let shared = UniqueGiftPatternGlyphs()

    private static let queue = Queue(name: "org.telegram.uniqueGiftPatternGlyphs", qos: .userInitiated)

    private let glyphs = UniqueGiftGlyphCache(capacity: 64, idleTimeout: 10.0 * 60.0)
    private var loading: [Int64: (disposable: Disposable, subscribers: Bag<(UniqueGiftGlyph?) -> Void>)] = [:]

    public func cachedGlyph(fileId: Int64) -> UniqueGiftGlyph? {
        assert(Thread.isMainThread)
        return self.glyphs.value(forKey: fileId)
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
            if let glyph = self.glyphs.value(forKey: fileId) {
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
        if let glyph { self.glyphs.insert(glyph, forKey: fileId) }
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
                return .complete()
            }
            let pixelSize = CGFloat(UniqueGiftBackgroundRenderer.glyphPixelSize)
            let size = NSMakeSize(pixelSize, pixelSize)
            let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: aspectSize, scale: 1.0)
            return UniqueGiftPatternGlyphs.glyph(from: chatMessageAnimatedSticker(postbox: postbox, file: UniqueGiftPatternGlyphs.reference(for: file), small: false, scale: 1.0, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.isVideoSticker) |> map { data in
                { data.data.fullSizeComplete ? data.execute(arguments, data.data)?.makeImage() : nil }
            })
        }
    }

    static func glyph(from pictures: Signal<() -> LoomPixelImage?, NoError>) -> Signal<UniqueGiftGlyph, NoError> {
        pictures
            |> deliverOn(queue)
            |> mapToSignal { picture in picture().flatMap { UniqueGiftGlyph(image: $0) }.map { .single($0) } ?? .complete() }
            |> take(1)
    }
}
