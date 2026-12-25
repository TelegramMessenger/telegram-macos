import Foundation
import FoundationUtils
import TelegramCore
import TelegramMediaResources
import Postbox
import SwiftSignalKit
import TelegramTheme
import LoomCore
import LoomUI
import PlatformServices

public final class LoomMediaImages: LoomImageSource {
    public struct Item {
        public let media: Media
        public let dimensions: CGSize?
        public let placeholder: LoomPixelImage?
        public let usesSharedCache: Bool
        public let signal: (CGFloat) -> Signal<ImageDataTransformation, NoError>
        public let arguments: ((CGSize, CGFloat, LoomImageOptions) -> TransformImageArguments)?
        public let cache: Cache?

        public struct Cache {
            public let cached: (Media, TransformImageArguments, CGFloat) -> TransformImageResult?
            public let store: (TransformImageResult, Media, TransformImageArguments, CGFloat) -> Void
        }

        public init(media: Media, dimensions: CGSize?, placeholder: LoomPixelImage? = nil, usesSharedCache: Bool = true, arguments: ((CGSize, CGFloat, LoomImageOptions) -> TransformImageArguments)? = nil, cache: Cache? = nil, signal: @escaping (CGFloat) -> Signal<ImageDataTransformation, NoError>) {
            self.media = media
            self.dimensions = dimensions
            self.placeholder = placeholder
            self.usesSharedCache = usesSharedCache
            self.arguments = arguments
            self.cache = cache
            self.signal = signal
        }

        public static func localPhoto(id: Int64, data: Data, dimensions: CGSize, placeholder: LoomPixelImage? = nil) -> Item {
            let media = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            return Item(media: media, dimensions: dimensions, placeholder: placeholder, signal: { scale in
                .single(LoomMediaImages.localTransformation(data: data, scale: scale))
            })
        }

        public static func messageThumbnail(account: Account, message: Message, fileName: String? = nil, autoFetchFullSize: Bool = true) -> Item? {
            let media = message.anyMedia
            let representation: TelegramMediaImageRepresentation?
            if let image = media as? TelegramMediaImage {
                representation = firstImageRepresentation(image.representations)
            } else if let file = media as? TelegramMediaFile {
                representation = firstImageRepresentation(file.previewRepresentations)
            } else {
                representation = nil
            }
            let placeholder = extensionImage(fileExtension: LoomMediaImages.fileExtension(fileName ?? (media as? TelegramMediaFile)?.fileName ?? ""))
            guard let representation = representation, let mediaId = media?.id else {
                return Item(media: TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), dimensions: nil, placeholder: placeholder, usesSharedCache: false, signal: { _ in .complete() })
            }
            let image = TelegramMediaImage(imageId: mediaId, representations: [representation], immediateThumbnailData: representation.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
            let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
            return Item(media: image, dimensions: representation.dimensions.size, placeholder: placeholder, signal: { scale in
                chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: true, autoFetchFullSize: autoFetchFullSize)
            })
        }
    }

    private final class Load {
        let key: String
        let size: CGSize
        let scale: CGFloat
        let options: LoomImageOptions
        let update: (LoomPixelImage?, Bool) -> Void
        let disposable = MetaDisposable()
        var generation = 0
        var shown = false
        var full = false

        init(key: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) {
            self.key = key
            self.size = size
            self.scale = scale
            self.options = options
            self.update = update
        }

        deinit {
            disposable.dispose()
        }
    }

    public static let prefix = loomMediaImagePrefix
    private let fallback: LoomImageSource?
    private let itemForKey: ((String) -> Item?)?
    private var items: [String: Item] = [:]
    private var loads: [String: [ObjectIdentifier: Load]] = [:]

    public init(fallback: LoomImageSource? = nil, itemForKey: ((String) -> Item?)? = nil) {
        self.fallback = fallback
        self.itemForKey = itemForKey
    }

    private static let attached = NSMapTable<AnyObject, LoomMediaImages>.weakToStrongObjects()

    public static func attached(to owner: AnyObject, current: LoomImageSource?, install: (LoomImageSource) -> Void) -> LoomMediaImages {
        if let images = attached.object(forKey: owner) { return images }
        let images = LoomMediaImages(fallback: current)
        attached.setObject(images, forKey: owner)
        install(images)
        return images
    }

    public static func name(_ key: String) -> String {
        prefix + key
    }

    public static func key(_ id: MessageId) -> String {
        "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)"
    }

    public func update(_ items: [String: Item]) {
        for (key, item) in items {
            let previous = self.items[key]
            self.items[key] = item
            if let previous = previous, previous.media.isEqual(to: item.media), previous.usesSharedCache == item.usesSharedCache, previous.placeholder === item.placeholder { continue }
            if let live = loads[key] {
                for load in live.values { start(load) }
            }
        }
    }

    public func remove(_ keys: [String]) {
        for key in keys { items[key] = nil }
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(LoomMediaImages.prefix) || fallback?.handles(name) == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(LoomMediaImages.prefix) || fallback?.appliesTransforms(name) == true
    }

    public func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        !name.hasPrefix(LoomMediaImages.prefix) && fallback?.drawsRowThumbInWindowSpace(name) == true
    }

    public func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        guard !name.hasPrefix(LoomMediaImages.prefix) else { return nil }
        return fallback?.imageSize(name, scale: scale)
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(LoomMediaImages.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        return loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(LoomMediaImages.prefix) else {
            guard let fallback = fallback else { return nil }
            return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
        }
        let key = String(name.dropFirst(LoomMediaImages.prefix.count))
        let load = Load(key: key, size: size, scale: scale, options: options, update: update)
        let id = ObjectIdentifier(load)
        loads[key, default: [:]][id] = load
        start(load)
        return LoomImageRequest { [weak self, weak load] in
            guard let load = load else { return }
            load.generation += 1
            load.disposable.dispose()
            self?.loads[load.key]?[id] = nil
            if self?.loads[load.key]?.isEmpty == true { self?.loads[load.key] = nil }
        }
    }

    public static func arguments(dimensions: CGSize?, size: CGSize, scale: CGFloat, options: LoomImageOptions) -> TransformImageArguments {
        let corners = LoomImageOptions(topLeft: options.topLeft, topRight: options.topRight, bottomLeft: options.bottomLeft, bottomRight: options.bottomRight)
        let imageSize: CGSize
        let resizeMode: TransformImageResizeMode
        if let dimensions = dimensions, dimensions.width > 0, dimensions.height > 0 {
            switch options.contentMode {
            case "fit", "aspect", "aspectFit":
                imageSize = dimensions.aspectFitted(size)
                resizeMode = .fill(.clear)
            case "stretch", "resize":
                imageSize = size
                resizeMode = .none
            default:
                imageSize = dimensions.aspectFilled(size)
                resizeMode = .none
            }
        } else {
            imageSize = size
            resizeMode = .none
        }
        return TransformImageArguments(corners: corners, imageSize: imageSize, boundingSize: size, resizeMode: resizeMode, scale: scale)
    }

    private func start(_ load: Load) {
        let wasShown = load.shown
        load.generation += 1
        load.full = false
        let generation = load.generation
        guard let item = items[load.key] ?? itemForKey?(load.key) else {
            load.shown = false
            load.disposable.set(nil)
            load.update(nil, false)
            return
        }
        let arguments = item.arguments?(load.size, load.scale, load.options) ?? LoomMediaImages.arguments(dimensions: item.dimensions, size: load.size, scale: load.scale, options: load.options)
        let media = item.media
        let usesSharedCache = item.usesSharedCache && item.cache == nil
        let cache = item.cache
        var cached = cache?.cached(media, arguments, load.scale)
        if usesSharedCache {
            _ = cachedMedia(media: media, arguments: arguments, scale: load.scale).start(next: { cached = $0 })
        }
        var placeholderDelivered = false
        if let result = cached, let image = result.image {
            load.update(image, false)
            load.shown = true
            load.full = result.highQuality
        } else if !wasShown {
            load.update(item.placeholder, false)
            placeholderDelivered = true
        }
        if load.full {
            load.disposable.set(nil)
            return
        }
        let scale = load.scale
        let emitted = Atomic<Bool>(value: false)
        let signal = item.signal(scale) |> mapToSignal { data -> Signal<TransformImageResult, NoError> in
            Signal { subscriber in
                let request = data.render(arguments) { result in
                    if let result { subscriber.putNext(result) }
                    subscriber.putCompletion()
                }
                return ActionDisposable { request.cancel() }
            }
        }
        load.disposable.set(signal.start(next: { [weak load] result in
            guard let image = result.image else { return }
            _ = emitted.swap(true)
            Queue.mainQueue().async { [weak load] in
                guard let load = load, load.generation == generation else { return }
                let animated = load.shown
                load.shown = true
                load.update(image, animated)
                if let cache {
                    cache.store(result, media, arguments, scale)
                } else if usesSharedCache {
                    cacheMedia(result, media: media, arguments: arguments, scale: scale)
                }
            }
        }, completed: { [weak load] in
            guard !emitted.with({ $0 }), !placeholderDelivered else { return }
            Queue.mainQueue().async { [weak load] in
                guard let load = load, load.generation == generation else { return }
                load.shown = item.placeholder != nil
                load.update(item.placeholder, false)
            }
        }))
    }

    public static func localTransformation(data: Data, scale: CGFloat) -> ImageDataTransformation {
        ImageDataTransformation(data: ImageRenderData(nil, data, true), execute: { arguments, data in
            drawChatWebpageSnippetPhoto(arguments: arguments, data: data, scale: scale, applyOrientation: false)
        })
    }

    public static func fileExtension(_ fileName: String) -> String {
        var value = "file"
        if let range = fileName.range(of: ".", options: [.backwards]) {
            value = fileName[range.upperBound...].lowercased()
        }
        return value.utf16.count > 5 ? "file" : value
    }
}

private let extensionImageCache = Atomic<[String: LoomPixelImage]>(value: [:])

public func extensionImage(fileExtension: String) -> LoomPixelImage? {
    let scale = System.backingScale
    if let cached = extensionImageCache.with({ $0[fileExtension] }), cached.width == Int(42 * scale) { return cached }
    let state: [String: Value] = ["title": .string(fileExtension), "pixel": .double(1 / scale)]
    guard let image = TelegramThemeInk.fileExtension.renderIfPossible(state: state, theme: .light, { $0.renderedImage(scale: scale, colorSpace: deviceColorSpace) }) else { return nil }
    _ = extensionImageCache.modify { cache in
        var cache = cache[fileExtension] == nil && cache.count >= 64 ? [:] : cache
        cache[fileExtension] = image
        return cache
    }
    return image
}
