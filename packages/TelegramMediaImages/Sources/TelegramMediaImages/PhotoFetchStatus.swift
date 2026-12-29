import Foundation
import SwiftSignalKit
import TelegramCore

let progressiveRangeMap: [(Int, [Int])] = [
    (100, [0]),
    (400, [1]),
    (400, [3]),
    (600, [4]),
    (Int(Int32.max), [2, 3, 4])
]

public func chatMessageFileInteractiveFetched(account: Account, fileReference: FileMediaReference) -> Signal<EngineFetchResourceSourceType, NoError> {
    return TelegramEngine(account: account).resources.fetch(reference: fileReference.resourceReference(fileReference.media.resource), userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, statsCategory: .file, reportResultStatus: true) |> `catch` { _ in return .complete() }
}

public func largestRepresentationForPhoto(_ photo: TelegramMediaImage) -> TelegramMediaImageRepresentation? {
    return photo.representationForDisplayAtSize(PixelDimensions(1280, 1280))
}

public func firstImageRepresentation(_ representation: [TelegramMediaImageRepresentation]) -> TelegramMediaImageRepresentation? {
    return representation.first
}

public func chatMessagePhotoStatus(account: Account, photo: TelegramMediaImage, approximateSynchronousValue: Bool = false, dimension: NSSize = NSMakeSize(1280, 1280)) -> Signal<EngineMediaResourceStatus, NoError> {
    if let largest = photo.representationForDisplayAtSize(PixelDimensions(dimension)) {
        if largest.resource is LocalFileReferenceMediaResource {
            return .single(.Local)
        } else {
            return TelegramEngine(account: account).resources.status(resource: EngineMediaResource(largest.resource), approximateSynchronousValue: approximateSynchronousValue) |> map { $0._asStatus() }
        }
    } else {
        return .never()
    }
}

public func chatMessagePhotoInteractiveFetched(account: Account, imageReference: ImageMediaReference, toRepresentationSize: NSSize = NSMakeSize(1280, 1280)) -> Signal<Void, NoError> {
    if let large = imageReference.media.representationForDisplayAtSize(.init(toRepresentationSize)) {
        return TelegramEngine(account: account).resources.fetch(reference: imageReference.resourceReference(large.resource), userLocation: imageReference.userLocation, userContentType: imageReference.userContentType, range: nil, statsCategory: .image) |> `catch` { _ in return .complete() } |> map { _ in }
    } else {
        return .never()
    }
}

public func chatMessagePhotoCancelInteractiveFetch(account: Account, photo: TelegramMediaImage, toRepresentationSize: NSSize = NSMakeSize(1280, 1280)) {
    if let large = photo.representationForDisplayAtSize(.init(toRepresentationSize)) {
        return TelegramEngine(account: account).resources.cancelInteractiveResourceFetch(id: EngineMediaResource.Id(large.resource.id))
    }
}
