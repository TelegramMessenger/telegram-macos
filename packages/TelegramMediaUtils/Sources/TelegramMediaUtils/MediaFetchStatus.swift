import ImageDecodeXPC
import DocumentXPC
import Cocoa
import SwiftSignalKit
import TelegramCore
import FastBlur
import Postbox
import TGUIKit
import AVFoundation
import Accelerate
import ColorPalette
import ThemeSettings
import RangeSet
import ImageIO
import FoundationUtils
import TelegramMediaResources
import Localization
import TelegramUtils
import TelegramContext
import TelegramTheme

let progressiveRangeMap: [(Int, [Int])] = [
    (100, [0]),
    (400, [1]),
    (400, [3]),
    (600, [4]),
    (Int(Int32.max), [2, 3, 4])
]

public func chatMessageFileStatus(context: any AccountContextProtocol, message: Message, file: TelegramMediaFile, approximateSynchronousValue: Bool = false, useVideoThumb: Bool = false) -> Signal<MediaResourceStatus, NoError> {
    if let _ = file.resource as? LocalFileReferenceMediaResource {
        return .single(.Local)
    }
    
    if useVideoThumb, let videoThumb = file.videoThumbnails.first {
        return combineLatest(MediaRenderHooks.shared.fetchStatus(context, .file, message.id, file.resource), MediaRenderHooks.shared.fetchStatus(context, .file, message.id, videoThumb.resource)) |> map { file, thumb in
            switch thumb {
            case .Local, .Fetching, .Paused:
                return thumb
            default:
                return file
            }
        }
    }
    return MediaRenderHooks.shared.fetchStatus(context, .file, message.id, file.resource)
}

public func chatMessageFileInteractiveFetched(account: Account, fileReference: FileMediaReference) -> Signal<FetchResourceSourceType, NoError> {
    return fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(fileReference.media.resource), statsCategory: .file, reportResultStatus: true) |> `catch` { _ in return .complete() }  //account.postbox.mediaBox.fetchedResource(file.resource, tag: TelegramMediaResourceFetchTag(statsCategory: .file), implNext: true)
}

public func largestRepresentationForPhoto(_ photo: TelegramMediaImage) -> TelegramMediaImageRepresentation? {
    return photo.representationForDisplayAtSize(PixelDimensions(1280, 1280))
}

public func firstImageRepresentation(_ representation:[TelegramMediaImageRepresentation]) -> TelegramMediaImageRepresentation? {
    return representation.first
}

public func chatMessagePhotoStatus(account: Account, photo: TelegramMediaImage, approximateSynchronousValue: Bool = false, dimension: NSSize = NSMakeSize(1280, 1280)) -> Signal<MediaResourceStatus, NoError> {
    if let largest = photo.representationForDisplayAtSize(PixelDimensions(dimension)) {
        if largest.resource is LocalFileReferenceMediaResource {
            return .single(.Local)
        } else {
            return account.postbox.mediaBox.resourceStatus(largest.resource, approximateSynchronousValue: approximateSynchronousValue)
        }
    } else {
        return .never()
    }
}

public func chatMessagePhotoInteractiveFetched(account: Account, imageReference: ImageMediaReference, toRepresentationSize: NSSize = NSMakeSize(1280, 1280)) -> Signal<Void, NoError> {
    if let large = imageReference.media.representationForDisplayAtSize(.init(toRepresentationSize)) {
        return fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: imageReference.userLocation, userContentType: imageReference.userContentType, reference: imageReference.resourceReference(large.resource), range: nil, statsCategory: .image) |> `catch` { _ in return .complete() } |> map {_ in}
    } else {
        return .never()
    }
}

public func chatMessagePhotoCancelInteractiveFetch(account: Account, photo: TelegramMediaImage, toRepresentationSize: NSSize = NSMakeSize(1280, 1280)) {
    if let large = photo.representationForDisplayAtSize(.init(toRepresentationSize)) {
        return account.postbox.mediaBox.cancelInteractiveResourceFetch(large.resource)
    }
}
