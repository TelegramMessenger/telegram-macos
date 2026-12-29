import ImageDecodeXPC
import Foundation
import FoundationUtils
import TelegramCore
import SwiftSignalKit
import LoomCore
import TelegramMediaResources
import TelegramUtils

func transformOutgoingMessageMedia(engine: TelegramEngine, reference: AnyMediaReference, opportunistic: Bool) -> Signal<AnyMediaReference?, NoError> {
    guard let file = reference.media as? TelegramMediaFile else { return .single(nil) }
    let resource = engine.resources.data(resource: EngineMediaResource(file.resource), waitUntilFetchStatus: true)
        |> whileFetching(engine.resources.fetch(reference: reference.resourceReference(file.resource), userLocation: .other, userContentType: MediaResourceUserContentType(file: file), statsCategory: .file))
    let queue = Queue(queue: ImageDecodeClient.synchronousQueue)
    return resource |> filter { opportunistic || $0.isComplete } |> take(1) |> deliverOn(queue) |> mapToSignal { data -> Signal<AnyMediaReference?, NoError> in
        guard data.isComplete else { return .single(nil) }
        if !opportunistic { (file.resource as? LocalFileVideoMediaResource)?.removeFile { engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id($0.id)) != nil } }
        let local = file.resource as? LocalFileReferenceMediaResource
        let path = local?.localFilePath ?? data.storagePath
        let updated = file.withUpdatedSize(local.map { $0.size ?? 0 } ?? data.availableSize)
        let thumbnail: Signal<LoomPixelImage?, NoError>
        if file.mimeType.hasPrefix("image/") {
            thumbnail = .single(EngineMediaBoxContent.read(path: path).flatMap { isolatedCGImage(data: $0, maxPixelSize: 320) })
        } else if file.mimeType.hasPrefix("video/") {
            thumbnail = isolatedMediaThumbnail(path: path, maximumSize: CGSize(width: 320, height: 320), webm: file.mimeType == "video/webm") |> deliverOn(queue)
        } else {
            return .single(.standalone(media: updated))
        }
        return thumbnail |> map { image in
            guard let image, let jpeg = compressImageToJPEG(image, quality: 0.2) else { return .standalone(media: updated) }
            let preview = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: false)
            engine.resources.storeResourceData(id: EngineMediaResource.Id(preview.id), data: jpeg)
            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(image.size), resource: preview, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            return .standalone(media: updated.withUpdatedPreviewRepresentations([representation]))
        }
    }
}
