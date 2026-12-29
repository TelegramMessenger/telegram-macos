import ImageDecodeXPC
import Foundation; import LoomCore
import SwiftSignalKit
import TelegramCore
import LoomUI
import RangeSet
import PlatformServices
import FoundationUtils
import TelegramMediaResources
import TelegramUtils
import TelegramTheme

private func chatMessageFileDatas(account: Account, fileReference: FileMediaReference, pathExtension: String? = nil, progressive: Bool = false, justThumbail: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
    if let smallestRepresentation = firstImageRepresentation(fileReference.media.previewRepresentations) {
        let thumbnailResource = smallestRepresentation.resource
        let fullSizeResource = largestImageRepresentation(fileReference.media.previewRepresentations)?.resource ?? smallestRepresentation.resource
        
        let engine = TelegramEngine(account: account)
        let maybeFullSize: Signal<EngineMediaResource.ResourceData, NoError>
        if let external = fullSizeResource as? ExternalMusicAlbumArtResource {
            maybeFullSize = engine.resources.custom(
                id: fullSizeResource.id.stringRepresentation,
                fetch: EngineMediaResource.Fetch {
                    return fetchExternalMusicAlbumArtResource(engine: engine, file: fileReference, resource: external)
                },
                attemptSynchronously: synchronousLoad
            )

        } else {
            maybeFullSize = engine.resources.data(resource: EngineMediaResource(fullSizeResource), pathExtension: pathExtension, attemptSynchronously: synchronousLoad)
        }
        
        let signal = maybeFullSize |> mapToSignal { maybeData -> Signal<ImageRenderData, NoError> in
            
           if maybeData.isComplete && !justThumbail {
            let fullData = maybeData.read()
            return .single(ImageRenderData(nil, fullData, fullData != nil, fullSizeIdentity: mediaDecodeIdentity(fullSizeResource, data: fullData)))
        } else {
                let fetchedThumbnail = engine.resources.fetch(reference: fileReference.resourceReference(thumbnailResource), userLocation: fileReference.userLocation, userContentType: fileReference.userContentType)
                
                let thumbnail = engine.resources.data(resource: EngineMediaResource(thumbnailResource), pathExtension: pathExtension, attemptSynchronously: synchronousLoad)
                    |> whileFetching(fetchedThumbnail)
                    |> map { next -> (Data?, String?) in
                        let data = next.availableSize == 0 ? nil : next.read()
                        return (data, mediaDecodeIdentity(thumbnailResource, data: data, complete: next.isComplete))
                    }
                
                
                let fullSizeDataAndPath = engine.resources.data(resource: EngineMediaResource(fullSizeResource), incremental: progressive, attemptSynchronously: synchronousLoad) |> map { next -> Data? in
                    return next.availableSize == 0 || !next.isComplete ? nil : next.read()
                }
            
                //TODO
                return thumbnail |> mapToSignal { thumbnailData, thumbnailIdentity in
                    return fullSizeDataAndPath |> take(1) |> map { fullSizeData in
                        return ImageRenderData(thumbnailData, fullSizeData, fullSizeData != nil, thumbnailIdentity: thumbnailIdentity, fullSizeIdentity: mediaDecodeIdentity(fullSizeResource, data: fullSizeData))
                    }
                } |> then(Signal({ subscriber -> Disposable in
                    if !maybeData.isComplete, let fullSizeResource = fullSizeResource as? LocalFileReferenceMediaResource {
                        let data = localFilePhotoData(path: fullSizeResource.localFilePath, justThumbail: justThumbail)
                        subscriber.putNext(ImageRenderData(data.thumbnail, data.fullSize, true))
                    }
                    subscriber.putCompletion()
                    return EmptyDisposable
                }))
            }
            } |> filter({ $0.thumbnailData != nil || $0.fullSizeData != nil })
        
        return signal
    } else {
        return .never()
    }
}

public func putToTemp(image: LoomPixelImage, compress: Bool = true, typeIdentifier: String? = nil) -> Signal<String, NoError> {
    temporaryImageFile {
        if compress { return compressImageToJPEG(image, quality: 0.83).map { ($0, "public.jpeg") } }
        let type = typeIdentifier.map { image.hasFloatComponents ? "public.tiff" : $0 } ?? (image.utType as String?) ?? "public.jpeg"
        return Platform.current.imageData(image, typeIdentifier: type).map { ($0, type) }
    }
}

public func chatMessageImageFile(account: Account, fileReference: FileMediaReference, progressive: Bool = false, scale: CGFloat, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessageFileDatas(account: account, fileReference: fileReference, progressive: progressive, justThumbail: true, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawChatMessageImageFile(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawChatMessageImageFile(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    func decode(_ bytes: Data?, identity: String?, transform: Bool) -> LoomPixelImage? {
        guard let bytes, let source = remoteImageSourceCreateWithData(bytes, sourceIdentity: identity) else { return nil }
        return remoteImageSourceCreateThumbnailAtIndex(source, 0, [RemoteImageOption.transform: transform])
            ?? (transform ? nil : remoteImageSourceCreateImageAtIndex(source, 0, nil))
    }
    let image = decode(data.fullSizeData, identity: data.fullSizeIdentity, transform: false)
    let blurred = image == nil ? decode(data.thumbnailData, identity: data.thumbnailIdentity, transform: true).flatMap { blurredMediaThumbnail($0, strong: false) } : nil
    let rect = arguments.centered(arguments.mediaSize, scale: scale)
    return arguments.layered(scale: scale, rect: rect, blurred: blurred, image: image, isHighQuality: data.fullSizeData != nil, quality: arguments.emptyColor == nil ? .medium : .automatic, blend: .normal) { drawing in
        if arguments.underfills { drawing.fill(arguments.drawingRect, theme.colors.transparentBackground) }
        if image != nil, arguments.emptyColor == nil { drawing.fill(rect, theme.colors.transparentBackground) }
    }
}

public func instantPageImageFile(account: Account, fileReference: FileMediaReference, scale: CGFloat) -> Signal<ImageDataTransformation, NoError> {
    return chatMessageFileDatas(account: account, fileReference: fileReference, progressive: false)
        |> map { data in
            return ImageDataTransformation(data: data, execute: { arguments, data in
                return drawInstantPageImageFile(arguments: arguments, data: data, scale: scale)
            })
    }
}

func drawInstantPageImageFile(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    assert(!Thread.isMainThread)
    let size = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    let limit = Int(exactly: (max(size.width, size.height) * scale).rounded(.up)).flatMap { $0 > 0 ? $0 : nil }
    let image = data.fullSizeData.flatMap { bytes in limit.flatMap { isolatedCGImage(data: bytes, maxPixelSize: $0, sourceIdentity: data.fullSizeIdentity) } }
    let rect = arguments.centered(size, scale: scale)
    return arguments.picture(scale: scale) { drawing in
        guard let image else { return }
        if case let .color(color)? = arguments.emptyColor, isDarkTemplate(image) {
            drawing.isolated {
                $0.mirror(vertically: true, about: CGPoint(x: rect.midX, y: rect.midY))
                $0.clip(to: rect, mask: image, quality: .medium)
                $0.fill(rect, color)
            }
        } else {
            drawing.draw(image, in: rect, quality: .medium)
        }
    }
}

private func isDarkTemplate(_ image: LoomPixelImage) -> Bool {
    guard image.isByteRGBA else { return false }
    let scale = min(1, 128 / CGFloat(min(image.width, image.height)))
    let size = CGSize(width: max(1, floor(CGFloat(image.width) * scale)), height: max(1, floor(CGFloat(image.height) * scale)))
    guard let sample = image.redrawn(size), let bytes = sample.bytes else { return false }
    var visible = 0, dark = 0, transparent = false
    for row in 0 ..< sample.height {
        let start = row * sample.bytesPerRow
        for i in stride(from: start, to: start + sample.width * 4, by: 4) {
            let alpha = Int(bytes[i + 3])
            if alpha < 255 { transparent = true }
            guard alpha > 0 else { continue }
            visible += 1
            let high = Int(max(bytes[i], bytes[i + 1], bytes[i + 2]))
            let low = Int(min(bytes[i], bytes[i + 1], bytes[i + 2]))
            if high * 4 < alpha && (high == 0 || 10 * (high - low) < high) { dark += 1 }
        }
    }
    return transparent && dark * 100 > visible * 85
}
