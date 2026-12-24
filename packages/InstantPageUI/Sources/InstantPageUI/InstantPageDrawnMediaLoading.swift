import Foundation
import InstantPageDocument
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaImages
import TelegramMedia
import TelegramContext

extension InstantPageDrawnMedia {
    private var usesSnippet: Bool {
        role == .cover || role == .map
    }

    private var imageReference: ImageMediaReference? {
        image.map { ImageMediaReference.webPage(webPage: WebpageReference(webpage), media: $0) }
    }

    private var fileReference: FileMediaReference? {
        file.map { FileMediaReference.webPage(webPage: WebpageReference(webpage), media: $0) }
    }

    func item(account: Account) -> LoomMediaImages.Item {
        if let file, let reference = fileReference {
            let rendersImage = file.mimeType.hasPrefix("image/") && !file.mimeType.hasSuffix("gif")
            return LoomMediaImages.Item(media: file, dimensions: file.dimensions?.size, usesSharedCache: !rendersImage, signal: { scale in
                rendersImage
                    ? instantPageImageFile(account: account, fileReference: reference, scale: scale)
                    : chatMessageVideo(account: account, fileReference: reference, scale: scale)
            })
        }
        guard let image, let reference = imageReference else {
            return LoomMediaImages.Item(media: media, dimensions: nil, signal: { _ in .complete() })
        }
        let dimensions = largestImageRepresentation(image.representations)?.dimensions.size
        if usesSnippet {
            return LoomMediaImages.Item(media: image, dimensions: dimensions, usesSharedCache: role != .map, signal: { scale in
                chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: false)
            })
        }
        return LoomMediaImages.Item(media: image, dimensions: dimensions, signal: { scale in
            chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: role == .thumbnail)
        })
    }

    func startFetch(context: any AccountContextProtocol) -> Disposable {
        if let reference = fileReference {
            return freeMediaFileInteractiveFetched(context: context, fileReference: reference).start()
        }
        guard let reference = imageReference else { return EmptyDisposable }
        return chatMessagePhotoInteractiveFetched(account: context.account, imageReference: reference).start()
    }

    func cancelFetch(context: any AccountContextProtocol) {
        if let file {
            cancelFreeMediaFileInteractiveFetch(context: context, resource: file.resource)
        } else if let image {
            chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: image)
        }
    }
}
