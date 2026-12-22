import ImageDecodeXPC
import CoreServices; import Foundation; import LoomCore
import SwiftSignalKit
import TelegramCore
import ObjcUtils
import Postbox
import LoomUI
import RangeSet
import ImageIO
import FoundationUtils
import TelegramMediaResources
import TelegramUtils
import TelegramTheme

private func chatMessageFileDatas(account: Account, fileReference: FileMediaReference, pathExtension: String? = nil, progressive: Bool = false, justThumbail: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
    if let smallestRepresentation = firstImageRepresentation(fileReference.media.previewRepresentations) {
        let thumbnailResource = smallestRepresentation.resource
        let fullSizeResource = largestImageRepresentation(fileReference.media.previewRepresentations)?.resource ?? smallestRepresentation.resource
        
        let maybeFullSize: Signal<MediaResourceData, NoError>
        if let external = fullSizeResource as? ExternalMusicAlbumArtResource {
            let engine = TelegramEngine(account: account)
            
            maybeFullSize = engine.resources.custom(
                id: fullSizeResource.id.stringRepresentation,
                fetch: EngineMediaResource.Fetch {
                    return fetchExternalMusicAlbumArtResource(engine: engine, file: fileReference, resource: external)
                },
                attemptSynchronously: synchronousLoad
            ) |> map {
                $0.mediaResourceData
            }

        } else {
            maybeFullSize = account.postbox.mediaBox.resourceData(fullSizeResource, pathExtension: pathExtension, attemptSynchronously: synchronousLoad)
        }
        
        let signal = maybeFullSize |> mapToSignal { maybeData -> Signal<ImageRenderData, NoError> in
            
           if maybeData.complete && !justThumbail {
            let fullData = maybeData.read()
            return .single(ImageRenderData(nil, fullData, fullData != nil, fullSizeIdentity: mediaDecodeIdentity(fullSizeResource, data: fullData)))
        } else {
                let fetchedThumbnail = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(thumbnailResource))
                
                let thumbnail = Signal<(Data?, String?), NoError> { subscriber in
                    let fetchedDisposable = fetchedThumbnail.start()
                    let thumbnailDisposable = account.postbox.mediaBox.resourceData(thumbnailResource, pathExtension: pathExtension, attemptSynchronously: synchronousLoad).start(next: { next in
                        let data = next.size == 0 ? nil : next.read()
                        subscriber.putNext((data, mediaDecodeIdentity(thumbnailResource, data: data, complete: next.complete)))
                    }, error: subscriber.putError, completed: subscriber.putCompletion)
                    
                    return ActionDisposable {
                        fetchedDisposable.dispose()
                        thumbnailDisposable.dispose()
                    }
                }
                
                
                let fullSizeDataAndPath = account.postbox.mediaBox.resourceData(fullSizeResource, option: !progressive ? .complete(waitUntilFetchStatus: false) : .incremental(waitUntilFetchStatus: false), attemptSynchronously: synchronousLoad) |> map { next -> Data? in
                    return next.size == 0 || !next.complete ? nil : next.read()
                }
            
                //TODO
                return thumbnail |> mapToSignal { thumbnailData, thumbnailIdentity in
                    return fullSizeDataAndPath |> take(1) |> map { fullSizeData in
                        return ImageRenderData(thumbnailData, fullSizeData, fullSizeData != nil, thumbnailIdentity: thumbnailIdentity, fullSizeIdentity: mediaDecodeIdentity(fullSizeResource, data: fullSizeData))
                    }
                } |> then(Signal({ subscriber -> Disposable in
                    if !maybeData.complete, let fullSizeResource = fullSizeResource as? LocalFileReferenceMediaResource {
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
    return Signal { (subscriber) in

        
        if compress {
            if let data = compressImageToJPEG(image, quality: compress ? 0.83 : 1.0) {
                let path = NSTemporaryDirectory() + "tg_image_\(arc4random()).jpeg"
                try? data.write(to: URL(fileURLWithPath: path))
                subscriber.putNext(path)
            }
        } else {
            
            var utType = typeIdentifier.map { $0 as CFString } ?? image.utType ?? kUTTypeJPEG
            if typeIdentifier != nil, image.bitmapInfo.contains(.floatComponents) {
                utType = kUTTypeTIFF
            }
                        
            //let ext = UTType(utType as String)?.preferredFilenameExtension ?? (utType as String).nsstring.pathExtension
            
            let ext = (UTTypeCopyPreferredTagWithClass(utType, kUTTagClassFilenameExtension)?.takeRetainedValue() as? String) ?? (utType as String).nsstring.pathExtension
            
            let path = NSTemporaryDirectory() + "tg_image_\(arc4random()).\(ext)"
            let options = NSMutableDictionary()
            let mutableData: CFMutableData = NSMutableData() as CFMutableData
            
            
            if let colorDestination = CGImageDestinationCreateWithData(mutableData, utType, 1, nil) {
                CGImageDestinationAddImage(colorDestination, image, options as CFDictionary)
                if CGImageDestinationFinalize(colorDestination) {
                    try? (mutableData as Data).write(to: URL(fileURLWithPath: path))
                    subscriber.putNext(path)
                }
            }
        }
        
        subscriber.putCompletion()
        
        return EmptyDisposable
    } |> runOn(resourcesQueue)
}

public func chatMessageImageFile(account: Account, fileReference: FileMediaReference, progressive: Bool = false, scale: CGFloat, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessageFileDatas(account: account, fileReference: fileReference, progressive: progressive, justThumbail: true, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawChatMessageImageFile(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawChatMessageImageFile(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> CGContext? {
    func decode(_ bytes: Data?, identity: String?, transform: Bool) -> CGImage? {
        guard let bytes, let source = remoteImageSourceCreateWithData(bytes as CFData, nil, sourceIdentity: identity) else { return nil }
        return remoteImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailWithTransform: transform] as CFDictionary)
            ?? (transform ? nil : remoteImageSourceCreateImageAtIndex(source, 0, nil))
    }
    let image = decode(data.fullSizeData, identity: data.fullSizeIdentity, transform: false)
    let blurred = image == nil ? decode(data.thumbnailData, identity: data.thumbnailIdentity, transform: true).flatMap { blurredMediaThumbnail($0, strong: false) } : nil
    let rect = arguments.centered(arguments.mediaSize, scale: scale)
    return arguments.layered(scale: scale, rect: rect, blurred: blurred, image: image, isHighQuality: data.fullSizeData != nil, quality: arguments.emptyColor == nil ? .medium : .default) { context in
        context.setBlendMode(.normal)
        context.setFillColor(theme.colors.transparentBackground)
        if arguments.underfills { context.fill(arguments.drawingRect) }
        if image != nil, arguments.emptyColor == nil { context.fill(rect) }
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

func drawInstantPageImageFile(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> CGContext? {
    assert(!Thread.isMainThread)
    let size = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
    let limit = Int(exactly: (max(size.width, size.height) * scale).rounded(.up)).flatMap { $0 > 0 ? $0 : nil }
    let image = data.fullSizeData.flatMap { bytes in limit.flatMap { isolatedCGImage(data: bytes, maxPixelSize: $0, sourceIdentity: data.fullSizeIdentity) } }
    let rect = arguments.centered(size, scale: scale)
    return arguments.bitmap(scale: scale) { context in
        guard let image else { return }
        context.interpolationQuality = .medium
        if case let .color(color)? = arguments.emptyColor, isDarkTemplate(image) {
            context.saveGState()
            context.translateBy(x: 0, y: rect.midY * 2)
            context.scaleBy(x: 1, y: -1)
            context.clip(to: rect, mask: image)
            context.setFillColor(color)
            context.fill(rect)
            context.restoreGState()
        } else {
            context.draw(image, in: rect)
        }
    }
}

private func isDarkTemplate(_ image: CGImage) -> Bool {
    guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
          [.first, .last, .premultipliedFirst, .premultipliedLast].contains(image.alphaInfo) else { return false }
    let scale = min(1, 128 / CGFloat(min(image.width, image.height)))
    let size = CGSize(width: max(1, floor(CGFloat(image.width) * scale)), height: max(1, floor(CGFloat(image.height) * scale)))
    guard let sample = LoomRaster.image(in: size.bounds, scale: 1, flipped: false, space: deviceColorSpace, draw: { $0.draw(image, in: size.bounds) }),
          let bytes = sample.dataProvider?.data as Data?, bytes.count >= sample.bytesPerRow * sample.height else { return false }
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
