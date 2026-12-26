import ImageDecodeXPC
import Foundation
import SwiftSignalKit
import TelegramCore
import FastBlur
import Postbox
import LoomCore; import LoomUI; import Colors
import RangeSet
import FoundationUtils
import TelegramMediaResources
import TelegramUtils
import TelegramTheme

private final class ProgressiveEmissionState {
    private let lock = NSLock()
    private var imageBytes: Int = 0
    private var miniThumbnail: Bool = false

    func shouldEmitImage(byteCount: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard byteCount > imageBytes else {
            return false
        }
        imageBytes = byteCount
        return true
    }

    func shouldEmitMiniThumbnail() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if miniThumbnail {
            return false
        }
        miniThumbnail = true
        return true
    }
}

public func chatMessagePhotoDatas(postbox: Postbox, imageReference: ImageMediaReference, fullRepresentationSize: CGSize = CGSize(width: 1280.0, height: 1280.0), autoFetchFullSize: Bool = false, tryAdditionalRepresentations: Bool = false, synchronousLoad: Bool = false, peer: Peer? = nil, useMiniThumbnailIfAvailable: Bool = false, onlyThumbnail: Bool = false) -> Signal<ImageRenderData, NoError> {
    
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
                            let isComplete = isLastSize || (size == largestByteSize && Int64(data.count) >= size)
                            if emission.shouldEmitImage(byteCount: data.count) {
                                subscriber.putNext(ImageRenderData(nil, data, isComplete, fullSizeIdentity: mediaDecodeIdentity(progressiveRepresentation.resource, data: data, complete: Int64(data.count) >= size)))
                                if isComplete {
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
                    let loadedData = maybeData.read()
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
                                } else if !onlyThumbnail {
                                    subscriber.putNext((nil, nil))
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

                    if onlyThumbnail {
                        return thumbnail |> map { data, identity in
                            ImageRenderData(data, nil, false, thumbnailIdentity: identity)
                        }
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

                    return combineLatest(thumbnail, fullSizeData) |> map { thumbnail, full in
                        ImageRenderData(thumbnail.0, full.fullSizeData, full.fullSizeComplete, thumbnailIdentity: thumbnail.1, fullSizeIdentity: full.fullSizeIdentity)
                    }
                }
            }

        return signal |> distinctUntilChanged(isEqual: { lhs, rhs in
            lhs.thumbnailData == nil && lhs.fullSizeData == nil && rhs.thumbnailData == nil && rhs.fullSizeData == nil
        })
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

private func galleryViewerImage(_ data: Data, identity: String?, maxPixelSize: CGFloat) -> LoomPixelImage? {
    guard var options = ImageDecodeOptions(displayThumbnail: maxPixelSize, colorSpace: currentDisplayColorSpace(.viewer) ?? deviceColorSpace) else {
        return nil
    }
    options.sourceIdentity = identity
    return ImageDecodeClient.shared.decodeSynchronously(data, options: options)?.image
}

func drawGalleryPhoto(_ image: LoomPixelImage?, size: CGSize, drawChessboard: Bool) -> LoomPixelImage? {
    if !drawChessboard, let image, image.size == size, currentDisplayColorSpace(.viewer) == nil, image.isDeviceBGRA {
        return image
    }
    guard size.width > 0, size.height > 0 else { return nil }
    var drawing = LoomPictureDrawing(size: size)
    if drawChessboard || image == nil { drawing.fill(size.bounds, theme.colors.transparentBackground) }
    if let image { drawing.draw(image, in: size.bounds) }
    return drawing.render()?.displayImage(target: .viewer)
}

public func chatGalleryPhoto(account: Account, imageReference: ImageMediaReference, toRepresentationSize: NSSize = NSMakeSize(1280, 1280), peer: Peer? = nil, scale: CGFloat, synchronousLoad: Bool = false, drawChessboard: Bool = true) -> Signal<(TransformImageArguments) -> LoomPixelImage?, NoError> {
    let signal = chatMessagePhotoDatas(postbox: account.postbox, imageReference: imageReference, fullRepresentationSize: toRepresentationSize, synchronousLoad: synchronousLoad, peer: peer)
    return signal |> map { data in
        return { arguments in
            let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
            if let fullSizeData = data.fullSizeData {
                let maxPixelSize = min(max(fittedSize.width * scale, fittedSize.height * scale), CGFloat(ImageDecodeLimits.maximumSide))
                let decoded = galleryViewerImage(fullSizeData, identity: data.fullSizeIdentity, maxPixelSize: maxPixelSize)
                if let decoded, decoded.isOpaque { return decoded }
                if let image = decoded ?? decodeMediaImage(fullSizeData, identity: data.fullSizeIdentity, complete: true, maxPixelSize: maxPixelSize, transform: true) {
                    return drawGalleryPhoto(image, size: image.size, drawChessboard: drawChessboard)
                }
            }
            let thumbnail = data.thumbnailData.flatMap { decodeMediaImage($0, identity: data.thumbnailIdentity, complete: true, maxPixelSize: 150, transform: true) }
            let blurred = thumbnail.flatMap { blurredMediaThumbnail($0, strong: true) }
            return drawGalleryPhoto(blurred, size: fittedSize, drawChessboard: false)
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
    let isOriginal = imageReference.media.representations.last?.resource is LocalFileReferenceMediaResource
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            prefetchMediaImages(data, fittedSize: arguments.mediaSize, scale: scale, transform: isOriginal, includeThumbnail: prefetchNeedsThumbnail(data, arguments), completion: completion)
        }, execute: { arguments, data in
            return drawChatMessagePhoto(arguments: arguments, data: data, scale: scale, isOriginal: isOriginal)
        })
    }
}

func drawChatMessagePhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, isOriginal: Bool = false) -> LoomPicture? {
    let size = arguments.mediaSize
    let image = isOriginal ? decodeOriginalImage(data, maxPixelSize: max(size.width, size.height) * scale) : decodeDisplayImage(data, fitting: size, scale: scale)
    let covered = data.fullSizeComplete && image.map { isOriginal || $0.isOpaque } == true
    let thumbnail = covered && !arguments.blursBackground ? nil : decodeMediaThumbnail(data.thumbnailData, identity: data.thumbnailIdentity)
    guard image != nil || thumbnail != nil else { return nil }
    let blurred = covered ? nil : thumbnail.flatMap { thumbnail -> LoomPixelImage? in
        let small = thumbnail.size.aspectFitted(size.fitted(CGSize(width: 90, height: 90)))
        let side = max(150, floor(arguments.drawingSize.width * 0.5))
        let blurred = blurredMediaImage(thumbnail, size: small, strong: true, quality: .automatic)
        return side > small.width ? blurred.flatMap { blurredMediaImage($0, size: CGSize(width: side, height: side), strong: false, quality: .automatic) } : blurred
    }
    return arguments.layered(scale: scale, rect: arguments.centered(size, scale: scale), blurred: blurred, image: image,
                             isHighQuality: data.fullSizeComplete && image != nil, quality: data.fullSizeComplete ? .low : .medium) { drawing in
        arguments.drawBackdrop(thumbnail ?? image, in: &drawing)
    }
}

public func chatMessageWebFilePhoto(account: Account, photo: TelegramMediaWebFile, scale:CGFloat, useActualDimensions: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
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

func drawChatMessageWebFilePhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, useActualDimensions: Bool) -> LoomPicture? {
    var size = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    if useActualDimensions, data.fullSizeComplete, let bytes = data.fullSizeData, !bytes.isEmpty, bytes.count <= ImageDecodeLimits.maximumInputBytes,
       let probe = ImageDecodeClient.shared.decodeSynchronously(bytes, options: ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true)),
       probe.originalSize.width > 0, probe.originalSize.height > 0 {
        size = probe.originalSize.aspectFilled(arguments.boundingSize)
    }
    let image = decodeDisplayImage(data, fitting: size, scale: scale)
    if useActualDimensions, let image { size = image.size.aspectFilled(arguments.boundingSize) }
    return arguments.layered(scale: scale, rect: arguments.centered(size, scale: scale), blurred: nil, image: image,
                             isHighQuality: data.fullSizeComplete && image != nil, quality: data.fullSizeComplete ? .low : .medium) { drawing in
        if arguments.boundingSize != arguments.imageSize { drawing.fill(arguments.drawingRect, blend: .copy) }
    }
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

public func chatWebpageSnippetPhoto(account: Account, imageReference: ImageMediaReference, scale:CGFloat, small:Bool, synchronousLoad: Bool = false, autoFetchFullSize: Bool = true, applyOrientation: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let fullRepresentationSize = small ? CGSize(width: 240.0, height: 240.0) : CGSize(width: 1280.0, height: 1280.0)
    let signal = chatMessagePhotoDatas(postbox: account.postbox, imageReference: imageReference, fullRepresentationSize: fullRepresentationSize, autoFetchFullSize: autoFetchFullSize, synchronousLoad: synchronousLoad)
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            prefetchMediaImages(data, fittedSize: arguments.mediaSize, scale: scale, transform: applyOrientation, includeThumbnail: prefetchNeedsThumbnail(data, arguments), completion: completion)
        }, execute: { arguments, data in
            return drawChatWebpageSnippetPhoto(arguments: arguments, data: data, scale: scale, applyOrientation: applyOrientation)
        })
    }
}

func drawChatWebpageSnippetPhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, applyOrientation: Bool) -> LoomPicture? {
    var size = arguments.mediaSize
    let image = decodeDisplayImage(data, fitting: size, scale: scale, transform: data.fullSizeComplete && applyOrientation)
    if let image, arguments.resizeMode == .none { size = image.backingSize.aspectFilled(arguments.boundingSize) }
    let covered = data.fullSizeComplete && image.map(\.isOpaque) == true && !arguments.blursBackground
    let thumbnail = covered ? nil : decodeMediaThumbnail(data.thumbnailData, identity: data.thumbnailIdentity)
    let blurred = thumbnail.flatMap { blurredMediaThumbnail($0, strong: true) }
    return arguments.layered(scale: scale, rect: arguments.centered(size, scale: scale), blurred: blurred, image: image, isHighQuality: data.fullSizeComplete && image != nil,
                             coversThumbnail: covered && data.thumbnailData != nil) { drawing in
        let gray = theme.colors.grayForeground.cgColor
        let isEmpty = arguments.boundingSize == arguments.imageSize ? blurred == nil && image == nil : arguments.resizeMode == .none
        if isEmpty { drawing.fill(arguments.drawingRect, gray, blend: .copy) } else { arguments.drawBackdrop(thumbnail ?? image, strong: false, fallback: gray, in: &drawing) }
    }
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

func drawMediaGridMessagePhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, drawsPlaceholder: Bool = true) -> LoomPicture? {
    assert(!Thread.isMainThread)
    let size = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    let image = decodeDisplayImage(data, fitting: size, scale: scale)
    let covered = data.fullSizeComplete && image.map(\.isOpaque) == true
    let blurred = covered ? nil : decodeMediaThumbnail(data.thumbnailData, identity: data.thumbnailIdentity).flatMap { blurredMediaThumbnail($0, strong: true) }
    guard drawsPlaceholder || image != nil || blurred != nil else { return nil }
    return arguments.layered(scale: scale, rect: arguments.centered(size, scale: scale), blurred: blurred, image: image, isHighQuality: data.fullSizeComplete && image != nil,
                             coversThumbnail: covered && data.thumbnailData != nil) { drawing in
        if arguments.boundingSize != arguments.imageSize || image == nil && blurred == nil { drawing.fill(arguments.drawingRect, blend: .copy) }
    }
}

public func chatSecretPhoto(account: Account, imageReference: ImageMediaReference, scale:CGFloat, synchronousLoad: Bool = false, onlyThumbnail: Bool = true) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessagePhotoDatas(postbox: account.postbox, imageReference: imageReference, fullRepresentationSize: NSMakeSize(100, 100), synchronousLoad: synchronousLoad, useMiniThumbnailIfAvailable: true, onlyThumbnail: onlyThumbnail)
    let isOriginal = imageReference.media.representations.last?.resource is LocalFileReferenceMediaResource
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawChatSecretPhoto(arguments: arguments, data: data, scale: scale, onlyThumbnail: onlyThumbnail, isOriginal: isOriginal)
        })
    }
}

func drawChatSecretPhoto(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, onlyThumbnail: Bool, isOriginal: Bool = false) -> LoomPicture? {
    let usesFullSize = data.fullSizeComplete && (!onlyThumbnail || data.thumbnailData == nil)
    let original = isOriginal ? decodeOriginalImage(data, maxPixelSize: 320).flatMap(concealedMediaImage) : nil
    return drawConcealedMedia(original ?? (usesFullSize ? concealedMediaImage(data.fullSizeData, identity: data.fullSizeIdentity) : nil) ?? concealedMediaImage(data.thumbnailData, identity: data.thumbnailIdentity),
                              size: snappedToBoundingSize(arguments.imageSize, arguments), arguments: arguments, scale: scale)
}

func drawConcealedMedia(_ image: LoomPixelImage?, size: CGSize, arguments: TransformImageArguments, scale: CGFloat) -> LoomPicture? {
    arguments.layered(scale: scale, rect: arguments.centered(size, scale: scale), blurred: image, image: nil, isHighQuality: true) { drawing in
        if arguments.underfills { drawing.fill(arguments.drawingRect, blend: .copy) }
    }
}

private func chatMessagePhotoThumbnailDatas(account: Account, imageReference: ImageMediaReference, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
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
                let loadedData: Data? = maybeData.read()
                let identity = mediaDecodeIdentity(largestRepresentation.resource, representation: CachedScaledImageRepresentation(size: size), data: loadedData)
                return .single(ImageRenderData(nil, loadedData, true, fullSizeIdentity: identity))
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
                        if !next.complete {
                            return ImageRenderData(nil, nil, false)
                        }
                        let data: Data? = next.read()
                        let identity: String? = largestRepresentation.resource is EncryptedMediaResource ? nil : mediaDecodeIdentity(largestRepresentation.resource, representation: CachedScaledImageRepresentation(size: size), data: data, complete: true)
                        return ImageRenderData(nil, data, true, fullSizeIdentity: identity)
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

public func chatMessagePhotoThumbnail(account: Account,  imageReference: ImageMediaReference, scale: CGFloat = System.backingScale, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessagePhotoThumbnailDatas(account: account, imageReference: imageReference, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, prepare: { _, data, completion in
            let needsThumbnail = !(data.fullSizeComplete && data.fullSizeData != nil)
            let inputs = [(needsThumbnail ? data.thumbnailData : nil, data.thumbnailIdentity), (data.fullSizeComplete ? data.fullSizeData : nil, data.fullSizeIdentity)]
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

func drawChatMessagePhotoThumbnail(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    let image = data.fullSizeComplete ? data.fullSizeData.flatMap { decodeFullMediaImage($0, identity: data.fullSizeIdentity) } : nil
    let covered = image.map(\.isOpaque) == true
    let thumbnail = covered ? nil : data.thumbnailData.flatMap { decodeFullMediaImage($0, identity: data.thumbnailIdentity) }
    guard image != nil || thumbnail != nil else { return nil }
    return drawMediaThumbnail(thumbnail, image: image, isHighQuality: image != nil, coversThumbnail: covered && data.thumbnailData != nil, arguments: arguments, scale: scale)
}

public func drawMediaThumbnail(_ thumbnail: LoomPixelImage?, image: LoomPixelImage?, isHighQuality: Bool, coversThumbnail: Bool = false, arguments: TransformImageArguments, scale: CGFloat) -> LoomPicture? {
    arguments.layered(scale: scale, rect: arguments.centered(snappedToBoundingSize(arguments.imageSize, arguments), scale: scale),
                      blurred: thumbnail.flatMap { blurredMediaThumbnail($0, strong: false) }, image: image, isHighQuality: isHighQuality, coversThumbnail: coversThumbnail) { drawing in
        if arguments.underfills { drawing.fill(arguments.drawingRect, blend: .copy) }
    }
}

func blurredMediaImage(_ image: LoomPixelImage, size: CGSize, strong: Bool, quality: LoomPictureDrawing.Quality = .none) -> LoomPixelImage? {
    var drawing = LoomPictureDrawing(size: size)
    drawing.draw(image, in: size.bounds, quality: quality)
    let blur = strong ? telegramFastBlurMore : telegramFastBlur
    return drawing.image { pixels, _, _, bytesPerRow in blur(Int32(size.width), Int32(size.height), Int32(bytesPerRow), &pixels) }
}

func blurredMediaThumbnail(_ image: LoomPixelImage, strong: Bool) -> LoomPixelImage? {
    blurredMediaImage(image, size: image.size.aspectFitted(CGSize(width: 150, height: 150)), strong: strong)
}

func concealedMediaImage(_ data: Data?, identity: String? = nil) -> LoomPixelImage? {
    data.flatMap { decodeFullMediaImage($0, identity: identity) }.flatMap(concealedMediaImage)
}

private func concealedMediaImage(_ image: LoomPixelImage) -> LoomPixelImage? {
    blurredMediaImage(image, size: image.size.aspectFilled(CGSize(width: 20, height: 20)), strong: false)
        .flatMap { blurredMediaImage($0, size: image.size.aspectFitted(CGSize(width: 100, height: 100)), strong: false) }
}

public extension TransformImageArguments {
    var mediaSize: CGSize {
        let filled = imageSize.aspectFilled(boundingSize)
        return resizeMode == .none ? filled : filled.fitted(imageSize)
    }

    var underfills: Bool { imageSize.width < boundingSize.width || imageSize.height < boundingSize.height }

    var blursBackground: Bool { boundingSize != imageSize && resizeMode == .blurBackground }

    func centered(_ size: CGSize, scale: CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: floorToScreenPixels(scale, (boundingSize.width - size.width) / 2), y: floorToScreenPixels(scale, (boundingSize.height - size.height) / 2)), size: size)
    }

    var fillsBackdrop: Bool {
        guard boundingSize != imageSize else { return false }
        switch resizeMode {
        case .blurBackground, .fill, .fillTransparent: return true
        case .none, .imageColor: return false
        }
    }

    func picture(scale: CGFloat, isHighQuality: Bool = true, _ draw: (inout LoomPictureDrawing) -> Void) -> LoomPicture? {
        var drawing = LoomPictureDrawing(size: drawingSize, scale: scale.isZero ? System.backingScale : scale)
        drawing.isHighQuality = isHighQuality
        drawing.isolated(draw)
        drawing.cutCorners(self)
        return drawing.render()
    }

    func layered(scale: CGFloat, rect: CGRect, blurred: LoomPixelImage?, image: LoomPixelImage?, isHighQuality: Bool, quality: LoomPictureDrawing.Quality = .medium, coversThumbnail: Bool = false,
                 blend: LoomPictureDrawing.Blend = .copy, background: (inout LoomPictureDrawing) -> Void) -> LoomPicture? {
        picture(scale: scale, isHighQuality: isHighQuality) { drawing in
            background(&drawing)
            if let blurred { drawing.draw(blurred, in: rect, quality: .low, blend: blend) }
            if let image { drawing.draw(image, in: rect, quality: quality, blend: blurred == nil && !coversThumbnail ? blend : .normal) }
        }
    }

    func drawBackdrop(_ source: LoomPixelImage?, strong: Bool = true, fallback: LoomColor? = nil, in drawing: inout LoomPictureDrawing) {
        guard fillsBackdrop else { return }
        switch resizeMode {
        case .blurBackground:
            guard let source, let blurred = blurredMediaImage(source, size: source.size.aspectFitted(CGSize(width: 74, height: 74)), strong: strong) else {
                drawing.fill(drawingRect, fallback, blend: .copy)
                return
            }
            let filled = source.size.aspectFilled(boundingSize)
            drawing.draw(blurred, in: CGRect(origin: CGPoint(x: (boundingSize.width - filled.width) / 2, y: (boundingSize.height - filled.height) / 2), size: filled), quality: strong ? .medium : .low, blend: .copy)
            drawing.fill(drawingRect, theme.colors.background.withAlphaComponent(0.5).cgColor)
        case let .fill(color):
            drawing.fill(drawingRect, color, blend: .copy)
        case .fillTransparent:
            drawing.fill(drawingRect, theme.colors.transparentBackground, blend: .copy)
        case .none, .imageColor:
            break
        }
    }
}
