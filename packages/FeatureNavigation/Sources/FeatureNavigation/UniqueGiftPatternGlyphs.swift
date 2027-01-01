import Foundation
import LoomApp
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramUtils
import TelegramContext
import PlatformServices

public final class UniqueGiftPatternGlyphs {
    public static let shared = UniqueGiftPatternGlyphs()

    private static let queue = Queue(name: "org.telegram.uniqueGiftPatternGlyphs", qos: .userInitiated)

    private let glyphs = MemoryCache<Int64, LoomPixelImage>(maximumCount: 64, idleTimeout: 10.0 * 60.0, expiresOnUse: false, sweepInterval: 60.0, sweepLeeway: .seconds(5), sweepQueue: .main, clock: { Date.timeIntervalSinceReferenceDate })
    private var loading: [Int64: (disposable: Disposable, subscribers: Bag<(LoomPixelImage?) -> Void>)] = [:]

    public func cachedGlyph(fileId: Int64) -> LoomPixelImage? {
        assert(Thread.isMainThread)
        return self.glyphs.value(forKey: fileId)
    }

    public func glyph(context: any AccountContextProtocol, pattern: CollectibleContent.Pattern) -> Signal<LoomPixelImage, NoError> {
        glyph(fileId: pattern.fileId) { UniqueGiftPatternGlyphs.load(context: context, pattern: pattern) }
    }

    func glyph(fileId: Int64, load: @escaping () -> Signal<LoomPixelImage, NoError>) -> Signal<LoomPixelImage, NoError> {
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
            let bag = existing ?? Bag<(LoomPixelImage?) -> Void>()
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

    private func complete(fileId: Int64, glyph: LoomPixelImage?) {
        if let glyph { self.glyphs.insert(glyph, forKey: fileId) }
        guard let loading = self.loading.removeValue(forKey: fileId) else {
            return
        }
        loading.disposable.dispose()
        for subscriber in loading.subscribers.copyItems() {
            subscriber(glyph)
        }
    }

    private static func load(context: any AccountContextProtocol, pattern: CollectibleContent.Pattern) -> Signal<LoomPixelImage, NoError> {
        let file: Signal<TelegramMediaFile?, NoError>
        switch pattern {
        case let .file(value):
            file = .single(value)
        case let .fileId(id):
            file = context.engine.stickers.resolveInlineStickers(fileIds: [id]) |> map { $0[id] } |> take(1)
        }
        let engine = context.engine
        return file |> mapToSignal { file -> Signal<LoomPixelImage, NoError> in
            guard let file = file else {
                return .complete()
            }
            let size = NSMakeSize(96, 96)
            let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: aspectSize, scale: 1.0)
            return UniqueGiftPatternGlyphs.glyph(from: chatMessageAnimatedSticker(engine: engine, file: file.packFileReference, small: false, scale: 1.0, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.isVideoSticker) |> map { data in
                { data.data.fullSizeComplete ? data.execute(arguments, data.data)?.makeImage() : nil }
            })
        }
    }

    static func template(_ image: LoomPixelImage) -> LoomPixelImage {
        LoomImageTransform.tinted(image, color: .white, space: LoomRasterSpace.sRGB)
    }

    static func glyph(from pictures: Signal<() -> LoomPixelImage?, NoError>) -> Signal<LoomPixelImage, NoError> {
        pictures
            |> deliverOn(queue)
            |> mapToSignal { picture in picture().map { .single(template($0)) } ?? .complete() }
            |> take(1)
    }
}
