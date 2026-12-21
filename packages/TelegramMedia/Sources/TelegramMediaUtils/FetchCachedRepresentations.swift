import TelegramMediaImages
import ImageDecodeXPC
import Cocoa
import TelegramCore
import ApiCredentials
import Postbox
import SwiftSignalKit
import LoomAppKit
import LottiePlayer

import FoundationUtils
import TelegramMediaResources
import TelegramUtils
import TelegramTheme
import ImageIO
import CoreMedia
import AVFoundation

internal func renderLottieFrameImage(renderer: MediaLottieRenderer, frame: Int32, size: NSSize, scale: CGFloat) -> CGImage? {
    guard size.width > 0, size.height > 0, scale > 0 else {
        return nil
    }
    let width = Int(max(size.width, 1) * scale)
    let height = Int(max(size.height, 1) * scale)
    guard width > 0, height > 0, let rowWidth = Int32(exactly: width), let rowCount = Int32(exactly: height) else {
        return nil
    }
    let bytesPerRow = LoomBitmap.rowBytes(width)
    guard let rowBytes = Int32(exactly: bytesPerRow) else {
        return nil
    }
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    guard renderer.renderFrameIfPossible(frame, &pixels, rowWidth, rowCount, rowBytes) else {
        return nil
    }
    return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: bytesPerRow, space: deviceColorSpace)
}

internal func writeCachedImage(_ image: CGImage, to url: URL, type: CFString, quality: Float, properties: CFDictionary? = [:] as CFDictionary) -> Bool {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
        return false
    }
    CGImageDestinationSetProperties(destination, properties)
    let options = NSMutableDictionary()
    options.setObject(quality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
    CGImageDestinationAddImage(destination, image, options as CFDictionary)
    if CGImageDestinationFinalize(destination) {
        return true
    }
    try? FileManager.default.removeItem(at: url)
    return false
}

internal func writeCachedImageFile(_ image: CGImage, directory: String = NSTemporaryDirectory(), type: CFString, quality: Float, properties: CFDictionary? = [:] as CFDictionary) -> String? {
    let path = directory + "\(arc4random64())"
    return writeCachedImage(image, to: URL(fileURLWithPath: path), type: type, quality: quality, properties: properties) ? path : nil
}

public func makeLottieImage(from zippedData: Data,
                     key _: String,
                     size: NSSize = NSMakeSize(512, 512),
                     scale: CGFloat = 2.0,
                     maxUnzip: UInt32 = 8 * 1024 * 1024) -> NSImage? {
    guard size.width > 0, size.height > 0, scale > 0 else {
        return nil
    }
    return autoreleasepool {
        guard let renderer = MediaRenderHooks.shared.makeLottieRendererFromData(zippedData, nil, Int(maxUnzip)) else { return nil }
        guard let image = renderLottieFrameImage(renderer: renderer, frame: 0, size: size, scale: scale) else {
            return nil
        }
        return NSImage(cgImage: image, size: size)
    }
}

private let stickerRepresentationQueue = Queue(queue: ImageDecodeClient.stickerRepresentationQueue)


private let cacheThreadPool = ThreadPool(threadCount: 1, threadPriority: 0.1)


public func fetchCachedResourceRepresentation(account: Account, resource: MediaResource, representation: CachedMediaResourceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    if let representation = representation as? CachedStickerAJpegRepresentation {
        return fetchCachedStickerAJpegRepresentation(account: account, resource: resource, representation: representation)
    } else if let representation = representation as? CachedAnimatedStickerRepresentation {
        return fetchCachedAnimatedStickerRepresentation(account: account, resource: resource, representation: representation)
    } else if let representation = representation as? CachedScaledImageRepresentation {
        return fetchCachedScaledImageRepresentation(account: account, resource: resource, representation: representation)
    } else if representation is CachedVideoFirstFrameRepresentation {
        let fromResource = account.postbox.mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false))
            |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                if data.complete {
                    return fetchCachedVideoFirstFrameRepresentation(resource: resource, resourceData: data)
                        |> `catch` { _ -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                            return .complete()
                    }
                } else if let size = resource.size, size > 0 {
                    return videoFirstFrameData(account: account, resource: resource, chunkSize: min(size, 192 * 1024))
                } else {
                    return .complete()
                }
        }
        if let resource = resource as? LocalFileVideoMediaResource, let info = PendingVideoRenders.shared.info(for: resource.path) {
            return Signal<Data?, NoError> { subscriber in
                subscriber.putNext(info.frame)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            |> runOn(cacheThreadPool)
            |> mapToSignal { frame -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                if let frame = frame {
                    let file = TempBox.shared.tempFile(fileName: "frame.jpg")
                    if (try? frame.write(to: URL(fileURLWithPath: file.path))) != nil {
                        return .single(.tempFile(file))
                    }
                    TempBox.shared.dispose(file)
                }
                return fromResource
            }
        }
        return fromResource
    } else if let representation = representation as? CachedScaledVideoFirstFrameRepresentation {
        return fetchCachedScaledVideoFirstFrameRepresentation(account: account, resource: resource, representation: representation)
    } else if let representation = representation as? CachedDiceRepresentation {
        return MediaRenderHooks.shared.interactiveSymbolData(representation.emoji, false) |> map { values -> (String, Data?, TelegramMediaFile)? in
            for value in values {
                if value.0.withoutColorizer == representation.value {
                    return value
                }
            }
            return nil
        } |> filter { $0?.1 != nil } |> mapToSignal { data in
            return fetchCachedDiceRepresentation(data: data!.1!, representation: representation)
        }
    } else if let representation = representation as? CachedSlotMachineRepresentation {
        return MediaRenderHooks.shared.interactiveSymbolData(slotsEmoji, false) |> filter { $0.count >= 21 } |> map { values -> [(Data?, Int32)] in
            var required: [(Data?, Int32)] = []
            required.append((values[1].1, 1))
            switch representation.value.left {
            case .rolling:
                required.append((values[representation.value.packIndex[0]].1, 1))
            default:
                required.append((values[representation.value.packIndex[0]].1, .max))
            }
            switch representation.value.center {
            case .rolling:
                required.append((values[representation.value.packIndex[1]].1, 1))
            default:
                required.append((values[representation.value.packIndex[1]].1, .max))
            }
            switch representation.value.right {
            case .rolling:
                required.append((values[representation.value.packIndex[2]].1, 1))
            default:
                required.append((values[representation.value.packIndex[2]].1, .max))
            }
            required.append((values[2].1, 1))
            return required
        } |> filter { !$0.contains(where: { $0.0 == nil} ) } |> map { $0.map { ($0.0!, $0.1) }} |> mapToSignal { data in
            return fetchCachedSlotRepresentation(data: data, representation: representation)
        }
    } else if let representation = representation as? CachedBlurredWallpaperRepresentation {
        return account.postbox.mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false))
            |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                if !data.complete {
                    return .complete()
                }
                return fetchCachedBlurredWallpaperRepresentation(resourceData: data)
        }
    } else if let representation = representation as? CachedPatternWallpaperMaskRepresentation {
        
        let patternSignal = representation.pattern.flatMap {
            return account.postbox.mediaBox.resourceData($0.resource, option: .complete(waitUntilFetchStatus: false)) |> map(Optional.init)
        } ?? .single(nil)
        
        let modelSignal = representation.model.flatMap {
            return account.postbox.mediaBox.resourceData($0.resource, option: .complete(waitUntilFetchStatus: false)) |> map(Optional.init)
        } ?? .single(nil)
        
        let resourceSignal = account.postbox.mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false))
        
        return combineLatest(resourceSignal, modelSignal, patternSignal)
            |> mapToSignal { data, modelData, patternData -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                if !data.complete {
                    return .complete()
                }
                if let modelData, !modelData.complete {
                    return .complete()
                }
                if let patternData, !patternData.complete {
                    return .complete()
                }
                return fetchCachedPatternWallpaperMaskRepresentation(resourceData: data, representation: representation, patternData: patternData)
        }
    } else if let resource = resource as? MapSnapshotMediaResource, let _ = representation as? MapSnapshotMediaResourceRepresentation {
        return fetchMapSnapshotResource(resource: resource)
    }




    return .never()
}


public func fetchCachedSharedResourceRepresentation(accountManager: AccountManager<TelegramAccountManagerTypes>, resource: MediaResource, representation: CachedMediaResourceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    fatalError()
}


private func fetchCachedPatternWallpaperMaskRepresentation(resourceData: MediaResourceData, representation: CachedPatternWallpaperMaskRepresentation, patternData: MediaResourceData?) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        guard let data = resourceData.read(), data.count <= 8 * 1024 * 1024 else {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var patternPreview: (CGImage, CGSize)?
        if let patternData, let pattern = representation.pattern, let bytes = patternData.read(),
           let image = makeLottieImage(from: bytes, key: patternData.storagePath, size: pattern.dimensions?.size ?? NSMakeSize(512, 512)),
           let pixels = image._cgImage {
            patternPreview = (pixels, image.size)
        }
        return MediaRenderHooks.shared.wallpaperSVGImage(data, NSMakeSize(400, 800), patternPreview, System.backingScale) { pixels in
            if let pixels {
                let path = NSTemporaryDirectory() + UUID().uuidString
                let url = URL(fileURLWithPath: path)
                if let destination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypePNG, 1, nil) {
                    CGImageDestinationAddImage(destination, imageWithEightBitChannels(pixels) ?? pixels, nil)
                    if CGImageDestinationFinalize(destination) {
                        subscriber.putNext(.temporaryPath(path))
                    }
                }
            }
            subscriber.putCompletion()
        }
    } |> runOn(Queue.concurrentDefaultQueue())
}


private func accountRecordIdPathName(_ id: AccountRecordId) -> String {
    return "account-\(UInt64(bitPattern: id.int64))"
}


private enum FetchVideoFirstFrameError {
    case generic
}


private func videoFirstFrameData(account: Account, resource: MediaResource, chunkSize: Int64) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    guard let size = resource.size else { return .complete() }
    return account.postbox.mediaBox.resourceData(resource, option: .incremental(waitUntilFetchStatus: false))
        |> filter { $0.complete || $0.size >= chunkSize }
        |> take(1)
        |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
            fetchCachedVideoFirstFrameRepresentation(resource: resource, resourceData: data)
                |> `catch` { _ -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                    guard !data.complete, data.size < size else { return .complete() }
                    let nextChunkSize = data.size + min(data.size, size - data.size)
                    return videoFirstFrameData(account: account, resource: resource, chunkSize: nextChunkSize)
                }
        }
}



private func requiresIsolatedVideoThumbnail(_ resource: MediaResource) -> Bool {
    !(resource is LocalFileMediaResource || resource is LocalFileReferenceMediaResource || resource is LocalFileVideoMediaResource || resource is LocalFileGifMediaResource || resource is LocalBundleResource)
}

private func isolatedThumbnailRepresentation(path: String, size: CGSize, type: CFString, quality: Float, webm: Bool = false, identity: String? = nil) -> Signal<CachedMediaResourceRepresentationResult, FetchVideoFirstFrameError> {
    isolatedMediaThumbnail(path: path, maximumSize: size, webm: webm, identity: identity) |> castError(FetchVideoFirstFrameError.self) |> mapToSignal { image in
        Signal { subscriber in
            guard let image else { subscriber.putError(.generic); return EmptyDisposable }
            let path = NSTemporaryDirectory() + UUID().uuidString
            let url = URL(fileURLWithPath: path)
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
                subscriber.putError(.generic)
                return EmptyDisposable
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination) {
                subscriber.putNext(.temporaryPath(path))
                subscriber.putCompletion()
            } else {
                try? FileManager.default.removeItem(at: url)
                subscriber.putError(.generic)
            }
            return EmptyDisposable
        } |> runOn(cacheThreadPool)
    }
}

private func fetchCachedVideoFirstFrameRepresentation(resource: MediaResource, resourceData: MediaResourceData) -> Signal<CachedMediaResourceRepresentationResult, FetchVideoFirstFrameError> {
    if requiresIsolatedVideoThumbnail(resource) {
        return isolatedThumbnailRepresentation(path: resourceData.storagePath, size: CGSize(width: 800, height: 800), type: kUTTypeJPEG, quality: 0.6, identity: resource.id.stringRepresentation)
    }
    return Signal { subscriber in
        do {
            let asset = mediaBoxAsset(path: resourceData.storagePath, pathExtension: "mov")
            let imageGenerator = AVAssetImageGenerator(asset: asset)
            imageGenerator.maximumSize = CGSize(width: 800.0, height: 800.0)
            imageGenerator.appliesPreferredTrackTransform = true
            
            let fullSizeImage = try imageGenerator.copyCGImage(at: CMTime(seconds: 0.0, preferredTimescale: asset.duration.timescale), actualTime: nil)
            
            if let path = writeCachedImageFile(fullSizeImage, type: kUTTypeJPEG, quality: 0.6) {
                subscriber.putNext(.temporaryPath(path))
                subscriber.putCompletion()
            } else {
                subscriber.putError(.generic)
                subscriber.putCompletion()
            }
        } catch {
            subscriber.putError(.generic)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    } |> runOn(cacheThreadPool)
}


private func fetchCachedAnimatedStickerRepresentation(account: Account, resource: MediaResource, representation: CachedAnimatedStickerRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
   
    let data: Signal<MediaResourceData, NoError>
    if let resource = resource as? LocalBundleResource {
        data = LocalBundleResources.data(name: resource.name, ext: resource.ext)
    } else {
        data = account.postbox.mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false))
    }

    if representation.isVideo {
        return data |> filter { $0.complete } |> take(1) |> mapToSignal { resourceData in
            isolatedThumbnailRepresentation(path: resourceData.storagePath, size: CGSize(width: representation.size.width * 2, height: representation.size.height * 2), type: kUTTypePNG, quality: 0.4, webm: true)
            |> `catch` { _ in .complete() }
        }
    }

    return data |> filter { $0.complete } |> take(1) |> deliverOn(stickerRepresentationQueue) |> mapToSignal { resourceData in
        guard let data = resourceData.read() else {
            return .complete()
        }
        var image: CGImage?
        let compressed = data.starts(with: [0x1f, 0x8b])
        if !compressed {
            image = decodeNonCompressedAnimatedSticker(
                data,
                decodeWebPFrame: { RemoteWebPImageDecoder(data: $0, scale: 2.0)?.frame(at: 0, decodeForDisplay: true)?.image?._cgImage },
                decodeIsolatedWebP: { isolatedWebPImage($0)?._cgImage },
                decodeFallback: { NSImage(isolatedData: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
            )
        }
        if image == nil, compressed, let renderer = MediaRenderHooks.shared.makeLottieRendererFromData(data, representation.fitzModifier, 8 * 1024 * 1024) {
            image = renderLottieFrameImage(renderer: renderer, frame: 0, size: representation.size, scale: 2.0)
        }
        if let image = image, let path = writeCachedImageFile(image, type: kUTTypePNG, quality: 0.4) {
            return .single(.temporaryPath(path))
        }
        return .complete()
    }
}

private func fetchCachedStickerAJpegRepresentation(account: Account, resource: MediaResource, representation: CachedStickerAJpegRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    
    let signal: Signal<MediaResourceData?, NoError>
    
    if resource is LocalFileReferenceMediaResource {
        signal = .single(nil)
    } else {
        signal = account.postbox.mediaBox.resourceData(resource) |> map(Optional.init)
    }
    
    return signal |> mapToSignal { resourceData in
        return Signal { subscriber in
            
            let complete: Bool
            let resourcePath: String?
            if let resourceData = resourceData {
                resourcePath = resourceData.storagePath
                complete = resourceData.complete
            } else if let resource = resource as? LocalFileReferenceMediaResource {
                resourcePath = resource.localFilePath
                complete = true
            } else {
                resourcePath = nil
                complete = false
            }
            
            if let resourcePath = resourcePath, complete {
                if let data = MediaBoxContent.read(path: resourcePath),
                   let image = isolatedWebPImage(data)?._cgImage ?? NSImage(isolatedData: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                   let containerUrl = ApiEnvironment.containerURL {
                    let directory = "\(containerUrl.path)/\(accountRecordIdPathName(account.id))/cached/"
                    try? FileManager.default.createDirectory(at: URL(fileURLWithPath: directory), withIntermediateDirectories: true, attributes: nil)
                    let colorImage: CGImage?
                    if let s = representation.size {
                        if s.width > 0, s.height > 0 {
                            colorImage = LoomRaster.image(in: s.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { $0.draw(image, in: s.bounds) })
                        } else {
                            colorImage = nil
                        }
                    } else {
                        colorImage = image
                    }
                    let colorQuality: Float = representation.size == nil ? 0.6 : 0.3
                    if let colorImage = colorImage, let path = writeCachedImageFile(colorImage, directory: directory, type: kUTTypePNG, quality: colorQuality) {
                        subscriber.putNext(.temporaryPath(path))
                    }
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        } |> runOn(cacheThreadPool)
    }
}

private func cachedScaledPhotoImage(_ data: Data, isLocal: Bool = false, deliverOn threadPool: ThreadPool) -> Signal<NSImage?, NoError> {
    guard MediaRenderHooks.shared.requiresPDFService(data, isLocal) else {
        return .single(NSImage(isolatedData: data))
    }
    return Signal { subscriber in
        return MediaRenderHooks.shared.renderReceivedPDFPreview(data) { image in
            subscriber.putNext(image)
            subscriber.putCompletion()
        }
    } |> deliverOn(threadPool)
}

internal func decodeNonCompressedAnimatedSticker(
    _ data: Data,
    decodeWebPFrame: (Data) -> CGImage?,
    decodeIsolatedWebP: (Data) -> CGImage?,
    decodeFallback: (Data) -> CGImage?
) -> CGImage? {
    decodeWebPFrame(data) ?? decodeIsolatedWebP(data) ?? decodeFallback(data)
}

internal func scaledImageRepresentationSourceData(_ resourceData: MediaResourceData) -> Data? {
    resourceData.complete ? resourceData.read() : nil
}

private func fetchCachedScaledImageRepresentation(account: Account, resource: MediaResource, representation: CachedScaledImageRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return account.postbox.mediaBox.resourceData(resource) |> mapToSignal { resourceData in
        return Signal { subscriber in
            if let data = scaledImageRepresentationSourceData(resourceData) {
                return cachedScaledPhotoImage(data, isLocal: resource is LocalFileMediaResource || resource is LocalFileReferenceMediaResource, deliverOn: cacheThreadPool).start(next: { image in
                    guard let image, let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                    let size = representation.size
                    guard size.width > 0, size.height > 0 else { return }
                    guard let colorImage = LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { $0.draw(cgImage, in: size.bounds) }) else { return }
                    if let path = writeCachedImageFile(colorImage, type: kUTTypeJPEG, quality: 0.5, properties: nil) {
                        subscriber.putNext(.temporaryPath(path))
                    }
                }, completed: subscriber.putCompletion)
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(cacheThreadPool)
    }
}

private func fetchCachedScaledVideoFirstFrameRepresentation(account: Account, resource: MediaResource, representation: CachedScaledVideoFirstFrameRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return account.postbox.mediaBox.cachedResourceRepresentation(resource, representation: CachedVideoFirstFrameRepresentation(), complete: true) |> mapToSignal { firstFrame -> Signal<CachedMediaResourceRepresentationResult, NoError> in
        return Signal({ subscriber in
            let size = representation.size
            if size.width > 0, size.height > 0,
               let data = firstFrame.read(),
               let image = NSImage(isolatedData: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
               let colorImage = LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { $0.draw(image, in: size.bounds) }) {
                if let path = writeCachedImageFile(colorImage, type: kUTTypeJPEG, quality: 0.5, properties: nil) {
                    subscriber.putNext(.temporaryPath(path))
                }
            }
            subscriber.putCompletion()
            return EmptyDisposable
        }) |> runOn(cacheThreadPool)
    }
}



private func fetchCachedBlurredWallpaperRepresentation(resourceData: MediaResourceData) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal({ subscriber in
        if let data = resourceData.read(),
           let image = NSImage(isolatedData: data, displayColorSpace: .displayP3)?.jpegCGImage,
           let colorImage = blurredImage(image, radius: 70) {
            if let path = writeCachedImageFile(colorImage, type: kUTTypeJPEG, quality: 0.5) {
                subscriber.putNext(.temporaryPath(path))
            }
        }
        subscriber.putCompletion()
        return EmptyDisposable
    }) |> runOn(cacheThreadPool)
}

private func fetchCachedSlotRepresentation(data: [(Data, Int32)], representation: CachedSlotMachineRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        var images: [CGImage] = []
        for (data, frame) in data {
            guard let renderer = MediaRenderHooks.shared.makeLottieRendererFromData(data, nil, 8 * 1024 * 1024) else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let targetFrame = Int32.max == frame ? max(0, renderer.endFrame() - 1) : frame
            guard let image = renderLottieFrameImage(renderer: renderer, frame: targetFrame, size: representation.size, scale: 2.0) else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            images.append(image)
        }
        guard representation.size.width > 0, representation.size.height > 0,
              let colorImage = LoomRaster.image(in: NSMakeSize(representation.size.width * 2, representation.size.height * 2).bounds, scale: 1.0, flipped: false, space: deviceColorSpace, draw: { [size = NSMakeSize(representation.size.width * 2, representation.size.height * 2)] ctx in
                  ctx.clear(CGRect(origin: .zero, size: size))
                  for image in images {
                      ctx.draw(image, in: CGRect(origin: .zero, size: size))
                  }
              }) else {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        if let path = writeCachedImageFile(colorImage, type: kUTTypePNG, quality: 0.4) {
            subscriber.putNext(.temporaryPath(path))
        }
        subscriber.putCompletion()
        return ActionDisposable {}
    } |> runOn(lottieThreadPool)
}

private func fetchCachedDiceRepresentation(data: Data, representation: CachedDiceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        if !data.isEmpty,
           let renderer = MediaRenderHooks.shared.makeLottieRendererFromData(data, nil, 8 * 1024 * 1024),
           let colorImage = renderLottieFrameImage(renderer: renderer, frame: representation.value == diceIdle ? 0 : max(0, renderer.endFrame() - 1), size: representation.size, scale: 2.0) {
            if let path = writeCachedImageFile(colorImage, type: kUTTypePNG, quality: 0.4) {
                subscriber.putNext(.temporaryPath(path))
            }
        }
        subscriber.putCompletion()
        return ActionDisposable {}
    } |> runOn(lottieThreadPool)
}

public func getAnimatedStickerThumb(data: Data, size: NSSize = NSMakeSize(512, 512)) -> Signal<String?, NoError> {
    return .single(data) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { data -> String? in
        let image: CGImage?
        if let renderer = MediaRenderHooks.shared.makeLottieRendererFromData(data, nil, 8 * 1024 * 1024) {
            image = renderLottieFrameImage(renderer: renderer, frame: 0, size: size, scale: 2.0)
        } else {
            image = isolatedWebPImage(data)?._cgImage
        }
        guard let image = image else {
            return nil
        }
        let path = NSTemporaryDirectory() + "temp_as_\(arc4random64()).png"
        let url = URL(fileURLWithPath: path)
        return writeCachedImage(image, to: url, type: kUTTypePNG, quality: 1.0) ? path : nil
    } |> deliverOnMainQueue
}

private extension NSImage {
    var jpegCGImage: CGImage? {
        guard let tiffData = self.tiffRepresentation, let bitmapImageRep = NSBitmapImageRep(data: tiffData) else {
            return nil
        }
        let compressionFactor: CGFloat = 1.0
        guard let jpegData = bitmapImageRep.representation(using: .jpeg, properties: [.compressionFactor: compressionFactor]),
              let dataProvider = CGDataProvider(data: jpegData as CFData),
              let cgImage = CGImage(jpegDataProviderSource: dataProvider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        return cgImage
    }
}
