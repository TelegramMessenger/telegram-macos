import ImageDecodeXPC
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

private final class ProgressiveEmissionState {
    private let lock = NSLock()
    private var imageBytes: Int = 0
    private var miniThumbnail: Bool = false

    public func shouldEmitImage(byteCount: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard byteCount > imageBytes else {
            return false
        }
        imageBytes = byteCount
        return true
    }

    public func shouldEmitMiniThumbnail() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if miniThumbnail {
            return false
        }
        miniThumbnail = true
        return true
    }
}

public func chatMessagePhotoDatas(postbox: Postbox, imageReference: ImageMediaReference, fullRepresentationSize: CGSize = CGSize(width: 1280.0, height: 1280.0), autoFetchFullSize: Bool = false, tryAdditionalRepresentations: Bool = false, synchronousLoad: Bool = false, secureIdAccessContext: SecureIdAccessContext? = nil, peer: Peer? = nil, useMiniThumbnailIfAvailable: Bool = false, onlyThumbnail: Bool = false) -> Signal<ImageRenderData, NoError> {
    
    if let progressiveRepresentation = progressiveImageRepresentation(imageReference.media.representations), progressiveRepresentation.progressiveSizes.count > 1, !onlyThumbnail {
        enum SizeSource {
            case miniThumbnail(data: Data)
            case image(size: Int64)
            case resource(TelegramMediaResource)
        }
        
        var sources: [SizeSource] = []
        if let miniThumbnail = imageReference.media.immediateThumbnailData.flatMap(decodeTinyThumbnail) {
            sources.append(.miniThumbnail(data: miniThumbnail))
        }
        let thumbnailByteSize = Int64(progressiveRepresentation.progressiveSizes[0])
        var largestByteSize = Int64(progressiveRepresentation.progressiveSizes[0])
        var imageByteSizes = Set<Int64>()
        for (maxDimension, byteSizes) in progressiveRangeMap {
            if Int(fullRepresentationSize.width) > 100 && maxDimension <= 100 {
                continue
            }
            for sizeIndex in byteSizes where sizeIndex < progressiveRepresentation.progressiveSizes.count {
                imageByteSizes.insert(Int64(progressiveRepresentation.progressiveSizes[sizeIndex]))
            }
            largestByteSize = Int64(progressiveRepresentation.progressiveSizes[min(progressiveRepresentation.progressiveSizes.count - 1, byteSizes.last!)])
            if maxDimension >= Int64(fullRepresentationSize.width) {
                break
            }
        }
        sources.append(contentsOf: imageByteSizes.sorted().map { .image(size: $0) })
        if let largest = imageReference.media.representationForDisplayAtSize(.init(fullRepresentationSize)) {
            sources.append(.resource(largest.resource))
        }
        
        return Signal { subscriber in
            let signals: [Signal<(SizeSource, Data?), NoError>] = sources.map { source -> Signal<(SizeSource, Data?), NoError> in
                switch source {
                case let .miniThumbnail(data):
                    return .single((source, data))
                case let .image(size):
                    return postbox.mediaBox.resourceData(progressiveRepresentation.resource, size: Int64(progressiveRepresentation.progressiveSizes.last!), in: 0 ..< size, mode: .incremental, notifyAboutIncomplete: true, attemptSynchronously: synchronousLoad)
                    |> map { (data, _) -> (SizeSource, Data?) in
                        return (source, data)
                    }
                case let .resource(resource):
                    let size = resource.size ?? 0
                    return postbox.mediaBox.resourceData(resource, size: size, in: 0 ..< size, mode: .complete, notifyAboutIncomplete: true, attemptSynchronously: synchronousLoad)
                    |> map { (data, _) -> (SizeSource, Data?) in
                        return (source, data)
                    }
                }
            }
            
            let emission = ProgressiveEmissionState()
            let dataDisposable = combineLatest(signals).start(next: { results in
                var foundData = false
                loop: for i in (0 ..< results.count).reversed() {
                    let isLastSize = i == results.count - 1
                    switch results[i].0 {
                    case let .image(size):
                        if let data = results[i].1, data.count != 0 {
                            foundData = true
                            if emission.shouldEmitImage(byteCount: data.count) {
                                subscriber.putNext(ImageRenderData(nil, data, isLastSize, fullSizeIdentity: mediaDecodeIdentity(progressiveRepresentation.resource, data: data, complete: Int64(data.count) == size)))
                                if isLastSize {
                                    subscriber.putCompletion()
                                }
                            }
                            break loop
                        }
                    case let .miniThumbnail(thumbnailData):
                        foundData = true
                        if emission.shouldEmitMiniThumbnail() {
                            subscriber.putNext(ImageRenderData(thumbnailData, nil, false))
                        }
                        break loop
                    case let .resource(resource):
                        if let data = results[i].1, data.count != 0 {
                            subscriber.putNext(ImageRenderData(nil, data, isLastSize, fullSizeIdentity: mediaDecodeIdentity(resource, data: data, complete: resource.size == Int64(data.count))))
                            foundData = true
                            if isLastSize {
                                subscriber.putCompletion()
                            }
                            break loop
                        }
                    }
                }
                if !foundData {
                    subscriber.putNext(ImageRenderData(nil, nil, false))
                }
            })
            var fetchDisposable: Disposable?
            if autoFetchFullSize {
                fetchDisposable = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: imageReference.userLocation, userContentType: imageReference.userContentType, reference: imageReference.resourceReference(progressiveRepresentation.resource), range: (0 ..< largestByteSize, .default), statsCategory: .image).start()
            } else if useMiniThumbnailIfAvailable {
                fetchDisposable = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: imageReference.userLocation, userContentType: imageReference.userContentType, reference: imageReference.resourceReference(progressiveRepresentation.resource), range: (0 ..< thumbnailByteSize, .default), statsCategory: .image).start()
            }
            
            return ActionDisposable {
                dataDisposable.dispose()
                fetchDisposable?.dispose()
            }
        }
    }

    
    if let smallestRepresentation = firstImageRepresentation(imageReference.media.representations), let largestRepresentation = imageReference.media.representationForDisplayAtSize(PixelDimensions(fullRepresentationSize)) {
        
        
        let maybeFullSize = postbox.mediaBox.resourceData(largestRepresentation.resource, option: .complete(waitUntilFetchStatus: false), attemptSynchronously: synchronousLoad)

        let signal = maybeFullSize
            |> take(1)
            |> mapToSignal { maybeData -> Signal<ImageRenderData, NoError> in
                if maybeData.complete && !onlyThumbnail {
                    let loadedData: Data?
                    if largestRepresentation.resource is EncryptedMediaResource, let secureIdAccessContext = secureIdAccessContext {
                        loadedData = decryptedResourceData(data: maybeData, resource: largestRepresentation.resource, params: secureIdAccessContext)
                    } else {
                        loadedData = maybeData.read()
                    }
                    return .single(ImageRenderData(nil, loadedData, true, fullSizeIdentity: mediaDecodeIdentity(largestRepresentation.resource, data: loadedData)))
                } else {


                    let decodedThumbnailData = imageReference.media.immediateThumbnailData.flatMap(decodeTinyThumbnail)
                    let fetchedThumbnail: Signal<FetchResourceSourceType, NoError>
                    if let _ = decodedThumbnailData {
                        fetchedThumbnail = .complete()
                    } else {
                        let reference: MediaResourceReference
                        if let peer = peer, let peerReference = PeerReference(peer) {
                            reference = MediaResourceReference.avatar(peer: peerReference, resource: smallestRepresentation.resource)
                        } else {
                            reference = imageReference.resourceReference(smallestRepresentation.resource)
                        }
                        fetchedThumbnail = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: imageReference.userLocation, userContentType: imageReference.userContentType, reference: reference, statsCategory: .image) |> `catch` { _ in return .complete() }
                    }
                    let reference: MediaResourceReference
                    if let peer = peer, let peerReference = PeerReference(peer) {
                        reference = MediaResourceReference.avatar(peer: peerReference, resource: largestRepresentation.resource)
                    } else {
                        reference = imageReference.resourceReference(largestRepresentation.resource)
                    }
                    let fetchedFullSize = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: imageReference.userLocation, userContentType: imageReference.userContentType, reference: reference, statsCategory: .image)

                    let anyThumbnail: [Signal<(MediaResourceData, TelegramMediaResource), NoError>]
                    if tryAdditionalRepresentations {
                        anyThumbnail = imageReference.media.representations.filter({ representation in
                            return representation != largestRepresentation
                        }).map({ representation -> Signal<(MediaResourceData, TelegramMediaResource), NoError> in
                            return postbox.mediaBox.resourceData(representation.resource)
                                |> take(1)
                                |> map { ($0, representation.resource) }
                        })
                    } else {
                        anyThumbnail = []
                    }

                    let mainThumbnail = Signal<(Data?, String?), NoError> { subscriber in
                        if let decodedThumbnailData = decodedThumbnailData {
                            subscriber.putNext((decodedThumbnailData, nil))
                            subscriber.putCompletion()
                            return EmptyDisposable
                        } else {
                            let fetchedDisposable = fetchedThumbnail.start()
                            let thumbnailDisposable = postbox.mediaBox.resourceData(smallestRepresentation.resource, attemptSynchronously: synchronousLoad).start(next: { next in
                                if next.complete {
                                    let data = next.size == 0 ? nil : next.read()
                                    subscriber.putNext((data, mediaDecodeIdentity(smallestRepresentation.resource, data: data)))
                                }
                            }, error: subscriber.putError, completed: subscriber.putCompletion)

                            return ActionDisposable {
                                fetchedDisposable.dispose()
                                thumbnailDisposable.dispose()
                            }
                        }
                    }

                    let thumbnail = combineLatest(anyThumbnail)
                        |> mapToSignal { thumbnails -> Signal<(Data?, String?), NoError> in
                            for (thumbnail, resource) in thumbnails {
                                if thumbnail.size != 0, let data = thumbnail.read() {
                                    return .single((data, mediaDecodeIdentity(resource, data: data, complete: thumbnail.complete)))
                                }
                            }
                            return mainThumbnail
                    }

                    let fullSizeData: Signal<ImageRenderData, NoError>

                    if autoFetchFullSize {
                        fullSizeData = Signal<ImageRenderData, NoError> { subscriber in
                            let fetchedFullSizeDisposable = fetchedFullSize.start()
                            let fullSizeDisposable = postbox.mediaBox.resourceData(largestRepresentation.resource, option: .complete(waitUntilFetchStatus: false), attemptSynchronously: synchronousLoad).start(next: { next in
                                let data = next.size == 0 ? nil : next.read()
                                subscriber.putNext(ImageRenderData(nil, data, next.complete, fullSizeIdentity: mediaDecodeIdentity(largestRepresentation.resource, data: data, complete: next.complete)))
                            }, error: subscriber.putError, completed: subscriber.putCompletion)

                            return ActionDisposable {
                                fetchedFullSizeDisposable.dispose()
                                fullSizeDisposable.dispose()
                            }
                        }
                    } else {
                        fullSizeData = postbox.mediaBox.resourceData(largestRepresentation.resource, option: .complete(waitUntilFetchStatus: false), attemptSynchronously: synchronousLoad)
                            |> map { next -> ImageRenderData in
                                let data = next.size == 0 ? nil : next.read()
                                return ImageRenderData(nil, data, next.complete, fullSizeIdentity: mediaDecodeIdentity(largestRepresentation.resource, data: data, complete: next.complete))
                        }
                    }

                    return thumbnail
                        |> mapToSignal { thumbnailData, thumbnailIdentity in
                            if let _ = thumbnailData {
                                return fullSizeData
                                    |> map { fullSizeData in
                                        return ImageRenderData(thumbnailData, fullSizeData.fullSizeData, fullSizeData.fullSizeComplete, thumbnailIdentity: thumbnailIdentity, fullSizeIdentity: fullSizeData.fullSizeIdentity)
                                }
                            } else {
                                return .single(ImageRenderData(nil, nil, false))
                            }
                    }
//
//                    return combineLatest(thumbnail, fullSizeData)
//                        |> map { thumbnailData, fullSizeData -> ImageRenderData in
//                            return ImageRenderData(fullSizeData.fullSizeComplete ? nil : thumbnailData, fullSizeData.fullSizeData, fullSizeData.fullSizeComplete)
//                    }
                }
            }
            |> distinctUntilChanged(isEqual: { lhs, rhs in
                if (lhs.thumbnailData == nil && lhs.fullSizeData == nil) && (rhs.thumbnailData == nil && rhs.fullSizeData == nil) {
                    return true
                } else {
                    return false
                }
            })

        return signal
    } else if let immediateThumbnailData = imageReference.media.immediateThumbnailData {
        return Signal { subscriber in
            let decodedThumbnailData = decodeTinyThumbnail(data: immediateThumbnailData)
            if let data = decodedThumbnailData {
                subscriber.putNext(.init(data, nil, true))
                subscriber.putCompletion()
            } else {
                subscriber.putCompletion()
            }
            return ActionDisposable {
                
            }
        }
    } else {
        return .never()
    }
}

private func chatMessageWebFilePhotoDatas(account: Account, photo: TelegramMediaWebFile, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
    let maybeFullSize = account.postbox.mediaBox.resourceData(photo.resource, attemptSynchronously: synchronousLoad)
    
    let signal = maybeFullSize |> take(1) |> mapToSignal { maybeData -> Signal<ImageRenderData, NoError> in
        if maybeData.complete {
            let loadedData: Data? = maybeData.read()
            
            return .single(ImageRenderData(nil, loadedData, true))
        } else {
            return account.postbox.mediaBox.resourceData(photo.resource, attemptSynchronously: synchronousLoad)
                |> map { next -> ImageRenderData in
                    return ImageRenderData(nil, next.size == 0 ? nil : next.read(), next.complete)
            }
        }
    } |> filter({ $0.fullSizeData != nil })
    
    return signal
}

private func galleryViewerImage(_ data: Data, identity: String?, maxPixelSize: CGFloat, client: ImageDecodeClient = .shared) -> (image: CGImage, opaque: Bool)? {
    guard var options = ImageDecodeOptions(displayThumbnail: maxPixelSize, colorSpace: currentDisplayColorSpace(.viewer) ?? deviceColorSpace) else {
        return nil
    }
    options.sourceIdentity = identity
    guard let image = client.decodeSynchronously(data, options: options)?.image else {
        return nil
    }
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast:
        return (image, true)
    default:
        return (image, false)
    }
}

public func chatGalleryPhoto(account: Account, imageReference: ImageMediaReference, toRepresentationSize:NSSize = NSMakeSize(1280, 1280), peer: Peer? = nil, scale:CGFloat, secureIdAccessContext: SecureIdAccessContext? = nil, synchronousLoad: Bool = false, drawChessboard: Bool = true) -> Signal<(TransformImageArguments) -> CGImage?, NoError> {
    let signal = chatMessagePhotoDatas(postbox: account.postbox, imageReference: imageReference, fullRepresentationSize:toRepresentationSize, synchronousLoad: synchronousLoad, secureIdAccessContext: secureIdAccessContext, peer: peer)
    
    return signal |> map { data in
        return { arguments in
            
            let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
            
            let fullSizeData = data.fullSizeData
            let thumbnailData = data.thumbnailData
            
            let options = NSMutableDictionary()
            let maxPixelSize = min(max(fittedSize.width * scale, fittedSize.height * scale), CGFloat(ImageDecodeLimits.maximumSide))
            
            options.setValue(maxPixelSize as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
            options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
            options.setValue(false as NSNumber, forKey: kCGImageSourceShouldCache as String)
            options.setValue(false as NSNumber, forKey: kCGImageSourceShouldCacheImmediately as String)
            options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)

            
            
            if let fullSizeData = fullSizeData {
                if data.fullSizeData != nil {
                    let decoded = galleryViewerImage(fullSizeData, identity: data.fullSizeIdentity, maxPixelSize: maxPixelSize)
                    if let decoded, decoded.opaque {
                        return decoded.image
                    }
                    if let image = decoded?.image ?? remoteImageSourceCreateWithData(fullSizeData as CFData, options, sourceIdentity: data.fullSizeIdentity).flatMap({ remoteImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }) {
                        return generateDisplayImage(image.size, contextGenerator: { (size, ctx) in
                            ctx.clear(size.bounds)
                            if drawChessboard {
                                ctx.setFillColor(theme.colors.transparentBackground.cgColor)
                                ctx.fill(NSMakeRect(0, 0, size.width, size.height))
                            }
                            ctx.draw(image, in: NSMakeRect(0, 0, size.width, size.height))
                        }, scale: 1.0, target: .viewer)
                        
                    }
                    
                }
            }
            
            options.setValue(150 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)

            var thumbnailImage: CGImage?
            if let thumbnailData = thumbnailData, let imageSource = remoteImageSourceCreateWithData(thumbnailData as CFData, options, sourceIdentity: data.thumbnailIdentity), let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) {
                thumbnailImage = image
            }
            
            if let thumbnailImage = thumbnailImage {
                let thumbnailSize = CGSize(width: thumbnailImage.width, height: thumbnailImage.height)
                let thumbnailContextSize = thumbnailSize.aspectFitted(CGSize(width: 150.0, height: 150.0))
                let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
                thumbnailContext.withContext { c in
                    c.interpolationQuality = .none
                    c.draw(thumbnailImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
                }
                telegramFastBlurMore(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)
                
                return generateDisplayImage(fittedSize, contextGenerator: { size, ctx in
                    ctx.draw(thumbnailContext.generateImage()!, in: NSMakeRect(0, 0, size.width, size.height))
                }, scale: 1.0, target: .viewer)
                
            }
            return generateDisplayImage(fittedSize, contextGenerator: { (size, ctx) in
                ctx.setFillColor(theme.colors.transparentBackground.cgColor)
                ctx.fill(NSMakeRect(0, 0, size.width, size.height))
            }, scale: 1.0, target: .viewer)
            
        }
    }
}

func prefetchMediaImages(_ data: ImageRenderData, fittedSize: CGSize, scale: CGFloat, transform: Bool = false, includeThumbnail: Bool = true, client: ImageDecodeClient = .shared, completion: @escaping () -> Void) {
    var requests: [(Data, ImageDecodeOptions)] = []
    let maximum = max(fittedSize.width * scale, fittedSize.height * scale)
    if let fullSizeData = data.fullSizeData, maximum.isFinite, maximum >= 1, maximum <= CGFloat(ImageDecodeLimits.maximumSide) {
        var options = ImageDecodeOptions(maxPixelSize: Int(maximum), transform: transform && data.fullSizeComplete, incremental: !data.fullSizeComplete)
        options.sourceIdentity = data.fullSizeComplete ? data.fullSizeIdentity : nil
        requests.append((fullSizeData, options))
    }
    if includeThumbnail, let thumbnailData = data.thumbnailData {
        var options = ImageDecodeOptions(maxPixelSize: 150, transform: false)
        options.sourceIdentity = data.thumbnailIdentity
        requests.append((thumbnailData, options))
    }
    client.prefetchBatch(requests, completion: completion)
}

public func chatMessagePhoto(account: Account, imageReference: ImageMediaReference, toRepresentationSize:NSSize = NSMakeSize(1280, 1280), peer: Peer? = nil, scale:CGFloat, synchronousLoad: Bool = false, autoFetchFullSize: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessagePhotoDatas(postbox: account.postbox, imageReference: imageReference, fullRepresentationSize: toRepresentationSize, autoFetchFullSize: autoFetchFullSize, synchronousLoad: synchronousLoad, peer: peer)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, reloadable: true, prepare: { arguments, data, completion in
            var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize)
            switch arguments.resizeMode {
            case .none:
                break
            default:
                fittedSize = fittedSize.fitted(arguments.imageSize)
            }
            prefetchMediaImages(data, fittedSize: fittedSize, scale: scale, includeThumbnail: prefetchNeedsThumbnail(data, arguments), completion: completion)
        }, execute: { arguments, data in
            return drawChatMessagePhoto(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawChatMessagePhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale:scale, clear: true)

    let fullSizeData = data.fullSizeData
    let thumbnailData = data.thumbnailData

    let drawingRect = arguments.drawingRect
    var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize)
    switch arguments.resizeMode {
    case .none:
        break
    default:
        fittedSize = fittedSize.fitted(arguments.imageSize)
    }
    let fittedRect = CGRect(origin: CGPoint(x: floorToScreenPixels(System.backingScale, drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0)), y: floorToScreenPixels(System.backingScale, drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0))), size: fittedSize)

    let fullSizeImage = fullSizeData.flatMap { decodeMediaImage($0, identity: data.fullSizeIdentity, complete: data.fullSizeComplete, maxPixelSize: mediaDecodePixelSize(fittedSize, context)) }

    let thumbnailCovered = data.fullSizeComplete && fullSizeImage.map(isOpaque) == true && !(arguments.boundingSize != arguments.imageSize && arguments.resizeMode == .blurBackground)
    let thumbnailImage = thumbnailCovered ? nil : decodeMediaThumbnail(thumbnailData, identity: data.thumbnailIdentity)
    if fullSizeImage == nil, thumbnailImage == nil, data.fullSizeComplete || fullSizeData != nil || thumbnailData != nil {
        return nil
    }

    let fullCoversBlurred: Bool
    if let fullSizeImage, data.fullSizeComplete {
        switch fullSizeImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            fullCoversBlurred = true
        default:
            fullCoversBlurred = false
        }
    } else {
        fullCoversBlurred = false
    }

    var blurredThumbnailImage: CGImage?
    if let thumbnailImage = thumbnailImage, !fullCoversBlurred {
        let thumbnailSize = CGSize(width: thumbnailImage.width, height: thumbnailImage.height)

        let initialThumbnailContextFittingSize = fittedSize.fitted(CGSize(width: 90.0, height: 90.0))

        let thumbnailContextSize = thumbnailSize.aspectFitted(initialThumbnailContextFittingSize)
        let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
        thumbnailContext.withFlippedContext { c in
            c.draw(thumbnailImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
        }
        telegramFastBlurMore(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

        var thumbnailContextFittingSize = CGSize(width: floor(arguments.drawingSize.width * 0.5), height: floor(arguments.drawingSize.width * 0.5))
        if thumbnailContextFittingSize.width < 150.0 || thumbnailContextFittingSize.height < 150.0 {
            thumbnailContextFittingSize = thumbnailContextFittingSize.aspectFilled(CGSize(width: 150.0, height: 150.0))
        }

        if thumbnailContextFittingSize.width > thumbnailContextSize.width {
            let additionalContextSize = thumbnailContextFittingSize
            let additionalBlurContext = DrawingContext(size: additionalContextSize, scale: 1.0, clear: true)
            additionalBlurContext.withFlippedContext { c in
                c.interpolationQuality = .default
                if let image = thumbnailContext.generateImage() {
                    c.draw(image, in: CGRect(origin: CGPoint(), size: additionalContextSize))
                }
            }
            telegramFastBlur(Int32(additionalContextSize.width), Int32(additionalContextSize.height), Int32(additionalBlurContext.bytesPerRow), additionalBlurContext.bytes)
            blurredThumbnailImage = additionalBlurContext.generateImage()
        } else {
            blurredThumbnailImage = thumbnailContext.generateImage()
        }
    }


    context.withContext(isHighQuality: data.fullSizeComplete && fullSizeImage != nil, { c in
        c.setBlendMode(.copy)
        if arguments.boundingSize != arguments.imageSize {
            switch arguments.resizeMode {
            case .blurBackground:
                let blurSourceImage = thumbnailImage ?? fullSizeImage

                if let fullSizeImage = blurSourceImage {
                    let thumbnailSize = CGSize(width: fullSizeImage.width, height: fullSizeImage.height)
                    let thumbnailContextSize = thumbnailSize.aspectFitted(CGSize(width: 74.0, height: 74.0))
                    let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
                    thumbnailContext.withFlippedContext { c in
                        c.interpolationQuality = .none
                        c.draw(fullSizeImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
                    }
                    // telegramFastBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)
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
                break
            case .imageColor:
                break
            }
        }

        // (A) Skip the blurred-thumbnail draw when the fully-decoded
        // image is opaque and will cover the same `fittedRect` — the
        // blurred draw beneath would be pure overdraw. We only keep
        // the blurred draw when the full image is incomplete
        // (incremental decode in progress) or has alpha that would
        // let the clear context show through.
        if let blurredThumbnailImage = blurredThumbnailImage, !fullCoversBlurred {
            c.interpolationQuality = .low
            c.draw(blurredThumbnailImage, in: fittedRect)
            c.setBlendMode(.normal)
        }


        if let fullSizeImage = fullSizeImage {
            // (B) The full image was already sized to the target via
            // `kCGImageSourceThumbnailMaxPixelSize` when the decode
            // was complete, so the draw is ~1:1 — `.low` saves real
            // time vs `.medium` with no perceptible quality loss.
            c.interpolationQuality = data.fullSizeComplete ? .low : .medium
            c.draw(fullSizeImage, in: fittedRect)
        }

    })


    addCorners(context, arguments: arguments, scale:scale)

    return context
}

public func chatMessageWebFilePhoto(account: Account, photo: TelegramMediaWebFile, toRepresentationSize:NSSize = NSMakeSize(1280, 1280), scale:CGFloat, useActualDimensions: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessageWebFilePhotoDatas(account: account, photo: photo, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
            if useActualDimensions, data.fullSizeComplete, let fullSizeData = data.fullSizeData {
                let options = ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true)
                ImageDecodeClient.shared.decodeBatch([(fullSizeData, options)]) { results in
                    let size = results.first.flatMap { $0 }?.originalSize
                    let preparedSize = size.map { $0.aspectFilled(arguments.boundingSize) } ?? fittedSize
                    prefetchMediaImages(data, fittedSize: preparedSize, scale: scale, includeThumbnail: false, completion: completion)
                }
            } else {
                prefetchMediaImages(data, fittedSize: fittedSize, scale: scale, includeThumbnail: false, completion: completion)
            }
        }, execute: { arguments, data in
            return drawChatMessageWebFilePhoto(arguments: arguments, data: data, scale: scale, useActualDimensions: useActualDimensions)
        })
    }
}

func drawChatMessageWebFilePhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, useActualDimensions: Bool) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale:scale, clear: true)

    let drawingRect = arguments.drawingRect
    var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)

    var fullSizeImage: CGImage?
    if let fullSizeData = data.fullSizeData {
        if data.fullSizeComplete {
            let options = NSMutableDictionary()
            options[kCGImageSourceShouldCache as NSString] = false as NSNumber

            if let imageSource = remoteImageSourceCreateWithData(fullSizeData as CFData, options) {
                if useActualDimensions,
                   let properties = remoteImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
                   let pixelWidth = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                   let pixelHeight = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                   pixelWidth.doubleValue > 0,
                   pixelHeight.doubleValue > 0 {
                    fittedSize = NSMakeSize(CGFloat(pixelWidth.doubleValue), CGFloat(pixelHeight.doubleValue)).aspectFilled(arguments.boundingSize)
                }
                options.setValue(max(fittedSize.width * context.scale, fittedSize.height * context.scale) as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
                fullSizeImage = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary)
            }

        } else {
            let imageSource = remoteImageSourceCreateIncremental(nil)
            remoteImageSourceUpdateData(imageSource, fullSizeData as CFData, data.fullSizeComplete)

            let options = NSMutableDictionary()
            options.setValue(max(fittedSize.width * context.scale, fittedSize.height * context.scale) as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
            options[kCGImageSourceShouldCache as NSString] = false as NSNumber
            if let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) {
                fullSizeImage = image
            }
        }
    }

    if useActualDimensions, let fullSizeImage {
        fittedSize = NSMakeSize(CGFloat(fullSizeImage.width), CGFloat(fullSizeImage.height)).aspectFilled(arguments.boundingSize)
    }
    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)



    context.withContext(isHighQuality: fullSizeImage != nil, { c in
        c.setBlendMode(.copy)
        if arguments.boundingSize != arguments.imageSize {
           // c.setFillColor(theme.colors.grayBackground.cgColor)
            c.fill(arguments.drawingRect)
        }

        c.setBlendMode(.copy)
        if let fullSizeImage = fullSizeImage {
            // Same rationale as `chatMessagePhoto`: complete decode
            // came through `CGImageSourceCreateThumbnailAtIndex` with
            // `kCGImageSourceThumbnailMaxPixelSize` set to the target,
            // so the draw is near 1:1 and `.low` is sufficient.
            c.interpolationQuality = data.fullSizeComplete ? .low : .medium
            c.draw(fullSizeImage, in: fittedRect)
        }

    })


    addCorners(context, arguments: arguments, scale:scale)

    return context
}

public func chatWebpageSnippetPhotoData(account: Account, imageRefence: ImageMediaReference, small:Bool) -> Signal<Data?, NoError> {
    if let closestRepresentation = (small ? imageRefence.media.representationForDisplayAtSize(PixelDimensions(120, 120)) : largestImageRepresentation(imageRefence.media.representations)) {
        let resourceData = account.postbox.mediaBox.resourceData(closestRepresentation.resource) |> map { next in
            return !next.complete ? nil : next.read()
        }
        
        return Signal { subscriber in
            let disposable = DisposableSet()
            
            disposable.add(resourceData.start(next: { data in
                subscriber.putNext(data)
                }, completed: {
                    subscriber.putCompletion()
            }))
            //account.postbox.mediaBox.fetchedResource(closestRepresentation.resource, tag: TelegramMediaResourceFetchTag(statsCategory: .file)
            
            disposable.add(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: imageRefence.userLocation, userContentType: imageRefence.userContentType, reference: imageRefence.resourceReference(closestRepresentation.resource), statsCategory: .file).start())
            return disposable
        }
    } else {
        return .never()
    }
}

public func chatWebpageSnippetPhoto(account: Account, imageReference: ImageMediaReference, scale:CGFloat, small:Bool, synchronousLoad: Bool = false, secureIdAccessContext: SecureIdAccessContext? = nil, autoFetchFullSize: Bool = true, applyOrientation: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessagePhotoDatas(postbox: account.postbox, imageReference: imageReference, autoFetchFullSize: autoFetchFullSize, synchronousLoad: synchronousLoad, secureIdAccessContext: secureIdAccessContext)
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize)
            switch arguments.resizeMode {
            case .none:
                break
            default:
                fittedSize = fittedSize.fitted(arguments.imageSize)
            }
            prefetchMediaImages(data, fittedSize: fittedSize, scale: scale, transform: applyOrientation, includeThumbnail: prefetchNeedsThumbnail(data, arguments), completion: completion)
        }, execute: { arguments, data in
            return drawChatWebpageSnippetPhoto(arguments: arguments, data: data, scale: scale, applyOrientation: applyOrientation)
        })
    }
}

func drawChatWebpageSnippetPhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, applyOrientation: Bool) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale:scale, clear: true)

    let fullSizeData = data.fullSizeData
    let thumbnailData = data.thumbnailData

    let drawingRect = arguments.drawingRect
    var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize)
    switch arguments.resizeMode {
    case .none:
        break
    default:
        fittedSize = fittedSize.fitted(arguments.imageSize)
    }
    var fittedRect = CGRect(origin: CGPoint(x: floorToScreenPixels(System.backingScale, drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0)), y: floorToScreenPixels(System.backingScale, drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0))), size: fittedSize)
    //
    //            let drawingRect = arguments.drawingRect
    //            var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    //            var fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    let fullSizeImage = fullSizeData.flatMap { decodeMediaImage($0, identity: data.fullSizeIdentity, complete: data.fullSizeComplete, maxPixelSize: mediaDecodePixelSize(fittedSize, context), transform: data.fullSizeComplete && applyOrientation) }
    if let image = fullSizeImage {
        switch arguments.resizeMode {
        case .none:
            fittedSize = image.backingSize.aspectFilled(arguments.boundingSize)
            fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)
        default:
            break
        }
    }
    let usesBlurredBackground = arguments.boundingSize != arguments.imageSize && arguments.resizeMode == .blurBackground
    let fullCoversThumbnail = data.fullSizeComplete && fullSizeImage.map(isOpaque) == true && !usesBlurredBackground
    let thumbnailSkipped = fullCoversThumbnail && thumbnailData != nil
    let thumbnailImage = fullCoversThumbnail ? nil : decodeMediaThumbnail(thumbnailData, identity: data.thumbnailIdentity)
    let blurredThumbnailImage = thumbnailImage.flatMap { blurredMediaThumbnail($0, flipped: false, strong: true) }

    context.withFlippedContext(isHighQuality: data.fullSizeData != nil, { c in
        c.setBlendMode(.copy)

        if arguments.boundingSize != arguments.imageSize {
            switch arguments.resizeMode {
            case .blurBackground:
                let blurSourceImage = thumbnailImage ?? fullSizeImage

                if let fullSizeImage = blurSourceImage {
                    let thumbnailSize = CGSize(width: fullSizeImage.width, height: fullSizeImage.height)
                    let thumbnailContextSize = thumbnailSize.aspectFitted(CGSize(width: 74.0, height: 74.0))
                    let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
                    thumbnailContext.withFlippedContext { c in
                        c.interpolationQuality = .none
                        c.draw(fullSizeImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
                    }
                    telegramFastBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

                    if let blurredImage = thumbnailContext.generateImage() {
                        let filledSize = thumbnailSize.aspectFilled(arguments.drawingRect.size)
                        c.interpolationQuality = .low
                        c.draw(blurredImage, in: CGRect(origin: CGPoint(x: arguments.drawingRect.minX + (arguments.drawingRect.width - filledSize.width) / 2.0, y: arguments.drawingRect.minY + (arguments.drawingRect.height - filledSize.height) / 2.0), size: filledSize))
                        c.setBlendMode(.normal)
                        c.setFillColor(theme.colors.background.withAlphaComponent(0.5).cgColor)
                        c.fill(arguments.drawingRect)
                        c.setBlendMode(.copy)
                    }
                } else {
                    c.setBlendMode(.normal)
                    c.setFillColor(theme.colors.grayForeground.cgColor)
                    c.fill(arguments.drawingRect)
                }
            case let .fill(color):
                c.setBlendMode(.normal)
                c.setFillColor(color.cgColor)
                c.fill(arguments.drawingRect)
            case .fillTransparent:
                c.setBlendMode(.normal)
                c.setFillColor(theme.colors.transparentBackground.cgColor)
                c.fill(arguments.drawingRect)
            case .none:
                c.setBlendMode(.normal)
                c.setFillColor(theme.colors.grayForeground.cgColor)
                c.fill(arguments.drawingRect)
            case .imageColor:
                break
            }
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

        if blurredThumbnailImage == nil && fullSizeImage == nil && arguments.boundingSize == arguments.imageSize {
            c.setBlendMode(.normal)
            c.setFillColor(theme.colors.grayForeground.cgColor)
            c.fill(arguments.drawingRect)
        }
    })

    addCorners(context, arguments: arguments, scale:scale)

    return context
}

public func mediaGridMessagePhoto(account: Account, imageReference: ImageMediaReference, scale:CGFloat, autoFetchFullSize: Bool = true) -> Signal<ImageDataTransformation, NoError> {
    mediaGridMessagePhoto(account: account, imageReference: imageReference, scale: scale, autoFetchFullSize: autoFetchFullSize, drawsPlaceholder: true)
}

public func mediaGridMessagePhoto(account: Account, imageReference: ImageMediaReference, scale: CGFloat, autoFetchFullSize: Bool = true, drawsPlaceholder: Bool) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessagePhotoDatas(postbox: account.postbox, imageReference: imageReference, fullRepresentationSize: CGSize(width: 240, height: 240), autoFetchFullSize: autoFetchFullSize)
    let images = drawsPlaceholder ? signal : signal |> filter { $0.fullSizeData != nil || $0.thumbnailData != nil }

    return images |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
            prefetchMediaImages(data, fittedSize: fittedSize, scale: scale, includeThumbnail: prefetchNeedsThumbnail(data, arguments), completion: completion)
        }, execute: { arguments, data in
            return drawMediaGridMessagePhoto(arguments: arguments, data: data, scale: scale, drawsPlaceholder: drawsPlaceholder)
        })
    }
}

func drawMediaGridMessagePhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, drawsPlaceholder: Bool = true) -> DrawingContext? {
    assertNotOnMainThread()
    let context = DrawingContext(size: arguments.drawingSize, scale:scale, clear: true)

    let thumbnailData = data.thumbnailData
    let fullSizeData = data.fullSizeData
    let fullSizeComplete = data.fullSizeComplete

    let drawingRect = arguments.drawingRect
    let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    let fullSizeImage = fullSizeData.flatMap { decodeMediaImage($0, identity: data.fullSizeIdentity, complete: fullSizeComplete, maxPixelSize: mediaDecodePixelSize(fittedSize, context)) }
    let thumbnailSkipped = thumbnailData != nil && fullSizeComplete && fullSizeImage.map(isOpaque) == true
    let thumbnailImage = thumbnailSkipped ? nil : decodeMediaThumbnail(thumbnailData, identity: data.thumbnailIdentity)

    guard drawsPlaceholder || fullSizeImage != nil || thumbnailImage != nil else { return nil }
    let blurredThumbnailImage = thumbnailImage.flatMap { blurredMediaThumbnail($0, flipped: false, strong: true) }

    context.withContext(isHighQuality: fullSizeImage != nil, { c in
        c.setBlendMode(.copy)
     //   c.setFillColor(theme.colors.grayBackground.cgColor)
        if arguments.boundingSize != arguments.imageSize {
            c.fill(arguments.drawingRect)
        }

        c.setBlendMode(.copy)
        if let blurredThumbnailImage = blurredThumbnailImage {
            c.interpolationQuality = .low
            c.draw(blurredThumbnailImage, in: fittedRect)
            c.setBlendMode(.normal)
        }

        if blurredThumbnailImage == nil && thumbnailSkipped {

            c.setBlendMode(.normal)

        }

        if let fullSizeImage = fullSizeImage {
            c.interpolationQuality = .medium
            c.draw(fullSizeImage, in: fittedRect)
        }

        if arguments.boundingSize == arguments.imageSize && fullSizeImage == nil && blurredThumbnailImage == nil {
            c.setBlendMode(.normal)
            c.fill(arguments.drawingRect)
        }
    })

    addCorners(context, arguments: arguments, scale:scale)

    return context
}

public func chatSecretPhoto(account: Account, imageReference: ImageMediaReference, scale:CGFloat, synchronousLoad: Bool = false, onlyThumbnail: Bool = true) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessagePhotoDatas(postbox: account.postbox, imageReference: imageReference, fullRepresentationSize: NSMakeSize(100, 100), synchronousLoad: synchronousLoad, useMiniThumbnailIfAvailable: true, onlyThumbnail: onlyThumbnail)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawChatSecretPhoto(arguments: arguments, data: data, scale: scale, onlyThumbnail: onlyThumbnail)
        })
    }
}

func drawChatSecretPhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, onlyThumbnail: Bool) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

    let fullSizeData: Data? = data.fullSizeData
    let thumbnailData = data.thumbnailData
    let fullSizeComplete = data.fullSizeComplete

    let drawingRect = arguments.drawingRect
    var fittedSize = snappedToBoundingSize(arguments.imageSize, arguments)

    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    var blurredImage: CGImage?

    if let fullSizeData = fullSizeData, !onlyThumbnail || thumbnailData == nil {
        if fullSizeComplete {
            let options = NSMutableDictionary()
            options[kCGImageSourceShouldCache as NSString] = false as NSNumber
            if let imageSource = remoteImageSourceCreateWithData(fullSizeData as CFData, options, sourceIdentity: data.fullSizeIdentity), let image = remoteImageSourceCreateImageAtIndex(imageSource, 0, options as CFDictionary) {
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
        }/* else {
         let imageSource = remoteImageSourceCreateIncremental(nil)
         remoteImageSourceUpdateData(imageSource, fullSizeData as CFData, fullSizeComplete)

         let options = NSMutableDictionary()
         options[kCGImageSourceShouldCache as NSString] = false as NSNumber
         if let image = remoteImageSourceCreateImageAtIndex(imageSource, 0, options as CFDictionary) {
         fullSizeImage = image
         }
         }*/
    }

    if blurredImage == nil {
        let options = NSMutableDictionary()
        options[kCGImageSourceShouldCache as NSString] = false as NSNumber

        if let thumbnailData = thumbnailData, let imageSource = remoteImageSourceCreateWithData(thumbnailData as CFData, options, sourceIdentity: data.thumbnailIdentity), let image = remoteImageSourceCreateImageAtIndex(imageSource, 0, options) {
            let thumbnailSize = CGSize(width: image.width, height: image.height)
            let thumbnailContextSize = thumbnailSize.aspectFilled(CGSize(width: 20.0, height: 20.0))
            let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
            thumbnailContext.withFlippedContext { c in
                c.interpolationQuality = .none
                c.draw(image, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
            }
            telegramFastBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

            let thumbnailContext2Size = thumbnailSize.aspectFitted(CGSize(width: 100.0, height: 100.0))
            let thumbnailContext2 = DrawingContext(size: thumbnailContext2Size, scale: 1.0, clear: true)
            thumbnailContext2.withFlippedContext { c in
                c.interpolationQuality = .none
                if let image = thumbnailContext.generateImage() {
                    c.draw(image, in: CGRect(origin: CGPoint(), size: thumbnailContext2Size))
                }
            }
            telegramFastBlur(Int32(thumbnailContext2Size.width), Int32(thumbnailContext2Size.height), Int32(thumbnailContext2.bytesPerRow), thumbnailContext2.bytes)

            blurredImage = thumbnailContext2.generateImage()
        }
    }

    context.withContext { c in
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
    }

    addCorners(context, arguments: arguments, scale:scale)

    return context
}

private func chatMessagePhotoThumbnailDatas(account: Account, imageReference: ImageMediaReference, synchronousLoad: Bool = false, secureIdAccessContext: SecureIdAccessContext? = nil) -> Signal<ImageRenderData, NoError> {
    let fullRepresentationSize: CGSize = CGSize(width: 1280.0, height: 1280.0)
    if let smallestRepresentation = firstImageRepresentation(imageReference.media.representations), let largestRepresentation = imageReference.media.representationForDisplayAtSize(PixelDimensions(fullRepresentationSize)) {
        
        let size = CGSize(width: 160.0, height: 160.0)
        let maybeFullSize: Signal<MediaResourceData, NoError>
            
        if largestRepresentation.resource is EncryptedMediaResource {
            maybeFullSize = account.postbox.mediaBox.resourceData(largestRepresentation.resource, attemptSynchronously: synchronousLoad)
        } else {
            maybeFullSize = account.postbox.mediaBox.cachedResourceRepresentation(largestRepresentation.resource, representation: CachedScaledImageRepresentation(size: size), complete: false, attemptSynchronously: synchronousLoad)
        }
        
        let firstFullSize: Signal<MediaResourceData, NoError> = maybeFullSize |> take(1)
        let mapped: Signal<ImageRenderData, NoError> = firstFullSize |> mapToSignal { (maybeData: MediaResourceData) -> Signal<ImageRenderData, NoError> in
            if maybeData.complete {
                if largestRepresentation.resource is EncryptedMediaResource, let secureIdAccessContext = secureIdAccessContext {
                    let loadedData: Data? = decryptedResourceData(data: maybeData, resource: largestRepresentation.resource, params: secureIdAccessContext)
                    return .single(ImageRenderData(nil, loadedData, true))
                } else {
                    let loadedData: Data? = maybeData.read()
                    let identity = mediaDecodeIdentity(largestRepresentation.resource, representation: CachedScaledImageRepresentation(size: size), data: loadedData)
                    return .single(ImageRenderData(nil, loadedData, true, fullSizeIdentity: identity))
                }
            } else {
                let fetchedThumbnail: Signal<FetchResourceSourceType, FetchResourceError> = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: imageReference.userLocation, userContentType: imageReference.userContentType, reference: imageReference.resourceReference(smallestRepresentation.resource), statsCategory: .image)
                
                let thumbnail = Signal<(Data?, String?), NoError> { subscriber in
                    let fetchedDisposable = fetchedThumbnail.start()
                    let thumbnailDisposable = account.postbox.mediaBox.resourceData(smallestRepresentation.resource, attemptSynchronously: synchronousLoad).start(next: { (next: MediaResourceData) in
                        let data: Data? = !next.complete ? nil : next.read()
                        subscriber.putNext((data, mediaDecodeIdentity(smallestRepresentation.resource, data: data)))
                    }, error: subscriber.putError, completed: subscriber.putCompletion)
                    
                    return ActionDisposable {
                        fetchedDisposable.dispose()
                        thumbnailDisposable.dispose()
                    }
                }
                
                let maybeFullData: Signal<MediaResourceData, NoError>
                
                if largestRepresentation.resource is EncryptedMediaResource {
                    maybeFullData = account.postbox.mediaBox.resourceData(largestRepresentation.resource, attemptSynchronously: synchronousLoad)
                } else {
                    maybeFullData = account.postbox.mediaBox.cachedResourceRepresentation(largestRepresentation.resource, representation: CachedScaledImageRepresentation(size: size), complete: false, attemptSynchronously: synchronousLoad)
                }
                
                let fullSizeData: Signal<ImageRenderData, NoError> = maybeFullData
                    |> map { (next: MediaResourceData) -> ImageRenderData in
                        let data: Data? = !next.complete ? nil : next.read()
                        let identity: String? = largestRepresentation.resource is EncryptedMediaResource ? nil : mediaDecodeIdentity(largestRepresentation.resource, representation: CachedScaledImageRepresentation(size: size), data: data, complete: next.complete)
                        return ImageRenderData(nil, data, next.complete, fullSizeIdentity: identity)
                    }
                
                return thumbnail |> mapToSignal { (pair: (Data?, String?)) -> Signal<ImageRenderData, NoError> in
                    let thumbnailData = pair.0
                    let thumbnailIdentity = pair.1
                    return fullSizeData |> map { (fullData: ImageRenderData) -> ImageRenderData in
                        return ImageRenderData(thumbnailData, fullData.fullSizeData, fullData.fullSizeComplete, thumbnailIdentity: thumbnailIdentity, fullSizeIdentity: fullData.fullSizeIdentity)
                    }
                }
            }
        }
        let signal: Signal<ImageRenderData, NoError> = mapped |> filter { (data: ImageRenderData) -> Bool in
            data.thumbnailData != nil || data.fullSizeData != nil
        }
        
        return signal
    } else {
        return .never()
    }
}

public func chatMessagePhotoThumbnail(account: Account,  imageReference: ImageMediaReference, scale: CGFloat = System.backingScale, synchronousLoad: Bool = false, secureIdAccessContext: SecureIdAccessContext? = nil) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessagePhotoThumbnailDatas(account: account, imageReference: imageReference, synchronousLoad: synchronousLoad, secureIdAccessContext: secureIdAccessContext)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { _, data, completion in
            let inputs = [(data.thumbnailData, data.thumbnailIdentity), (data.fullSizeComplete ? data.fullSizeData : nil, data.fullSizeIdentity)]
            let requests = inputs.compactMap { input -> (Data, ImageDecodeOptions)? in
                guard let bytes = input.0, !bytes.isEmpty else { return nil }
                var options = ImageDecodeOptions(thumbnail: false, transform: false)
                options.sourceIdentity = input.1
                return (bytes, options)
            }
            ImageDecodeClient.shared.prefetchBatch(requests, completion: completion)
        }, execute: { arguments, data in
            return drawChatMessagePhotoThumbnail(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawChatMessagePhotoThumbnail(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

    let fullSizeData = data.fullSizeData
    let thumbnailData = data.thumbnailData
    let fullSizeComplete = data.fullSizeComplete

    let drawingRect = arguments.drawingRect
    var fittedSize = snappedToBoundingSize(arguments.imageSize, arguments)

    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    let fullSizeImage = fullSizeComplete ? fullSizeData.flatMap { decodeFullMediaImage($0, identity: data.fullSizeIdentity) } : nil
    let thumbnailSkipped = thumbnailData != nil && fullSizeImage.map(isOpaque) == true
    let thumbnailImage = thumbnailSkipped ? nil : thumbnailData.flatMap { decodeFullMediaImage($0, identity: data.thumbnailIdentity) }
    guard fullSizeImage != nil || thumbnailImage != nil else { return nil }

    let blurredThumbnailImage = thumbnailImage.flatMap { blurredMediaThumbnail($0, flipped: true, strong: false) }

    context.withFlippedContext(isHighQuality: fullSizeImage != nil, { c in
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
