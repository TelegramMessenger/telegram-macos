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

private func chatMessageVideoDatas(postbox: Postbox, fileReference: FileMediaReference, thumbnailSize: Bool = false, onlyFullSize: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
    
    
    let representation: CachedMediaResourceRepresentation = thumbnailSize ? CachedScaledVideoFirstFrameRepresentation(size: CGSize(width: 160.0, height: 160.0)) : CachedVideoFirstFrameRepresentation()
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
                
                return thumbnail
                    |> mapToSignal { thumbnailData in
                        let isThumb = thumbnailData.fullSizeComplete
                        return fullSizeData
                            |> map { fullSizeData in
                                if !isThumb && !fullSizeData.fullSizeComplete {
                                    return ImageRenderData(nil, thumbnailData.thumbnailData, false)
                                } else {
                                    return ImageRenderData(fullSizeData.fullSizeComplete ? nil : thumbnailData.thumbnailData, fullSizeData.fullSizeData, fullSizeData.fullSizeComplete, thumbnailIdentity: thumbnailData.thumbnailIdentity, fullSizeIdentity: fullSizeData.fullSizeIdentity)
                                }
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

func drawChatSecretMessageVideo(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)
    if arguments.drawingSize.width.isLessThanOrEqualTo(0.0) || arguments.drawingSize.height.isLessThanOrEqualTo(0.0) {
        return context
    }

    let thumbnailData = data.thumbnailData

    let drawingRect = arguments.drawingRect
    let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    var blurredImage: CGImage?

    if blurredImage == nil {
        let options = NSMutableDictionary()
        options[kCGImageSourceShouldCache as NSString] = false as NSNumber

        if let thumbnailData = thumbnailData, let imageSource = remoteImageSourceCreateWithData(thumbnailData as CFData, options), let image = remoteImageSourceCreateImageAtIndex(imageSource, 0, options) {
            let thumbnailSize = CGSize(width: image.width, height: image.height)
            let thumbnailContextSize = thumbnailSize.aspectFilled(CGSize(width: 20.0, height: 20.0))
            let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
            thumbnailContext.withContext { c in
                c.interpolationQuality = .none
                c.draw(image, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
            }
            telegramFastBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

            let thumbnailContext2Size = thumbnailSize.aspectFitted(CGSize(width: 100.0, height: 100.0))
            let thumbnailContext2 = DrawingContext(size: thumbnailContext2Size, scale: 1.0, clear: true)
            thumbnailContext2.withContext { c in
                c.interpolationQuality = .none
                if let image = thumbnailContext.generateImage() {
                    c.draw(image, in: CGRect(origin: CGPoint(), size: thumbnailContext2Size))
                }
            }
            telegramFastBlur(Int32(thumbnailContext2Size.width), Int32(thumbnailContext2Size.height), Int32(thumbnailContext2.bytesPerRow), thumbnailContext2.bytes)

            blurredImage = thumbnailContext2.generateImage()
        }
    }

    context.withContext({ c in
        c.setBlendMode(.copy)
        if arguments.imageSize.width < arguments.boundingSize.width || arguments.imageSize.height < arguments.boundingSize.height {
            //c.setFillColor(NSColor(white: 0.0, alpha: 0.4).cgColor)
            c.fill(arguments.drawingRect)
        }

        c.setBlendMode(.copy)
        if let cgImage = blurredImage {
            c.interpolationQuality = .low
            c.draw(cgImage, in: fittedRect)
        }

        if !arguments.insets.left.isEqual(to: 0.0) {
            c.clear(CGRect(origin: CGPoint(), size: CGSize(width: arguments.insets.left, height: context.size.height)))
        }
        if !arguments.insets.right.isEqual(to: 0.0) {
            c.clear(CGRect(origin: CGPoint(x: context.size.width - arguments.insets.right, y: 0.0), size: CGSize(width: arguments.insets.right, height: context.size.height)))
        }
    })

    addCorners(context, arguments: arguments, scale: scale)

    return context
}

public func chatMessageVideoThumbnail(account: Account, fileReference: FileMediaReference, scale: CGFloat, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessageVideoDatas(postbox: account.postbox, fileReference: fileReference, thumbnailSize: true, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            var fittedSize = snappedToBoundingSize(arguments.imageSize, arguments)
            prefetchMediaImages(data, fittedSize: fittedSize, scale: scale, includeThumbnail: prefetchNeedsThumbnail(data, arguments), completion: completion)
        }, execute: { arguments, data in
            return drawChatMessageVideoThumbnail(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawChatMessageVideoThumbnail(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

    let thumbnailData = data.thumbnailData
    let fullSizeData = data.fullSizeData
    let fullSizeComplete = data.fullSizeComplete


    let drawingRect = arguments.drawingRect
    var fittedSize = snappedToBoundingSize(arguments.imageSize, arguments)

    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    let fullSizeImage = fullSizeData.flatMap { decodeMediaImage($0, identity: data.fullSizeIdentity, complete: fullSizeComplete, maxPixelSize: mediaDecodePixelSize(fittedSize, context)) }
    let thumbnailSkipped = thumbnailData != nil && fullSizeComplete && fullSizeImage.map(isOpaque) == true
    let thumbnailImage = thumbnailSkipped ? nil : decodeMediaThumbnail(thumbnailData, identity: data.thumbnailIdentity)

    let blurredThumbnailImage = thumbnailImage.flatMap { blurredMediaThumbnail($0, flipped: true, strong: false) }

    context.withFlippedContext(isHighQuality: data.fullSizeData != nil, { c in
        c.setBlendMode(.copy)
        if arguments.imageSize.width < arguments.boundingSize.width || arguments.imageSize.height < arguments.boundingSize.height {
            //c.setFillColor(NSColor(white: 0.0, alpha: 0.4).cgColor)
            c.fill(arguments.drawingRect)
        }

        c.setBlendMode(.copy)
        if let cgImage = blurredThumbnailImage {
            c.interpolationQuality = .low
            c.draw(cgImage, in: fittedRect)
            c.setBlendMode(.normal)
        }

        if blurredThumbnailImage == nil && thumbnailSkipped {

            c.setBlendMode(.normal)

        }

        if let fullSizeImage = fullSizeImage {
            c.interpolationQuality = .medium
            c.draw(fullSizeImage, in: fittedRect)
        }
    })

    addCorners(context, arguments: arguments, scale: scale)

    return context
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
    
    let signal = chatMessageVideoDatas(postbox: account.postbox, fileReference: fileReference, thumbnailSize: true, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            let drawingRect = arguments.drawingRect
            var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
            if fittedSize.width < drawingRect.size.width && fittedSize.width >= drawingRect.size.width - 2.0 {
                fittedSize.width = drawingRect.size.width
            }
            if fittedSize.height < drawingRect.size.height && fittedSize.height >= drawingRect.size.height - 2.0 {
                fittedSize.height = drawingRect.size.height
            }
            prefetchMediaImages(data, fittedSize: fittedSize, scale: scale, includeThumbnail: data.fullSizeData == nil, completion: completion)
        }, execute: { arguments, data in
            return drawMediaGridMessageVideo(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawMediaGridMessageVideo(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

    let thumbnailData = data.thumbnailData
    let fullSizeData = data.fullSizeData
    let fullSizeComplete = data.fullSizeComplete

    let drawingRect = arguments.drawingRect
    var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    if fittedSize.width < drawingRect.size.width && fittedSize.width >= drawingRect.size.width - 2.0 {
        fittedSize.width = drawingRect.size.width
    }
    if fittedSize.height < drawingRect.size.height && fittedSize.height >= drawingRect.size.height - 2.0 {
        fittedSize.height = drawingRect.size.height
    }
    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    let fullSizeImage = fullSizeData.flatMap { decodeMediaImage($0, identity: data.fullSizeIdentity, complete: fullSizeComplete, maxPixelSize: mediaDecodePixelSize(fittedSize, context)) }
    let thumbnailImage = fullSizeImage == nil ? decodeMediaThumbnail(thumbnailData, identity: data.thumbnailIdentity) : nil

    let blurredThumbnailImage = thumbnailImage.flatMap { blurredMediaThumbnail($0, flipped: true, strong: true) }

    context.withFlippedContext(isHighQuality: fullSizeImage != nil, { c in
        c.setBlendMode(.copy)
        if arguments.boundingSize != arguments.imageSize {
            switch arguments.resizeMode {
            case .blurBackground:
                let blurSourceImage = thumbnailImage ?? fullSizeImage

                if let image = blurSourceImage {
                    let thumbnailSize = CGSize(width: image.width, height: image.height)
                    let thumbnailContextSize = thumbnailSize.aspectFitted(CGSize(width: 74.0, height: 74.0))
                    let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
                    thumbnailContext.withFlippedContext { c in
                        c.interpolationQuality = .none
                        c.draw(image, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
                    }
                    //   telegramFastBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)
                    telegramFastBlurMore(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

                    if let blurredImage = thumbnailContext.generateImage() {
                        let filledSize = thumbnailSize.aspectFilled(arguments.drawingRect.size)
                        c.interpolationQuality = .medium
                        c.draw(blurredImage, in: CGRect(origin: CGPoint(x: arguments.drawingRect.minX + (arguments.drawingRect.width - filledSize.width) / 2.0, y: arguments.drawingRect.minY + (arguments.drawingRect.height - filledSize.height) / 2.0), size: filledSize))
                        c.setBlendMode(.normal)
                        c.setFillColor(theme.colors.background.withAlphaComponent(0.5).cgColor)
                        c.fill(arguments.drawingRect)
                        c.setBlendMode(.copy)
                    }

                    let value = arguments.imageSize.aspectFitted(arguments.boundingSize)

                    if let fullSizeImage = fullSizeImage {
                        c.interpolationQuality = .medium
                        c.draw(fullSizeImage, in: NSMakeRect((arguments.boundingSize.width - value.width) / 2, (arguments.boundingSize.height - value.height) / 2, value.width, value.height))
                    }


                } else {
                    c.fill(arguments.drawingRect)
                }
            case let .fill(color):
                c.setFillColor(color.cgColor)
                c.fill(arguments.drawingRect)
            case .fillTransparent:
                c.setFillColor(theme.colors.transparentBackground.cgColor)
                c.fill(arguments.drawingRect)
            case .none:
                c.setBlendMode(.copy)
                if let cgImage = blurredThumbnailImage {
                    c.interpolationQuality = .low
                    c.draw(cgImage, in: fittedRect)
                    c.setBlendMode(.normal)
                }

                if let fullSizeImage = fullSizeImage {
                    c.interpolationQuality = .medium
                    c.draw(fullSizeImage, in: fittedRect)
                }
            case .imageColor:
                break
            }
        } else {
            c.setBlendMode(.copy)
            if let cgImage = blurredThumbnailImage {
                c.interpolationQuality = .low
                c.draw(cgImage, in: fittedRect)
                c.setBlendMode(.normal)
            }

            if let fullSizeImage = fullSizeImage {
                c.interpolationQuality = .medium
                c.draw(fullSizeImage, in: fittedRect)
            }
        }
    })

    addCorners(context, arguments: arguments, scale: scale)

    return context
}
