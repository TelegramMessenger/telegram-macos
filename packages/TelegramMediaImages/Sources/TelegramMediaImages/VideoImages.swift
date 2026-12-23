import ImageDecodeXPC
import Foundation
import SwiftSignalKit
import TelegramCore
import ObjcUtils
import Postbox
import LoomUI; import Colors
import RangeSet
import FoundationUtils
import TelegramMediaResources
import TelegramUtils
import TelegramTheme

private func chatMessageVideoDatas(postbox: Postbox, fileReference: FileMediaReference, synchronousLoad: Bool) -> Signal<ImageRenderData, NoError> {
    
    
    let representation: CachedMediaResourceRepresentation = CachedScaledVideoFirstFrameRepresentation(size: CGSize(width: 160.0, height: 160.0))
    let resource = fileReference.media.resource
    let fetchedFullSize = postbox.mediaBox.cachedResourceRepresentation(resource, representation: representation, complete: false, fetch: true, attemptSynchronously: synchronousLoad)
    
    let maybeFullSize = postbox.mediaBox.cachedResourceRepresentation(resource, representation: representation, complete: false, fetch: false, attemptSynchronously: synchronousLoad)
    
    let signal = maybeFullSize
        |> take(1)
        |> mapToSignal { maybeData -> Signal<ImageRenderData, NoError> in
            if maybeData.complete {
                let loadedData: Data?
                loadedData = maybeData.read()
                return .single(ImageRenderData(nil, loadedData, true, fullSizeIdentity: mediaDecodeIdentity(resource, representation: representation, data: loadedData)))
            } else {
                let decodedThumbnailData = fileReference.media.immediateThumbnailData.flatMap(decodeTinyThumbnail)
                let fetchedThumbnail: Signal<FetchResourceSourceType, NoError>
                if let smallestRepresentation = firstImageRepresentation(fileReference.media.previewRepresentations) {
                    fetchedThumbnail = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(smallestRepresentation.resource), statsCategory: .image) |> `catch` { _ in return .complete() }
                } else {
                    fetchedThumbnail = .complete()
                }
                
                let mainThumbnail = Signal<ImageRenderData, NoError> { subscriber in
                    if let decodedThumbnailData = decodedThumbnailData {
                        subscriber.putNext(ImageRenderData(decodedThumbnailData, nil, true))
                    }
                    
                    let fetchedDisposable = fetchedThumbnail.start()
                    var thumbnailDisposable: Disposable? = nil
                    if let smallestRepresentation = firstImageRepresentation(fileReference.media.previewRepresentations) {
                        thumbnailDisposable = postbox.mediaBox.resourceData(smallestRepresentation.resource, attemptSynchronously: synchronousLoad).start(next: { next in
                            let data = next.complete ? next.read() : nil
                            subscriber.putNext(ImageRenderData(next.complete ? data : decodedThumbnailData, nil, !next.complete, thumbnailIdentity: mediaDecodeIdentity(smallestRepresentation.resource, data: data)))
                        }, error: subscriber.putError, completed: subscriber.putCompletion)
                    } else if decodedThumbnailData == nil {
                        subscriber.putNext(ImageRenderData(nil, nil, true))
                    }
                   
                    
                    return ActionDisposable {
                        fetchedDisposable.dispose()
                        thumbnailDisposable?.dispose()
                    }
                }
                
                let thumbnail = mainThumbnail
                
                let fullSizeData: Signal<ImageRenderData, NoError>
                
                fullSizeData = fetchedFullSize
                    |> map { next -> ImageRenderData in
                        let data = next.size == 0 ? nil : next.read()
                        return ImageRenderData(nil, data, next.complete, fullSizeIdentity: mediaDecodeIdentity(resource, representation: representation, data: data, complete: next.complete))
                }
                
                return combineLatest(thumbnail, fullSizeData)
                    |> map { thumbnailData, fullSizeData in
                        let isThumb = thumbnailData.fullSizeComplete
                        if !isThumb && !fullSizeData.fullSizeComplete {
                            return ImageRenderData(nil, thumbnailData.thumbnailData, false, fullSizeIdentity: thumbnailData.thumbnailIdentity)
                        } else {
                            return ImageRenderData(fullSizeData.fullSizeComplete ? nil : thumbnailData.thumbnailData, fullSizeData.fullSizeData, fullSizeData.fullSizeComplete, thumbnailIdentity: thumbnailData.thumbnailIdentity, fullSizeIdentity: fullSizeData.fullSizeIdentity)
                        }
                    }
            }
    }
    return signal
    
    
}

public func chatMessageVideo(account: Account, fileReference: FileMediaReference, scale: CGFloat, synchronousLoad: Bool = false, noVideoCover: Bool = false, autoFetchFullSize: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    return mediaGridMessageVideo(account: account, fileReference: fileReference, scale: scale, synchronousLoad: synchronousLoad, noVideoCover: noVideoCover, autoFetchFullSize: autoFetchFullSize)
}

private func chatSecretMessageVideoData(account: Account, fileReference: FileMediaReference, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
    if let smallestRepresentation = firstImageRepresentation(fileReference.media.previewRepresentations) {
        let thumbnailResource = smallestRepresentation.resource
        
        let fetchedThumbnail = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(thumbnailResource), statsCategory: .video)
        
        let thumbnail = Signal<ImageRenderData, NoError> { subscriber in
            let fetchedDisposable = fetchedThumbnail.start()
            let thumbnailDisposable = account.postbox.mediaBox.resourceData(thumbnailResource, attemptSynchronously: synchronousLoad).start(next: { next in
                subscriber.putNext(ImageRenderData(next.size == 0 ? nil : next.read(), nil, true))
            }, error: subscriber.putError, completed: subscriber.putCompletion)
            
            return ActionDisposable {
                fetchedDisposable.dispose()
                thumbnailDisposable.dispose()
            }
        }
        return thumbnail
    } else {
        return .single(ImageRenderData(nil, nil, false))
    }
}

public func chatSecretMessageVideo(account: Account, fileReference: FileMediaReference, scale:CGFloat, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatSecretMessageVideoData(account: account, fileReference: fileReference, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawChatSecretMessageVideo(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawChatSecretMessageVideo(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    drawConcealedMedia(concealedMediaImage(data.thumbnailData), size: arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize), arguments: arguments, scale: scale)
}

public func chatMessageVideoThumbnail(account: Account, fileReference: FileMediaReference, scale: CGFloat, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessageVideoDatas(postbox: account.postbox, fileReference: fileReference, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            var fittedSize = snappedToBoundingSize(arguments.imageSize, arguments)
            prefetchMediaImages(data, fittedSize: fittedSize, scale: scale, includeThumbnail: prefetchNeedsThumbnail(data, arguments), completion: completion)
        }, execute: { arguments, data in
            return drawChatMessageVideoThumbnail(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawChatMessageVideoThumbnail(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    let image = decodeDisplayImage(data, fitting: snappedToBoundingSize(arguments.imageSize, arguments), scale: scale)
    let covered = data.fullSizeComplete && image.map(isOpaque) == true
    return drawMediaThumbnail(covered ? nil : decodeMediaThumbnail(data.thumbnailData, identity: data.thumbnailIdentity), image: image,
                              isHighQuality: data.fullSizeComplete && image != nil, coversThumbnail: covered && data.thumbnailData != nil, arguments: arguments, scale: scale)
}

public func mediaGridMessageVideo(account: Account, fileReference: FileMediaReference, scale: CGFloat, synchronousLoad: Bool = false, noVideoCover: Bool = false, autoFetchFullSize: Bool = true) -> Signal<ImageDataTransformation, NoError> {
    
    
    if let image = fileReference.media.videoCover, !noVideoCover {
        
        switch fileReference.abstract {
        case let .message(message, _):
            return chatMessagePhoto(account: account, imageReference: ImageMediaReference.message(message: message, media: image), scale: scale, synchronousLoad: synchronousLoad, autoFetchFullSize: autoFetchFullSize)
        case .standalone(_):
            return chatMessagePhoto(account: account, imageReference: ImageMediaReference.standalone(media: image), scale: scale, synchronousLoad: synchronousLoad, autoFetchFullSize: autoFetchFullSize)
        default:
            break
        }
    }
    
    let signal = chatMessageVideoDatas(postbox: account.postbox, fileReference: fileReference, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            prefetchMediaImages(data, fittedSize: mediaGridVideoSize(arguments), scale: scale, includeThumbnail: data.fullSizeData == nil, completion: completion)
        }, execute: { arguments, data in
            return drawMediaGridMessageVideo(arguments: arguments, data: data, scale: scale)
        })
    }
}

func mediaGridVideoSize(_ arguments: TransformImageArguments) -> CGSize {
    var size = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    let bounds = arguments.boundingSize
    if size.width < bounds.width && size.width >= bounds.width - 2 { size.width = bounds.width }
    if size.height < bounds.height && size.height >= bounds.height - 2 { size.height = bounds.height }
    return size
}

func drawMediaGridMessageVideo(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    let size = mediaGridVideoSize(arguments)
    let image = decodeDisplayImage(data, fitting: size, scale: scale)
    let thumbnail = image == nil ? decodeMediaThumbnail(data.thumbnailData, identity: data.thumbnailIdentity) : nil
    return arguments.layered(scale: scale, rect: arguments.centered(size, scale: scale), blurred: thumbnail.flatMap { blurredMediaThumbnail($0, strong: true) }, image: image,
                             isHighQuality: data.fullSizeComplete && image != nil, blend: arguments.fillsBackdrop ? .normal : .copy) { drawing in
        arguments.drawBackdrop(thumbnail ?? image, in: &drawing)
    }
}

