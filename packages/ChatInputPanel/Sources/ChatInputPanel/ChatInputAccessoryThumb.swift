import LoomCore
import ChatHistoryModel
import Foundation
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramUtils
import FoundationUtils

final class ChatInputAccessoryThumbs {
    private static let queue = Queue(name: "org.telegram.chat.accessory.thumb", qos: .userInitiated)
    private let fetch = MetaDisposable()
    private weak var model: ChatAccessoryModel?
    private(set) var name = ""

    deinit { fetch.dispose() }

    static func key(_ model: ChatAccessoryModel) -> String? {
        guard let media = model.updatedMedia else { return nil }
        let reply = model as? ReplyModel
        guard let message = reply?.replyMessage ?? (model as? ChatInputAccessoryPreview)?.edit else { return nil }
        if let file = media as? TelegramMediaFile {
            guard reply != nil || file.isVideo else { return nil }
            let hasPreview = !file.previewRepresentations.isEmpty && (reply != nil || !file.isStaticSticker)
            guard file.dimensions != nil || hasPreview || (reply != nil && file.isAnimatedSticker) else { return nil }
        } else if let image = media as? TelegramMediaImage {
            guard largestRepresentationForPhoto(image) != nil else { return nil }
        } else { return nil }
        let id = media.id.map { "\($0.namespace):\($0.id)" } ?? "\(UInt(bitPattern: ObjectIdentifier(media).hashValue))"
        let spoiler = model.context.coversMedia(of: message) ? "s" : "p"
        return "chatAccessory:thumb:\(reply != nil ? "r" : "e"):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id):\(id):\(spoiler)"
    }

    func prepare(_ model: ChatAccessoryModel?, key: String?) {
        self.model = model
        let next = model == nil ? "" : key ?? ""
        if name != next { fetch.set(nil) }
        name = next
    }

    func load(_ name: String, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard self.name == name, let model, Self.key(model) == name else { update(nil, true); return nil }
        let signal: Signal<ImageDataTransformation, NoError>
        let arguments: TransformImageArguments
        if let thumbnail = (model as? ReplyModel)?.thumbnail(scale: scale) {
            signal = thumbnail.signal
            fetch.set(thumbnail.fetch?())
            let layout = thumbnail.arguments
            arguments = TransformImageArguments(corners: layout.corners, imageSize: layout.imageSize, boundingSize: layout.boundingSize, scale: scale)
        } else if let edit = (model as? ChatInputAccessoryPreview)?.edit, let media = model.updatedMedia {
            let account = model.context.account, reference = MessageReference(edit)
            let size = NSMakeSize(30, 30)
            let dimensions: CGSize?, isCovered = model.context.coversMedia(of: edit)
            if let image = media as? TelegramMediaImage {
                let ref = ImageMediaReference.message(message: reference, media: image)
                dimensions = largestRepresentationForPhoto(image)?.dimensions.size
                signal = isCovered ? chatSecretPhoto(account: account, imageReference: ref, scale: scale) : chatMessagePhotoThumbnail(account: account, imageReference: ref, scale: scale)
                if !image.isLocalResource { fetch.set(chatMessagePhotoInteractiveFetched(account: account, imageReference: ref).start()) }
            } else if let file = media as? TelegramMediaFile, file.isVideo {
                dimensions = file.dimensions?.size ?? (file.isStaticSticker ? nil : largestImageRepresentation(file.previewRepresentations)?.dimensions.size)
                signal = isCovered ? chatSecretMessageVideo(account: account, fileReference: .message(message: reference, media: file), scale: scale) : chatMessageVideoThumbnail(account: account, fileReference: .message(message: reference, media: file), scale: scale)
            } else { update(nil, true); return nil }
            guard let dimensions else { update(nil, true); return nil }
            arguments = TransformImageArguments(corners: LoomImageOptions(radius: 2), imageSize: dimensions.aspectFilled(size), boundingSize: size, scale: scale)
        } else { update(nil, true); return nil }
        let queue = Self.queue
        let disposable = (signal |> deliverOn(queue)).start(next: { data in
            let render = {
                let image = data.execute(arguments, data.data)?.makeImage()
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
