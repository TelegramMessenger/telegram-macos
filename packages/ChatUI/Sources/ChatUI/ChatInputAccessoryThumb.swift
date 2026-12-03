import ChatHistoryModel
import Cocoa
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

struct ChatInputAccessoryThumbSpec {
    enum Kind {
        case reply
        case edit
    }

    let kind: Kind
    let message: Message
    let media: Media
    let dimensions: CGSize
    let round: Bool
    let name: String

    static let prefix = "chatAccessory:thumb:"
    static let size = NSMakeSize(30, 30)
    static let leftInset: CGFloat = 8
    static let topInset: CGFloat = 4

    static func make(_ model: ChatAccessoryModel) -> ChatInputAccessoryThumbSpec? {
        guard let media = model.updatedMedia else { return nil }
        let kind: Kind
        let message: Message
        if let reply = model as? ReplyModel, type(of: model) == ReplyModel.self {
            guard let replyMessage = reply.replyMessage else { return nil }
            kind = .reply
            message = replyMessage
        } else if let edit = model as? EditMessageModel, type(of: model) == EditMessageModel.self {
            kind = .edit
            message = edit.state.message
        } else {
            return nil
        }
        var dimensions: CGSize?
        var round = false
        if let image = media as? TelegramMediaImage {
            dimensions = largestRepresentationForPhoto(image)?.dimensions.size
        } else if let file = media as? TelegramMediaFile {
            switch kind {
            case .reply:
                if let size = file.dimensions?.size {
                    dimensions = size
                } else if let representation = largestImageRepresentation(file.previewRepresentations) {
                    dimensions = representation.dimensions.size
                } else if file.isAnimatedSticker {
                    dimensions = NSMakeSize(30, 30)
                }
            case .edit:
                guard file.isVideo else { return nil }
                if let size = file.dimensions?.size {
                    dimensions = size
                } else if let representation = largestImageRepresentation(file.previewRepresentations), !file.isStaticSticker {
                    dimensions = representation.dimensions.size
                }
            }
            round = file.isInstantVideo
        }
        guard let dimensions else { return nil }
        let mediaKey = media.id.map { "\($0.namespace):\($0.id)" } ?? "\(UInt(bitPattern: ObjectIdentifier(media).hashValue))"
        let spoiler = kind == .reply && message.isMediaSpoilered ? "s" : "p"
        let name = prefix + "\(kind == .reply ? "r" : "e"):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id):\(mediaKey):\(spoiler)"
        return ChatInputAccessoryThumbSpec(kind: kind, message: message, media: media, dimensions: dimensions, round: round, name: name)
    }

    var frame: NSRect {
        NSRect(origin: NSMakePoint(10 + ChatInputAccessoryThumbSpec.leftInset, ChatInputAccessoryThumbSpec.topInset), size: ChatInputAccessoryThumbSpec.size)
    }
}

enum ChatInputAccessoryThumbPipeline {
    static func make(_ spec: ChatInputAccessoryThumbSpec, account: Account, scale: CGFloat) -> (signal: Signal<ImageDataTransformation, NoError>, arguments: TransformImageArguments, fetch: Signal<Never, NoError>?)? {
        let media = spec.media
        let message = spec.message
        let bounding = ChatInputAccessoryThumbSpec.size
        let reference = MessageReference(message)
        var signal: Signal<ImageDataTransformation, NoError>?
        var fetch: Signal<Never, NoError>?
        let arguments: TransformImageArguments
        switch spec.kind {
        case .reply:
            arguments = TransformImageArguments(corners: ImageCorners(radius: spec.round ? bounding.width / 2.0 : 2.0), imageSize: spec.dimensions.aspectFilled(bounding), boundingSize: bounding, intrinsicInsets: NSEdgeInsets(), scale: scale)
            if let image = media as? TelegramMediaImage {
                if message.isMediaSpoilered {
                    signal = chatSecretPhoto(account: account, imageReference: ImageMediaReference.message(message: reference, media: image), scale: scale)
                } else {
                    signal = chatMessagePhotoThumbnail(account: account, imageReference: ImageMediaReference.message(message: reference, media: image), scale: scale, synchronousLoad: false)
                }
                fetch = chatMessagePhotoInteractiveFetched(account: account, imageReference: ImageMediaReference.message(message: reference, media: image)) |> ignoreValues
            } else if let file = media as? TelegramMediaFile {
                if file.isVideo {
                    if message.isMediaSpoilered {
                        signal = chatSecretMessageVideo(account: account, fileReference: FileMediaReference.message(message: reference, media: file), scale: scale)
                    } else {
                        signal = chatMessageVideoThumbnail(account: account, fileReference: FileMediaReference.message(message: reference, media: file), scale: scale, synchronousLoad: false)
                    }
                } else if file.isAnimatedSticker {
                    signal = chatMessageAnimatedSticker(postbox: account.postbox, file: FileMediaReference.message(message: reference, media: file), small: true, scale: scale, size: spec.dimensions.aspectFitted(bounding), fetched: true, isVideo: file.isVideoSticker)
                } else if file.isSticker {
                    signal = chatMessageSticker(postbox: account.postbox, file: FileMediaReference.message(message: reference, media: file), small: true, scale: scale, fetched: true)
                } else if let representation = firstImageRepresentation(file.previewRepresentations) {
                    let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                    if message.isMediaSpoilered {
                        signal = chatSecretPhoto(account: account, imageReference: ImageMediaReference.message(message: reference, media: image), scale: scale)
                    } else {
                        signal = chatWebpageSnippetPhoto(account: account, imageReference: ImageMediaReference.message(message: reference, media: image), scale: scale, small: true, synchronousLoad: true)
                    }
                }
            }
        case .edit:
            arguments = TransformImageArguments(corners: ImageCorners(radius: 2.0), imageSize: spec.dimensions.aspectFilled(bounding), boundingSize: bounding, intrinsicInsets: NSEdgeInsets(), scale: scale)
            if let image = media as? TelegramMediaImage {
                signal = chatMessagePhotoThumbnail(account: account, imageReference: ImageMediaReference.message(message: reference, media: image), scale: scale)
                if !image.isLocalResource {
                    fetch = chatMessagePhotoInteractiveFetched(account: account, imageReference: ImageMediaReference.message(message: reference, media: image)) |> ignoreValues
                }
            } else if let file = media as? TelegramMediaFile, file.isVideo {
                signal = chatMessageVideoThumbnail(account: account, fileReference: FileMediaReference.message(message: reference, media: file), scale: scale)
            }
        }
        guard let signal else { return nil }
        return (signal, arguments, fetch)
    }
}

final class ChatInputAccessoryThumbs {
    private(set) var spec: ChatInputAccessoryThumbSpec?
    weak var context: (any AccountContextProtocol)?
    private let fetchDisposable = MetaDisposable()
    private static let queue = Queue(name: "org.telegram.chat.accessory.thumb", qos: .userInitiated)

    deinit {
        fetchDisposable.dispose()
    }

    func prepare(_ spec: ChatInputAccessoryThumbSpec?) {
        guard spec?.name != self.spec?.name else { return }
        self.spec = spec
        fetchDisposable.set(nil)
    }

    func control(_ element: Element) -> LoomNativeControl? {
        nil
    }

    func load(_ name: String, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let spec, spec.name == name, let context,
              let pipeline = ChatInputAccessoryThumbPipeline.make(spec, account: context.account, scale: scale) else {
            update(nil, true)
            return nil
        }
        if let fetch = pipeline.fetch {
            fetchDisposable.set(fetch.start())
        }
        let arguments = pipeline.arguments
        let queue = Self.queue
        let disposable = (pipeline.signal |> deliverOn(queue)).start(next: { data in
            let render = {
                let image = data.execute(arguments, data.data)?.generateImage()
                let complete = data.data.fullSizeComplete
                guard image != nil || complete else { return }
                DispatchQueue.main.async { update(image, complete) }
            }
            if let prepare = data.prepare {
                prepare(arguments, data.data) { queue.async(render) }
            } else {
                render()
            }
        })
        return LoomImageRequest(cancel: { disposable.dispose() })
    }
}
