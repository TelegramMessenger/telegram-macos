import Foundation
import ColorPalette
import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages
import TelegramTheme
import TelegramUtils
import UniqueGiftBackground
import WalletContext
import LoomUI
import LoomCore
import InputDataUI

private let walletCollectibleLottieMaximumSize = 5 * 1024 * 1024

func walletCollectibleLottieData(_ data: Data) -> Data? {
    guard data.count <= walletCollectibleLottieMaximumSize else { return nil }
    guard data.starts(with: [0x1f, 0x8b]) || data.first(where: { ![UInt8(9), 10, 13, 32].contains($0) }) == 123 else { return nil }
    return data
}

func walletCollectibleLottieContents(context: any AccountContextProtocol, file: TelegramMediaWebFile, synchronous: Bool, next: @escaping (Data) -> Void) -> Disposable {
    let mediaBox = context.account.postbox.mediaBox
    let disposable = DisposableSet()
    disposable.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: file.resource)).start())
    disposable.add((mediaBox.resourceData(file.resource, attemptSynchronously: synchronous)
    |> filter { $0.complete }
    |> take(1)
    |> deliverOnMainQueue).start(next: { data in
        guard data.size <= Int64(walletCollectibleLottieMaximumSize), let fileData = data.read(), let contents = walletCollectibleLottieData(fileData) else { return }
        next(contents)
    }))
    return disposable
}

func walletCollectibleWebFile(_ file: WalletNftFile?) -> TelegramMediaWebFile? {
    guard let file else {
        return nil
    }
    return TelegramMediaWebFile(resource: file.resource, mimeType: file.mimeType, size: file.size, attributes: [])
}

struct WalletCollectibleArtwork {
    var gift: StarGift.UniqueGift?
    var art: LoomPixelImage?
    var artInset: Double?
    var modelFile: Data?
    var styleSource: (inner: Int32, outer: Int32, pattern: Int32, patternFile: Data?)?
    var pattern: LoomPixelImage?
    fileprivate(set) var revision = 0

    struct Shades: Encodable { let outer, inner: Int32 }
    var shades: Shades? { styleSource.map { Shades(outer: $0.outer, inner: $0.inner) } }
}

private func walletCollectibleModelFile(_ gift: StarGift.UniqueGift) -> TelegramMediaFile? {
    for case let .model(_, file, _, _) in gift.attributes { return file }
    return nil
}

private func walletCollectiblePattern(_ gift: StarGift.UniqueGift) -> TelegramMediaFile? {
    var pattern: TelegramMediaFile?
    for case let .pattern(_, file, _) in gift.attributes { pattern = file }
    return pattern
}

private func walletCollectibleFileReference(_ file: TelegramMediaFile) -> FileMediaReference {
    for attribute in file.attributes {
        switch attribute {
        case let .Sticker(_, packReference, _):
            if let packReference {
                return .stickerPack(stickerPack: packReference, media: file)
            }
        case let .CustomEmoji(_, _, _, packReference):
            if let packReference {
                return .stickerPack(stickerPack: packReference, media: file)
            }
        default:
            break
        }
    }
    return .standalone(media: file)
}

func walletCollectiblePhoto(_ file: TelegramMediaWebFile, context: any AccountContextProtocol, size: CGSize, scale: CGFloat, actualDimensions: Bool, deliver: @escaping LoomImagePipeline.Deliver) -> () -> Void {
    let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size, scale: scale)
    let fetch = fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: file.resource)).start()
    let disposable = (chatMessageWebFilePhoto(account: context.account, photo: file, scale: scale, useActualDimensions: actualDimensions)
    |> deliverOnMainQueue).start(next: { data in
        deliver(data.execute(arguments, data.data)?.makeImage(), data.data.fullSizeComplete)
    })
    return {
        disposable.dispose()
        fetch.dispose()
    }
}

func walletEncodedMediaFile(_ file: TelegramMediaFile) -> Data {
    let encoder = PostboxEncoder()
    encoder.encodeRootObject(file)
    return encoder.makeData()
}

func walletDecodedMediaFile(_ data: Data) -> TelegramMediaFile? {
    return PostboxDecoder(buffer: MemoryBuffer(data: data)).decodeRootObject() as? TelegramMediaFile
}

final class WalletCollectibleArtworks {
    static let shared = WalletCollectibleArtworks()
    static let artSide: Int = 320
    static let documentArtInset = LoomDocumentValue(document: { try? LoomScreenSource.bundled(id: "wallet.sticker-stage", bundle: .module).bundledDocument() }, handler: "measureArt", value: "artInset") { $0?.asDouble }
    static let patternSide: Int = 160

    private let queue = Queue(name: "org.telegram.walletCollectibleArtworks", qos: .userInitiated)
    private final class Entry {
        var value = WalletCollectibleArtwork()
        let changes = Promise<WalletCollectibleArtwork>(WalletCollectibleArtwork())
        let loads = DisposableSet()
        weak var postbox: Postbox?
        var requested = false
        var model: MediaId?
        var inset: Double?
        var pattern: MediaId?
    }
    private var entries: [String: Entry] = [:]
    private var revision = 0
    private let retention = WalletCollectibleArtworkRetention<String>(imageIdleTimeout: 60.0, entryIdleTimeout: 30.0 * 60.0)
    private var sweepTimer: SwiftSignalKit.Timer?
    private let appearance = MetaDisposable()

    private init() {
        appearance.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else { return }
            for entry in self.entries.values where entry.value.styleSource != nil { self.set(entry) { _ in } }
        }))
    }

    func current(_ address: String) -> WalletCollectibleArtwork { entries[address]?.value ?? WalletCollectibleArtwork() }

    func art(_ address: String, inset: Double) -> LoomPixelImage? {
        guard let entry = entries[address] else { return nil }
        if entry.value.artInset == inset { return entry.value.art }
        if let file = entry.value.modelFile.flatMap(walletDecodedMediaFile) { loadModel(file, address: address, inset: inset) }
        return nil
    }

    @available(macOS 10.15, *)
    func artwork(_ collectible: WalletContext.Collectible, context: any AccountContextProtocol, modelFile: Data? = nil) -> Signal<WalletCollectibleArtwork, NoError> {
        assert(Thread.isMainThread)
        let address = collectible.address
        let changes = entry(address).changes
        load(collectible, context: context, modelFile: modelFile)
        return Signal { [weak self] subscriber in
            Queue.mainQueue().async {
                self?.retention.subscribe(address)
            }
            let disposable = changes.get().start(next: { value in
                subscriber.putNext(value)
            }, completed: {
                subscriber.putCompletion()
            })
            return ActionDisposable {
                disposable.dispose()
                Queue.mainQueue().async {
                    self?.retention.unsubscribe(address)
                    self?.startSweepTimerIfNeeded()
                }
            }
        }
    }

    @available(macOS 10.15, *)
    func preload(_ collectible: WalletContext.Collectible, context: any AccountContextProtocol, modelFile: Data?) {
        assert(Thread.isMainThread)
        load(collectible, context: context, modelFile: modelFile)
    }

    private func sweep() {
        let expired = retention.expire()
        for address in expired.images {
            releaseImages(address)
        }
        for address in expired.entries {
            releaseImages(address)
            entries.removeValue(forKey: address)?.loads.dispose()
        }
        if retention.isEmpty {
            sweepTimer?.invalidate()
            sweepTimer = nil
        }
    }

    private func releaseImages(_ address: String) {
        guard let entry = entries[address] else { return }
        (entry.model, entry.inset, entry.pattern) = (nil, nil, nil)
        set(entry) { ($0.art, $0.pattern) = (nil, nil) }
    }

    private func set(_ entry: Entry, _ change: (inout WalletCollectibleArtwork) -> Void) {
        change(&entry.value)
        revision += 1
        entry.value.revision = revision
        entry.changes.set(.single(entry.value))
    }

    private func startSweepTimerIfNeeded() {
        guard sweepTimer == nil, !retention.isEmpty else {
            return
        }
        let timer = SwiftSignalKit.Timer(timeout: 30.0, repeat: true, completion: { [weak self] in
            self?.sweep()
        }, queue: Queue.mainQueue())
        sweepTimer = timer
        timer.start()
    }

    private func entry(_ address: String) -> Entry {
        if let entry = entries[address] { return entry }
        let entry = Entry()
        entries[address] = entry
        return entry
    }

    private func update(_ address: String, _ change: (inout WalletCollectibleArtwork) -> Void) {
        let entry = self.entry(address)
        set(entry, change)
        if entry.value.art != nil || entry.value.pattern != nil {
            retention.noteImages(address)
        } else {
            retention.touch(address)
        }
        startSweepTimerIfNeeded()
    }

    @available(macOS 10.15, *)
    private func load(_ collectible: WalletContext.Collectible, context: any AccountContextProtocol, modelFile: Data?) {
        guard collectible.kind == .gift else { return }
        let address = collectible.address, entry = self.entry(address)
        if entry.postbox !== context.account.postbox {
            entry.postbox = context.account.postbox
            if entry.value.art == nil || entry.value.pattern == nil {
                (entry.requested, entry.model, entry.inset, entry.pattern) = (false, nil, nil, nil)
            }
        }
        retention.touch(address)
        startSweepTimerIfNeeded()
        if entry.value.art == nil, let file = (entry.value.modelFile ?? modelFile).flatMap(walletDecodedMediaFile) {
            loadModel(file, address: address)
        }
        guard !entry.requested else {
            if let gift = entry.value.gift { loadImages(gift, address: address) }
            return
        }
        entry.requested = true
        if let gift = collectible.nft?.gift {
            apply(gift, address: address)
        } else if let slug = collectible.giftSlug {
            entry.loads.add((context.engine.payments.getUniqueStarGift(slug: slug)
            |> map(Optional.init)
            |> `catch` { _ -> Signal<StarGift.UniqueGift?, NoError> in .single(nil) }
            |> deliverOnMainQueue).start(next: { [weak self, weak entry] gift in
                if let gift { self?.apply(gift, address: address) } else { entry?.requested = false }
            }))
        }
    }

    private func apply(_ gift: StarGift.UniqueGift, address: String) {
        update(address) {
            $0.gift = gift
            for case let .backdrop(_, _, inner, outer, color, _, _) in gift.attributes {
                $0.styleSource = (inner, outer, color, walletCollectiblePattern(gift).map(walletEncodedMediaFile))
            }
        }
        loadImages(gift, address: address)
    }

    private func loadImages(_ gift: StarGift.UniqueGift, address: String) {
        let artwork = current(address)
        if artwork.art == nil, let model = artwork.modelFile.flatMap(walletDecodedMediaFile) ?? walletCollectibleModelFile(gift) {
            loadModel(model, address: address)
        }
        if artwork.pattern == nil, let pattern = walletCollectiblePattern(gift) { loadPattern(pattern, address: address) }
    }

    private func loadModel(_ file: TelegramMediaFile, address: String, inset requested: Double? = nil) {
        let entry = self.entry(address)
        guard let postbox = entry.postbox, let inset = requested ?? entry.value.artInset ?? WalletCollectibleArtworks.documentArtInset.value,
              entry.model != file.fileId || entry.inset != inset else { return }
        (entry.model, entry.inset) = (file.fileId, inset)
        update(address) { $0.modelFile = walletEncodedMediaFile(file) }
        let side = WalletCollectibleArtworks.artSide
        entry.loads.add(frame(file, box: CGFloat(side) * (1 - CGFloat(inset) * 2), postbox: postbox).start(next: { [weak self] image in
            guard let canvas = TelegramThemeInk.collectible.bitmap(image, state: ["side": .int(side), "inset": .double(inset)]) else { return }
            self?.update(address) { ($0.art, $0.artInset) = (canvas, inset) }
        }))
    }

    private func loadPattern(_ file: TelegramMediaFile, address: String) {
        let entry = self.entry(address)
        guard let postbox = entry.postbox, entry.pattern != file.fileId else { return }
        entry.pattern = file.fileId
        let side = WalletCollectibleArtworks.patternSide
        entry.loads.add(frame(file, box: CGFloat(side), postbox: postbox).start(next: { [weak self] image in
            guard let canvas = TelegramThemeInk.collectible.bitmap(image, state: ["side": .int(side)]) else { return }
            self?.update(address) { $0.pattern = canvas }
        }))
    }

    private func frame(_ file: TelegramMediaFile, box: CGFloat, postbox: Postbox) -> Signal<LoomPixelImage, NoError> {
        let size = file.dimensions?.size.aspectFitted(CGSize(width: box, height: box)) ?? CGSize(width: box, height: box)
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size, scale: 1.0)
        return chatMessageAnimatedSticker(postbox: postbox, file: walletCollectibleFileReference(file), small: false, scale: 1.0, size: size, fetched: true, thumbAtFrame: 0, isVideo: file.isVideoSticker)
        |> deliverOn(queue)
        |> mapToSignal { data -> Signal<LoomPixelImage, NoError> in
            guard data.data.fullSizeComplete, let frame = data.execute(arguments, data.data)?.makeImage() else {
                return .complete()
            }
            return .single(frame)
        }
        |> take(1)
        |> deliverOnMainQueue
    }
}

@available(macOS 10.15, *)
extension WalletCollectibleArtwork {
    func image(_ kind: String, _ argument: Double, address: String, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        if kind == "art" { return artInset == argument ? art : WalletCollectibleArtworks.shared.art(address, inset: argument) }
        guard let styleSource, size.width > 0, size.height > 0, argument > 0, kind == "backdrop" || art != nil else { return nil }
        return UniqueGiftBackgroundKey(
            geometry: kind == "backdrop" ? .header(size: size, patternCenterY: argument)
                : .item(size: CGSize(width: argument, height: argument), giftCenterY: argument / 2, cornerRadius: 0, patternOnly: kind == "pattern"),
            colors: UniqueGiftColors(center: styleSource.inner, edge: styleSource.outer, pattern: styleSource.pattern).mapped { theme.contentFilter.apply(rgb: $0) },
            glyphId: nil, scale: scale, renderSpace: LoomRasterSpace.sRGB).render(glyph: pattern.flatMap { UniqueGiftGlyph(image: $0) })
    }

    var style: WalletContext.CardGiftStyle? {
        guard let styleSource else {
            return nil
        }
        return WalletContext.CardGiftStyle(innerColor: styleSource.inner, outerColor: styleSource.outer, patternColor: styleSource.pattern, patternFile: styleSource.patternFile)
    }
}
