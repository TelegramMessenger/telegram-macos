import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramUtils
import LoomUI

public enum LoomMessageImages {
    public struct Source {
        public let signal: Signal<ImageDataTransformation, NoError>
        public let dimensions: CGSize
        public let fitsBox: Bool

        public init(signal: Signal<ImageDataTransformation, NoError>, dimensions: CGSize, fitsBox: Bool = false) {
            self.signal = signal
            self.dimensions = dimensions
            self.fitsBox = fitsBox
        }

        func bakedArguments(_ size: CGSize, scale: CGFloat, options: LoomImageOptions) -> TransformImageArguments? {
            guard options.blur == 0 else { return nil }
            let corners = ImageCorners(topLeft: .Corner(options.topLeft), topRight: .Corner(options.topRight), bottomLeft: .Corner(options.bottomLeft), bottomRight: .Corner(options.bottomRight))
            if fitsBox {
                let dimensions = self.dimensions.width > 0 && self.dimensions.height > 0 ? self.dimensions : size
                return TransformImageArguments(corners: corners, imageSize: dimensions.aspectFitted(size), boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
            }
            switch options.contentMode {
            case "fill", "aspectFill", "fit", "aspect", "aspectFit", "stretch", "resize":
                return LoomMediaImages.arguments(dimensions: dimensions, size: size, scale: scale, options: options)
            default:
                return nil
            }
        }

        func arguments(_ size: CGSize, scale: CGFloat) -> TransformImageArguments {
            let dimensions = self.dimensions.width > 0 && self.dimensions.height > 0 ? self.dimensions : size
            if fitsBox {
                return TransformImageArguments(corners: ImageCorners(), imageSize: dimensions.aspectFitted(size), boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
            }
            let covering = dimensions.aspectFilled(size)
            let drawn = CGSize(width: max(size.width, covering.width.rounded(.up)), height: max(size.height, covering.height.rounded(.up)))
            return TransformImageArguments(corners: ImageCorners(), imageSize: drawn, boundingSize: drawn, intrinsicInsets: NSEdgeInsets(), scale: scale)
        }
    }

    public static let photoPrefix = "photo:"
    public static let filePrefix = "file:"
    public static let emojiPrefix = "emoji:"

    public static func name(photo id: MessageId) -> String { photoPrefix + key(id) }
    public static func name(file id: MessageId) -> String { filePrefix + key(id) }
    public static func name(emoji fileId: Int64) -> String { emojiPrefix + String(fileId) }

    private static func key(_ id: MessageId) -> String {
        "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)"
    }

    public static func messageId(_ name: String, prefix: String) -> MessageId? {
        guard name.hasPrefix(prefix) else { return nil }
        let parts = name.dropFirst(prefix.count).split(separator: "_")
        guard parts.count == 3, let peer = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else { return nil }
        return MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
    }

    private static let queues: [Queue] = (0 ..< 3).map { Queue(name: "org.telegram.loom.media.\($0)", qos: .userInitiated) }
    private static let nextQueue = Atomic<Int>(value: 0)

    public static func register(_ pipeline: LoomImagePipeline, prefix: String, resolve: @escaping (_ name: String, _ scale: CGFloat) -> Signal<Source?, NoError>) {
        pipeline.register(prefix, baking: { name, size, scale, options, deliver in
            let queue = queues[nextQueue.modify { ($0 + 1) % queues.count }]
            let renders = resolve(name, scale) |> mapToSignal { source -> Signal<(ImageDataTransformation, TransformImageArguments, Bool), NoError> in
                guard let source = source else { return .single((ImageDataTransformation(data: ImageRenderData(nil, nil, true)), TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets()), true)) }
                let baked = source.bakedArguments(size, scale: scale, options: options)
                let arguments = baked ?? source.arguments(size, scale: scale)
                return source.signal |> map { ($0, arguments, baked != nil) }
            } |> deliverOn(queue)
            let disposable = renders.start(next: { data, arguments, baked in
                let final = data.data.fullSizeComplete
                let empty = data.data.thumbnailData == nil && data.data.fullSizeData == nil
                let render = {
                    let drawn = empty ? nil : data.execute(arguments, data.data)?.generateImage()
                    let image = baked ? drawn : drawn.flatMap { LoomImageTransform.apply($0, size: size, scale: scale, options: options) }
                    if image != nil || final { deliver(image, final) }
                }
                if let prepare = data.prepare, !empty {
                    prepare(arguments, data.data) { queue.async(render) }
                } else {
                    render()
                }
            })
            return { disposable.dispose() }
        })
    }

    public static func photo(postbox: Postbox, reference: ImageMediaReference, scale: CGFloat) -> Source {
        let image = reference.media
        let dimensions = largestImageRepresentation(image.representations)?.dimensions.size ?? .zero
        let datas = chatMessagePhotoDatas(postbox: postbox, imageReference: reference, autoFetchFullSize: true)
        let signal = datas |> map { data in
            ImageDataTransformation(data: data, reloadable: true, prepare: { arguments, data, completion in
                prefetchMediaImages(data, fittedSize: arguments.imageSize.aspectFilled(arguments.boundingSize), scale: scale, includeThumbnail: prefetchNeedsThumbnail(data, arguments), completion: completion)
            }, execute: { arguments, data in
                drawChatMessagePhoto(arguments: arguments, data: data, scale: scale)
            })
        }
        return Source(signal: signal, dimensions: dimensions)
    }

    public static func file(account: Account, reference: FileMediaReference, scale: CGFloat) -> Source {
        let file = reference.media
        let dimensions = file.dimensions?.size ?? largestImageRepresentation(file.previewRepresentations)?.dimensions.size ?? .zero
        if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
            return sticker(postbox: account.postbox, reference: reference, scale: scale, fits: true)
        }
        if file.isVideo || file.isAnimated {
            return Source(signal: chatMessageVideo(account: account, fileReference: reference, scale: scale), dimensions: dimensions)
        }
        return Source(signal: chatMessageImageFile(account: account, fileReference: reference, scale: scale), dimensions: dimensions)
    }

    public static func emoji(postbox: Postbox, file: TelegramMediaFile, scale: CGFloat) -> Source {
        let reference: FileMediaReference
        if let pack = file.stickerReference ?? file.emojiReference {
            reference = .stickerPack(stickerPack: pack, media: file)
        } else {
            reference = .standalone(media: file)
        }
        return sticker(postbox: postbox, reference: reference, scale: scale, fits: true)
    }

    public static func staticSticker(postbox: Postbox, reference: FileMediaReference, scale: CGFloat) -> Source {
        let file = reference.media
        let raw = file.dimensions?.size
        let dimensions = (raw.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }) ?? NSMakeSize(512, 512)
        let signal = chatMessageSticker(postbox: postbox, file: reference, small: false, scale: scale, fetched: true)
        return Source(signal: signal, dimensions: dimensions, fitsBox: true)
    }

    private static func sticker(postbox: Postbox, reference: FileMediaReference, scale: CGFloat, fits: Bool) -> Source {
        let file = reference.media
        let raw = file.dimensions?.size
        let dimensions = (raw.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }) ?? NSMakeSize(512, 512)
        let signal: Signal<ImageDataTransformation, NoError>
        if file.mimeType == "image/webp" || (!file.isAnimatedSticker && !file.isVideoSticker && !file.isWebm && file.mimeType != "application/x-tgsticker" && file.mimeType != "video/webm" && file.fileName != "webm-preview") {
            signal = chatMessageSticker(postbox: postbox, file: reference, small: false, scale: scale, fetched: true)
        } else {
            signal = chatMessageAnimatedSticker(postbox: postbox, file: reference, small: false, scale: scale, size: dimensions.aspectFitted(NSMakeSize(64, 64)), fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
        }
        return Source(signal: signal, dimensions: dimensions, fitsBox: fits)
    }

    private static func message(_ postbox: Postbox, _ name: String, prefix: String) -> Signal<Message?, NoError> {
        guard let id = messageId(name, prefix: prefix) else { return .single(nil) }
        return postbox.transaction { $0.getMessage(id) }
    }

    public static func pipeline(account: Account, emoji: @escaping (Int64) -> Signal<TelegramMediaFile?, NoError>) -> LoomImagePipeline {
        let pipeline = LoomImagePipeline()
        register(pipeline, prefix: photoPrefix) { [weak account] name, scale in
            guard let account = account else { return .single(nil) }
            return message(account.postbox, name, prefix: photoPrefix) |> map { message in
                guard let message = message else { return nil }
                for media in message.media {
                    if let image = media as? TelegramMediaImage {
                        return photo(postbox: account.postbox, reference: .message(message: MessageReference(message), media: image), scale: scale)
                    }
                    if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, let image = content.image {
                        return photo(postbox: account.postbox, reference: .message(message: MessageReference(message), media: image), scale: scale)
                    }
                }
                return nil
            }
        }
        register(pipeline, prefix: filePrefix) { [weak account] name, scale in
            guard let account = account else { return .single(nil) }
            return message(account.postbox, name, prefix: filePrefix) |> map { message in
                guard let message = message else { return nil }
                for media in message.media {
                    if let file = media as? TelegramMediaFile {
                        return LoomMessageImages.file(account: account, reference: .message(message: MessageReference(message), media: file), scale: scale)
                    }
                    if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, let file = content.file {
                        return LoomMessageImages.file(account: account, reference: .message(message: MessageReference(message), media: file), scale: scale)
                    }
                }
                return nil
            }
        }
        register(pipeline, prefix: emojiPrefix) { [weak account] name, scale in
            guard let account = account, let fileId = Int64(name.dropFirst(emojiPrefix.count)) else { return .single(nil) }
            return emoji(fileId) |> filter { $0 != nil } |> take(1) |> map { file in
                file.map { LoomMessageImages.emoji(postbox: account.postbox, file: $0, scale: scale) }
            }
        }
        return pipeline
    }
}
