import ImageDecodeXPC
import Foundation
import FoundationUtils
import LoomCore
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramMediaResources
import TelegramUtils

public func transformOutgoingMessageMedia(postbox: Postbox, network _: Network, reference: AnyMediaReference, opportunistic: Bool) -> Signal<AnyMediaReference?, NoError> {
    guard let file = reference.media as? TelegramMediaFile else { return .single(nil) }
    let mediaBox = postbox.mediaBox
    let resource = Signal<MediaResourceData, NoError> { subscriber in
        let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: MediaResourceUserContentType(file: file), reference: reference.resourceReference(file.resource), statsCategory: .file).start()
        let data = mediaBox.resourceData(file.resource, option: .complete(waitUntilFetchStatus: true)).start(next: subscriber.putNext)
        return ActionDisposable {
            fetch.dispose()
            data.dispose()
        }
    }
    let queue = Queue(queue: ImageDecodeClient.synchronousQueue)
    return resource |> filter { opportunistic || $0.complete } |> take(1) |> deliverOn(queue) |> mapToSignal { data -> Signal<AnyMediaReference?, NoError> in
        guard data.complete else { return .single(nil) }
        let local = file.resource as? LocalFileReferenceMediaResource
        let path = local?.localFilePath ?? data.storagePath
        let updated = file.withUpdatedSize(local.map { $0.size ?? 0 } ?? Int64(data.size))
        let thumbnail: Signal<LoomPixelImage?, NoError>
        if file.mimeType.hasPrefix("image/") {
            thumbnail = .single(MediaBoxContent.read(path: path).flatMap { isolatedCGImage(data: $0, maxPixelSize: 320) })
        } else if file.mimeType.hasPrefix("video/") {
            thumbnail = isolatedMediaThumbnail(path: path, maximumSize: CGSize(width: 320, height: 320), webm: file.mimeType == "video/webm") |> deliverOn(queue)
        } else {
            return .single(.standalone(media: updated))
        }
        return thumbnail |> map { image in
            guard let image, let jpeg = compressImageToJPEG(image, quality: 0.2) else { return .standalone(media: updated) }
            let preview = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: false)
            mediaBox.storeResourceData(preview.id, data: jpeg)
            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(image.size), resource: preview, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            return .standalone(media: updated.withUpdatedPreviewRepresentations([representation]))
        }
    }
}
