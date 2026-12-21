import QuartzCore
import ColorPalette
import LoomAppKit; import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import UniqueGiftRenderer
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
    var art: CGImage?
    var artInset: Double?
    var modelFile: Data?
    var styleSource: (inner: Int32, outer: Int32, pattern: Int32, patternFile: Data?)?
    var pattern: CGImage?
}

private func walletCollectibleModelFile(_ gift: StarGift.UniqueGift) -> TelegramMediaFile? {
    for attribute in gift.attributes {
        if case let .model(_, file, _, _) = attribute {
            return file
        }
    }
    return nil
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

func walletCollectiblePhoto(_ file: TelegramMediaWebFile, context: any AccountContextProtocol, environment: WalletUIEnvironment, size: CGSize, scale: CGFloat, corners: LoomImageOptions, actualDimensions: Bool, deliver: @escaping LoomImagePipeline.Deliver) -> () -> Void {
    let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: size, scale: scale)
    let fetch = fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: file.resource)).start()
    let disposable = (environment.webFilePhoto(photo: file, scale: scale, useActualDimensions: actualDimensions)
    |> deliverOnMainQueue).start(next: { data in
        deliver(data.execute(arguments, data.data)?.makeImage(), data.data.fullSizeComplete)
    })
    return {
        disposable.dispose()
        fetch.dispose()
    }
}

func walletCollectibleBackdropImage(artwork: WalletCollectibleArtwork, centerY: CGFloat, size: CGSize, scale: CGFloat) -> CGImage? {
    guard let source = artwork.styleSource, size.width > 0, size.height > 0 else { return nil }
    return UniqueGiftBackgroundRenderer.makeImage(
        geometry: .header(size: size, patternCenterY: centerY),
        colors: UniqueGiftColors(center: source.inner, edge: source.outer, pattern: source.pattern).mapped { theme.contentFilter.apply(rgb: $0) },
        glyph: artwork.pattern.flatMap { UniqueGiftGlyph(image: $0)?.mask },
        scale: scale
    )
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
    private var values: [String: WalletCollectibleArtwork] = [:]
    private var promises: [String: Promise<WalletCollectibleArtwork>] = [:]
    private var requested: Set<String> = []
    private var requestedModels: [String: MediaId] = [:]
    private var requestedInsets: [String: Double] = [:]
    private var postboxes: [String: Postbox] = [:]
    private var requestedPatterns: [String: MediaId] = [:]
    private var disposableSets: [String: DisposableSet] = [:]
    private let retention = WalletCollectibleArtworkRetention<String>(imageIdleTimeout: 60.0, entryIdleTimeout: 30.0 * 60.0)
    private var sweepTimer: SwiftSignalKit.Timer?

    func current(_ address: String) -> WalletCollectibleArtwork {
        return values[address] ?? WalletCollectibleArtwork()
    }

    func art(_ address: String, inset: Double) -> CGImage? {
        let value = current(address)
        if value.artInset == inset {
            return value.art
        }
        if let file = value.modelFile.flatMap(walletDecodedMediaFile), let postbox = postboxes[address] {
            loadModel(file, address: address, postbox: postbox, inset: inset)
        }
        return nil
    }


    @available(macOS 10.15, *)
    func artwork(_ collectible: WalletContext.Collectible, context: any AccountContextProtocol, modelFile: Data? = nil) -> Signal<WalletCollectibleArtwork, NoError> {
        assert(Thread.isMainThread)
        let address = collectible.address
        let promise = self.promise(address)
        load(collectible, context: context, modelFile: modelFile)
        return Signal { [weak self] subscriber in
            Queue.mainQueue().async {
                self?.retention.subscribe(address)
            }
            let disposable = promise.get().start(next: { value in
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
            values.removeValue(forKey: address)
            promises.removeValue(forKey: address)
            requested.remove(address)
            postboxes.removeValue(forKey: address)
            disposableSets.removeValue(forKey: address)?.dispose()
        }
        if retention.isEmpty {
            sweepTimer?.invalidate()
            sweepTimer = nil
        }
    }

    private func releaseImages(_ address: String) {
        requestedModels.removeValue(forKey: address)
        requestedInsets.removeValue(forKey: address)
        requestedPatterns.removeValue(forKey: address)
        if var value = values[address], value.art != nil || value.pattern != nil {
            value.art = nil
            value.pattern = nil
            values[address] = value
        }
        if let promise = promises[address] {
            promise.set(.single(current(address)))
        }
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

    private func promise(_ address: String) -> Promise<WalletCollectibleArtwork> {
        if let current = promises[address] {
            return current
        }
        let promise = Promise<WalletCollectibleArtwork>(current(address))
        promises[address] = promise
        return promise
    }

    private func update(_ address: String, _ f: (inout WalletCollectibleArtwork) -> Void) {
        var value = current(address)
        f(&value)
        values[address] = value
        if value.art != nil || value.pattern != nil {
            retention.noteImages(address)
        } else {
            retention.touch(address)
        }
        startSweepTimerIfNeeded()
        promise(address).set(.single(value))
    }

    private func disposables(_ address: String) -> DisposableSet {
        if let current = disposableSets[address] {
            return current
        }
        let set = DisposableSet()
        disposableSets[address] = set
        return set
    }

    @available(macOS 10.15, *)
    private func load(_ collectible: WalletContext.Collectible, context: any AccountContextProtocol, modelFile: Data?) {
        let address = collectible.address
        guard collectible.kind == .gift else {
            return
        }
        let postbox = context.account.postbox
        retention.touch(address)
        startSweepTimerIfNeeded()
        if let modelFile, current(address).modelFile == nil, let file = walletDecodedMediaFile(modelFile) {
            loadModel(file, address: address, postbox: postbox)
        } else if current(address).art == nil, let file = current(address).modelFile.flatMap(walletDecodedMediaFile) {
            loadModel(file, address: address, postbox: postbox)
        }
        guard !requested.contains(address) else {
            if let gift = current(address).gift {
                reloadImagesIfNeeded(gift, address: address, postbox: postbox)
            }
            return
        }
        requested.insert(address)
        if let gift = collectible.nft?.gift {
            apply(gift, address: address, postbox: postbox)
        } else if let slug = collectible.giftSlug {
            let gift = context.engine.payments.getUniqueStarGift(slug: slug)
            |> map(Optional.init)
            |> `catch` { _ -> Signal<StarGift.UniqueGift?, NoError> in
                return .single(nil)
            }
            |> deliverOnMainQueue
            disposables(address).add(gift.start(next: { [weak self] gift in
                guard let self else {
                    return
                }
                guard let gift else {
                    self.requested.remove(address)
                    return
                }
                self.apply(gift, address: address, postbox: postbox)
            }))
        }
    }

    private func apply(_ gift: StarGift.UniqueGift, address: String, postbox: Postbox) {
        var patternFile: TelegramMediaFile?
        for case let .pattern(_, file, _) in gift.attributes {
            patternFile = file
        }
        var styleSource: (inner: Int32, outer: Int32, pattern: Int32, patternFile: Data?)?
        for case let .backdrop(_, _, inner, outer, color, _, _) in gift.attributes {
            styleSource = (inner, outer, color, patternFile.map(walletEncodedMediaFile))
        }
        update(address) {
            $0.gift = gift
            $0.styleSource = styleSource
        }
        let artwork = current(address)
        if artwork.modelFile == nil, let model = walletCollectibleModelFile(gift) {
            loadModel(model, address: address, postbox: postbox)
        } else if artwork.art == nil, let model = artwork.modelFile.flatMap(walletDecodedMediaFile) {
            loadModel(model, address: address, postbox: postbox)
        }
        if let patternFile {
            loadPattern(patternFile, address: address, postbox: postbox)
        }
    }

    private func reloadImagesIfNeeded(_ gift: StarGift.UniqueGift, address: String, postbox: Postbox) {
        let artwork = current(address)
        if artwork.art == nil, let model = artwork.modelFile.flatMap(walletDecodedMediaFile) ?? walletCollectibleModelFile(gift) {
            loadModel(model, address: address, postbox: postbox)
        }
        if artwork.pattern == nil {
            for case let .pattern(_, file, _) in gift.attributes {
                loadPattern(file, address: address, postbox: postbox)
            }
        }
    }

    private func loadModel(_ file: TelegramMediaFile, address: String, postbox: Postbox, inset requested: Double? = nil) {
        postboxes[address] = postbox
        guard let inset = requested ?? current(address).artInset ?? WalletCollectibleArtworks.documentArtInset.value else {
            return
        }
        guard requestedModels[address] != file.fileId || requestedInsets[address] != inset else {
            return
        }
        requestedModels[address] = file.fileId
        requestedInsets[address] = inset
        update(address) { $0.modelFile = walletEncodedMediaFile(file) }
        let side = WalletCollectibleArtworks.artSide
        let box = CGFloat(side) * (1 - CGFloat(inset) * 2)
        disposables(address).add(frame(file, box: box, postbox: postbox).start(next: { [weak self] image in
            guard let canvas = TelegramThemeInk.collectible.bitmap(image, state: ["side": .int(side), "inset": .double(inset)]) else {
                return
            }
            self?.update(address) {
                $0.art = canvas
                $0.artInset = inset
            }
        }))
    }

    private func loadPattern(_ file: TelegramMediaFile, address: String, postbox: Postbox) {
        guard requestedPatterns[address] != file.fileId else {
            return
        }
        requestedPatterns[address] = file.fileId
        let side = WalletCollectibleArtworks.patternSide
        disposables(address).add(frame(file, box: CGFloat(side), postbox: postbox).start(next: { [weak self] image in
            guard let canvas = TelegramThemeInk.collectible.bitmap(image, state: ["side": .int(side)]) else {
                return
            }
            self?.update(address) { $0.pattern = canvas }
        }))
    }

    private func frame(_ file: TelegramMediaFile, box: CGFloat, postbox: Postbox) -> Signal<CGImage, NoError> {
        let size = file.dimensions?.size.aspectFitted(NSMakeSize(box, box)) ?? NSMakeSize(box, box)
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size, scale: 1.0)
        return chatMessageAnimatedSticker(postbox: postbox, file: walletCollectibleFileReference(file), small: false, scale: 1.0, size: size, fetched: true, thumbAtFrame: 0, isVideo: file.isVideoSticker)
        |> deliverOn(queue)
        |> mapToSignal { data -> Signal<CGImage, NoError> in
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
    var style: WalletContext.CardGiftStyle? {
        guard let styleSource else {
            return nil
        }
        return WalletContext.CardGiftStyle(innerColor: styleSource.inner, outerColor: styleSource.outer, patternColor: styleSource.pattern, patternFile: styleSource.patternFile)
    }
}

func walletCollectibleStyleColors(_ artwork: WalletCollectibleArtwork) -> Value {
    guard let source = artwork.styleSource else { return .null }
    return .record(["outer": .int(Int(source.outer)), "inner": .int(Int(source.inner))])
}

func walletContentFilterRecord(_ filter: ContentFilter) -> Value {
    return .record(["saturation": .double(filter.saturation), "tint": filter.tint.map { .int(Int($0)) } ?? .null])
}
