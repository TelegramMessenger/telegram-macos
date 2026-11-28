import ImageDecodeXPC
import Cocoa
import TelegramCore
import ApiCredentials
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramMedia
import TelegramMediaPlayer
import DocumentXPC

import AppKit
import FoundationUtils
import TelegramMediaResources
import ThemeSettings
import TelegramUtils
import TelegramContext
import TelegramTheme
import ImageIO
import CoreMedia
import AVFoundation

public func makeLottieImage(from zippedData: Data,
                     key: String,
                     size: NSSize = NSMakeSize(512, 512),
                     scale: CGFloat = 2.0,
                     maxUnzip: UInt32 = 8 * 1024 * 1024) -> NSImage? {
    return autoreleasepool {
        guard let renderer = LottieRenderHooks.shared.makeRendererFromData(zippedData, nil, Int(maxUnzip)) else { return nil }

        let pixelW = max(1, Int(size.width  * scale))
        let pixelH = max(1, Int(size.height * scale))

        let bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: pixelW)
        let bufferSize  = pixelH * bytesPerRow

        guard let memory = malloc(bufferSize) else { return nil }
        defer { free(memory) }

        let frameData = memory.assumingMemoryBound(to: UInt8.self)

        guard renderer.renderFrameIfPossible(with: 0,
                            into: frameData,
                            width: Int32(pixelW),
                            height: Int32(pixelH),
                            bytesPerRow: Int32(bytesPerRow)) else {
            return nil
        }

        // Build NSImage from raw BGRA bytes using your helper
        let image = generateImagePixel(size, scale: scale) { (_, pixelDst, dstBPR) in
            // Fast path when strides match
            if dstBPR == bytesPerRow {
                memcpy(pixelDst, frameData, bufferSize)
            } else {
                // Safe row-by-row copy if generateImagePixel requested different stride
                for row in 0..<pixelH {
                    let src = frameData.advanced(by: row * bytesPerRow)
                    let dst = pixelDst.advanced(by: row * dstBPR)
                    memcpy(dst, src, min(bytesPerRow, dstBPR))
                }
            }
        }
        if let image {
            return NSImage(cgImage: image, size: size)
        } else {
            return nil
        }
    }
}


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
                    return fetchCachedVideoFirstFrameRepresentation(account: account, resource: resource, resourceData: data)
                        |> `catch` { _ -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                            return .complete()
                    }
                } else if let size = resource.size {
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
                let file = TempBox.shared.tempFile(fileName: "frame.jpg")
                if let frame = frame, (try? frame.write(to: URL(fileURLWithPath: file.path))) != nil {
                    return .single(.tempFile(file))
                }
                return fromResource
            }
        }
        return fromResource
    } else if let representation = representation as? CachedScaledVideoFirstFrameRepresentation {
        return fetchCachedScaledVideoFirstFrameRepresentation(account: account, resource: resource, representation: representation)
    } else if let representation = representation as? CachedDiceRepresentation {
        if let diceCache = MediaRenderHooks.shared.diceCache() {
            return diceCache.interactiveSymbolData(baseSymbol: representation.emoji, synchronous: false) |> map { values -> (String, Data?, TelegramMediaFile)? in
                for value in values {
                    if value.0.withoutColorizer == representation.value {
                        return value
                    }
                }
                return nil
            } |> filter { $0?.1 != nil } |> mapToSignal { data in
                return fetchCachedDiceRepresentation(account: account, data: data!.1!, representation: representation)
            }
        } else {
            return .complete()
        }
    } else if let representation = representation as? CachedSlotMachineRepresentation {
        if let diceCache = MediaRenderHooks.shared.diceCache() {
            return diceCache.interactiveSymbolData(baseSymbol: slotsEmoji, synchronous: false) |> filter { $0.count >= 21 } |> map { values -> [(Data?, Int32)] in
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
                return fetchCachedSlotRepresentation(account: account, data: data, representation: representation)
            }
        } else {
            return .complete()
        }
    } else if let representation = representation as? CachedBlurredWallpaperRepresentation {
        return account.postbox.mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false))
            |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                if !data.complete {
                    return .complete()
                }
                return fetchCachedBlurredWallpaperRepresentation(account: account, resource: resource, resourceData: data, representation: representation)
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
                return fetchCachedPatternWallpaperMaskRepresentation(account: account, resource: resource, resourceData: data, representation: representation, modelData: modelData, patternData: patternData)
        }
    } else if let resource = resource as? MapSnapshotMediaResource, let _ = representation as? MapSnapshotMediaResourceRepresentation {
        return fetchMapSnapshotResource(resource: resource)
    }




    return .never()
}


public func fetchCachedSharedResourceRepresentation(accountManager: AccountManager<TelegramAccountManagerTypes>, resource: MediaResource, representation: CachedMediaResourceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    fatalError()
}


private func fetchCachedPatternWallpaperMaskRepresentation(account: Account, resource: MediaResource, resourceData: MediaResourceData, representation: CachedPatternWallpaperMaskRepresentation, modelData: MediaResourceData?, patternData: MediaResourceData?) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        guard let data = resourceData.read(), data.count <= 8 * 1024 * 1024 else {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var patternPreview: DocumentImagePreview?
        if let patternData, let pattern = representation.pattern, let bytes = patternData.read(),
           let image = makeLottieImage(from: bytes, key: patternData.storagePath, size: pattern.dimensions?.size ?? NSMakeSize(512, 512)),
           let pixels = image._cgImage {
            patternPreview = DocumentImagePreview(image: pixels, size: image.size)
        }
        let request = DocumentClient.fast.wallpaperSVG(data: data, size: NSMakeSize(400, 800), pattern: patternPreview, scale: System.backingScale) { value in
            if let pixels = value?.image?.makeImage() {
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
        return ActionDisposable { request.cancel() }
    } |> runOn(Queue.concurrentDefaultQueue())
}


private func accountRecordIdPathName(_ id: AccountRecordId) -> String {
    return "account-\(UInt64(bitPattern: id.int64))"
}


public enum FetchVideoFirstFrameError {
    case generic
}


private func videoFirstFrameData(account: Account, resource: MediaResource, chunkSize: Int64) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    if let size = resource.size {
        return account.postbox.mediaBox.resourceData(resource, size: size, in: 0 ..< min(size, chunkSize))
            |> mapToSignal { _ -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                 return account.postbox.mediaBox.resourceData(resource, option: .incremental(waitUntilFetchStatus: false), attemptSynchronously: false)
                    |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                        return fetchCachedVideoFirstFrameRepresentation(account: account, resource: resource, resourceData: data)
                            |> `catch` { _ -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                                if chunkSize >= size {
                                    return .complete()
                                } else {
                                    return videoFirstFrameData(account: account, resource: resource, chunkSize: chunkSize + chunkSize)
                                }
                        }
                }
        }
    } else {
        return .complete()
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

private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, resourceData: MediaResourceData) -> Signal<CachedMediaResourceRepresentationResult, FetchVideoFirstFrameError> {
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
            
            
            var randomId: Int64 = 0
            arc4random_buf(&randomId, 8)
            let path = NSTemporaryDirectory() + "\(randomId)"
            let url = URL(fileURLWithPath: path)
            
            if let colorDestination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypeJPEG, 1, nil) {
                CGImageDestinationSetProperties(colorDestination, [:] as CFDictionary)
                
                let colorQuality: Float = 0.6
                
                let options = NSMutableDictionary()
                options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                
                CGImageDestinationAddImage(colorDestination, fullSizeImage, options as CFDictionary)
                if CGImageDestinationFinalize(colorDestination) {
                    subscriber.putNext(.temporaryPath(path))
                    subscriber.putCompletion()
                }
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

    return data |> deliverOn(lottieThreadPool) |> map { resourceData -> (CGImage?, Data?, MediaResourceData) in
        if resourceData.complete {
            if let data = resourceData.read() {
                return (nil, data, resourceData)
            }
        }
        return (nil, nil, resourceData)
    } |> deliverOn(Queue(queue: ImageDecodeClient.stickerRepresentationQueue)) |> mapToSignal { frame, data, resourceData in
        if resourceData.complete {
            if let data = data {
                
                let path = NSTemporaryDirectory() + "\(arc4random64())"
                let url = URL(fileURLWithPath: path)
                
                let colorData = NSMutableData()
                
                var image: CGImage?
                do {
                    let compressed = data.starts(with: [0x1f, 0x8b])
                    if !compressed {
                        image = isolatedWebPImage(data)?._cgImage ?? NSImage(isolatedData: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    }
                    
                    if image == nil, compressed {
                        if let renderer = LottieRenderHooks.shared.makeRendererFromData(data, representation.fitzModifier?.rawValue, 8 * 1024 * 1024) {
                            
                            let s:(w: Int, h: Int) = (w: Int(representation.size.width) * 2, h: Int(representation.size.height) * 2)

                            let bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)
                            let bufferSize = s.h * bytesPerRow
                            let memoryData = malloc(bufferSize)!
                            let frameData = memoryData.assumingMemoryBound(to: UInt8.self)
                            
                            if renderer.renderFrameIfPossible(with: 0, into: frameData, width: Int32(s.w), height: Int32(s.h), bytesPerRow: Int32(bytesPerRow)) {
                                image = generateImagePixel(representation.size, scale: 2, pixelGenerator: { (_, pixelData, bytesPerRow) in
                                    memcpy(pixelData, frameData, bufferSize)
                                })
                            }
                            free(memoryData)
                        }
                    } else if image != nil {
                        let webp = RemoteWebPImageDecoder(data: data, scale: 2.0)
                        let fullSizeWebp = webp?.frame(at: 0, decodeForDisplay: true)?.image?._cgImage
                        image = fullSizeWebp ?? image
                    }
                }
               
                
                if let image = image, let colorDestination = CGImageDestinationCreateWithData(colorData as CFMutableData, kUTTypePNG, 1, nil) {
                    CGImageDestinationSetProperties(colorDestination, [:] as CFDictionary)
                    
                    let colorQuality: Float
                    colorQuality = 0.4
                    
                    let options = NSMutableDictionary()
                    options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                    CGImageDestinationAddImage(colorDestination, image, options as CFDictionary)
                    if CGImageDestinationFinalize(colorDestination)  {
                        try? colorData.write(to: url, options: .atomic)
                        return .single(.temporaryPath(path))
                    }
                } else {
                    return .complete()
                }
            }
        }
        return .never()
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
            
            if let resourcePath = resourcePath, complete, let data = MediaBoxContent.read(path: resourcePath) {
                let image = isolatedWebPImage(data)?._cgImage ?? NSImage(isolatedData: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                if let image = image, let containerUrl = ApiEnvironment.containerURL {
                    var randomId: Int64 = 0
                    arc4random_buf(&randomId, 8)
                    let directory = "\(containerUrl.path)/\(accountRecordIdPathName(account.id))/cached/"
                    try? FileManager.default.createDirectory(at: URL(fileURLWithPath: directory), withIntermediateDirectories: true, attributes: nil)
                    let path: String = directory + "\(randomId)"
                    let url = URL(fileURLWithPath: path)
                    
                    let colorData = NSMutableData()
                    
                    
                    let size:CGSize
                    if let s = representation.size {
                        size = s
                    } else {
                        size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
                    }
                    
                    let colorImage: CGImage
                    if let _ = representation.size {
                        colorImage = generateImage(size, contextGenerator: { size, context in
                            context.setBlendMode(.copy)
                            context.draw(image, in: CGRect(origin: CGPoint(), size: size))
                        })!
                    } else {
                        colorImage = image
                    }
                    if let colorDestination = CGImageDestinationCreateWithData(colorData as CFMutableData, kUTTypePNG, 1, nil) {
                        CGImageDestinationSetProperties(colorDestination, [:] as CFDictionary)
                        
                        let colorQuality: Float
                        if representation.size == nil {
                            colorQuality = 0.6
                        } else {
                            colorQuality = 0.3
                        }
                        
                        let options = NSMutableDictionary()
                        options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                        
                        CGImageDestinationAddImage(colorDestination, colorImage, options as CFDictionary)
                        if CGImageDestinationFinalize(colorDestination) {
                            let _ = try? colorData.write(to: url, options: [.atomic])
                            subscriber.putNext(.temporaryPath(path))
                            subscriber.putCompletion()
                        }
                    } else {
                        subscriber.putCompletion()
                    }
                } else {
                    subscriber.putCompletion()
                }
            }
            return EmptyDisposable
        } |> runOn(cacheThreadPool)
    }
}

private func cachedScaledPhotoImage(_ data: Data, isLocal: Bool = false, deliverOn threadPool: ThreadPool) -> Signal<NSImage?, NoError> {
    guard DocumentReceivedMedia.requiresPDFService(data, isLocal: isLocal) else {
        return .single(NSImage(isolatedData: data))
    }
    return Signal { subscriber in
        let request = DocumentClient.shared.renderReceivedPDFPreview(data: data) { page in
            subscriber.putNext(page.map { NSImage(cgImage: $0.image, size: $0.imageSize) })
            subscriber.putCompletion()
        }
        return ActionDisposable { request.cancel() }
    } |> deliverOn(threadPool)
}

private func fetchCachedScaledImageRepresentation(account: Account, resource: MediaResource, representation: CachedScaledImageRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return account.postbox.mediaBox.resourceData(resource) |> mapToSignal { resourceData in
        return Signal { subscriber in
            if let data = resourceData.read() {
                return cachedScaledPhotoImage(data, isLocal: resource is LocalFileMediaResource || resource is LocalFileReferenceMediaResource, deliverOn: cacheThreadPool).start(next: { image in
                    guard let image else { return }
                    var randomId: Int64 = 0
                    arc4random_buf(&randomId, 8)
                    let path = NSTemporaryDirectory() + "\(randomId)"
                    let url = URL(fileURLWithPath: path)
                    
                    let size = representation.size
                    
                    let colorImage = generateImage(size, contextGenerator: { size, context in
                        context.setBlendMode(.copy)
                        if let image = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                            context.draw(image, in: CGRect(origin: CGPoint(), size: size))
                        }
                    })!
                    
                    if let colorDestination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypeJPEG, 1, nil) {
                        CGImageDestinationSetProperties(colorDestination, nil)
                        
                        let colorQuality: Float = 0.5
                        
                        let options = NSMutableDictionary()
                        options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                        
                        CGImageDestinationAddImage(colorDestination, colorImage, options as CFDictionary)
                        if CGImageDestinationFinalize(colorDestination) {
                            subscriber.putNext(.temporaryPath(path))
                        }
                    }
                }, completed: subscriber.putCompletion)
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(cacheThreadPool)
    }
}

private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, representation: CachedVideoFirstFrameRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    if requiresIsolatedVideoThumbnail(resource) {
        return account.postbox.mediaBox.resourceRangesStatus(resource) |> mapToSignal { _ in
            account.postbox.mediaBox.resourceData(resource) |> take(1)
        } |> mapToSignal { resourceData in
            isolatedThumbnailRepresentation(path: resourceData.storagePath, size: CGSize(width: 800, height: 800), type: kUTTypeJPEG, quality: 0.6, identity: resource.id.stringRepresentation)
                |> `catch` { _ in .complete() }
        }
    }
    return account.postbox.mediaBox.resourceRangesStatus(resource) |> mapToSignal { _ in
        return account.postbox.mediaBox.resourceData(resource) |> take(1)
    } |> runOn(cacheThreadPool) |> mapToSignal { resourceData in
        let asset = mediaBoxAsset(path: resourceData.storagePath, pathExtension: "mp4")
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.maximumSize = CGSize(width: 800.0, height: 800.0)
        imageGenerator.appliesPreferredTrackTransform = true
        let fullSizeImage = try? imageGenerator.copyCGImage(at: CMTime(seconds: 0.0, preferredTimescale: asset.duration.timescale), actualTime: nil)
        
        var randomId: Int64 = 0
        arc4random_buf(&randomId, 8)
        let path = NSTemporaryDirectory() + "\(randomId)"
        let url = URL(fileURLWithPath: path)
        
        if let fullSizeImage = fullSizeImage, let colorDestination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypeJPEG, 1, nil) {
            CGImageDestinationSetProperties(colorDestination, nil)
            
            let colorQuality: Float = 0.6
            
            let options = NSMutableDictionary()
            options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
            
            CGImageDestinationAddImage(colorDestination, fullSizeImage, options as CFDictionary)
            if CGImageDestinationFinalize(colorDestination) {
                return .single(.temporaryPath(path))
            }
        }
        return .never()
    }
}


private func fetchCachedScaledVideoFirstFrameRepresentation(account: Account, resource: MediaResource, representation: CachedScaledVideoFirstFrameRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return account.postbox.mediaBox.cachedResourceRepresentation(resource, representation: CachedVideoFirstFrameRepresentation(), complete: true) |> mapToSignal { firstFrame -> Signal<CachedMediaResourceRepresentationResult, NoError> in
        return Signal({ subscriber in
            if let data = firstFrame.read() {
                if let image = NSImage(isolatedData: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    var randomId: Int64 = 0
                    arc4random_buf(&randomId, 8)
                    let path = NSTemporaryDirectory() + "\(randomId)"
                    let url = URL(fileURLWithPath: path)
                    
                    let size = representation.size
                    
                    let colorImage = generateImage(size, contextGenerator: { size, context in
                        context.setBlendMode(.copy)
                        context.draw(image, in: CGRect(origin: CGPoint(), size: size))
                    })!
                    
                    if let colorDestination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypeJPEG, 1, nil) {
                        CGImageDestinationSetProperties(colorDestination, nil)
                        
                        let colorQuality: Float = 0.5
                        
                        let options = NSMutableDictionary()
                        options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                        
                        CGImageDestinationAddImage(colorDestination, colorImage, options as CFDictionary)
                        if CGImageDestinationFinalize(colorDestination) {
                            subscriber.putNext(.temporaryPath(path))
                            subscriber.putCompletion()
                        }
                    }
                }
            }
            return EmptyDisposable
        }) |> runOn(cacheThreadPool)
    }
}



private func fetchCachedBlurredWallpaperRepresentation(account: Account, resource: MediaResource, resourceData: MediaResourceData, representation: CachedBlurredWallpaperRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal({ subscriber in
        if let data = resourceData.read() {
            if let image = NSImage(isolatedData: data, displayColorSpace: .displayP3)?.jpegCGImage {
                var randomId: Int64 = 0
                arc4random_buf(&randomId, 8)
                let path = NSTemporaryDirectory() + "\(randomId)"
                let url = URL(fileURLWithPath: path)
                
                if let colorImage = blurredImage(image, radius: 70), let colorDestination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypeJPEG, 1, nil) {
                    CGImageDestinationSetProperties(colorDestination, [:] as CFDictionary)
                    
                    let colorQuality: Float = 0.5
                    
                    let options = NSMutableDictionary()
                    options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                    
                    CGImageDestinationAddImage(colorDestination, colorImage, options as CFDictionary)
                    if CGImageDestinationFinalize(colorDestination) {
                        subscriber.putNext(.temporaryPath(path))
                        subscriber.putCompletion()
                    }
                }
            }
        }
        return EmptyDisposable
    }) |> runOn(cacheThreadPool)
}

private func fetchCachedSlotRepresentation(account: Account, data: [(Data, Int32)], representation: CachedSlotMachineRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        
        var images: [CGImage] = []
        for (data, frame) in data {
            guard let renderer = LottieRenderHooks.shared.makeRendererFromData(data, nil, 8 * 1024 * 1024) else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let s:(w: Int, h: Int) = (w: Int(representation.size.width) * 2, h: Int(representation.size.height) * 2)

            let bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)
            let bufferSize = s.h * bytesPerRow
            let memoryData = malloc(bufferSize)!
            let frameData = memoryData.assumingMemoryBound(to: UInt8.self)

            let rendered = renderer.renderFrameIfPossible(with: Int32.max == frame ? max(0, renderer.endFrame() - 1) : frame, into: frameData, width: Int32(s.w), height: Int32(s.h), bytesPerRow: Int32(bytesPerRow))

            let image = rendered ? generateImagePixel(representation.size, scale: 2, pixelGenerator: { (_, pixelData, bytesPerRow) in
                memcpy(pixelData, frameData, bufferSize)
            }) : nil
            free(memoryData)
            guard let image = image else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            images.append(image)
        }
        
        let colorImage = generateImage(NSMakeSize(representation.size.width * 2, representation.size.height * 2), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            for image in images {
                ctx.draw(image, in: CGRect(origin: .zero, size: size))
            }
        }, scale: 1.0)!
        
        
        let path = NSTemporaryDirectory() + "\(arc4random64())"
        let url = URL(fileURLWithPath: path)
        
        let colorData = NSMutableData()
        if let colorDestination = CGImageDestinationCreateWithData(colorData as CFMutableData, kUTTypePNG, 1, nil){
            CGImageDestinationSetProperties(colorDestination, [:] as CFDictionary)
            let colorQuality: Float
            colorQuality = 0.4
            let options = NSMutableDictionary()
            options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
            CGImageDestinationAddImage(colorDestination, colorImage, options as CFDictionary)
            if CGImageDestinationFinalize(colorDestination)  {
                try? colorData.write(to: url, options: .atomic)
                subscriber.putNext(.temporaryPath(path))
                subscriber.putCompletion()
            }
        } else {
            subscriber.putCompletion()
        }
        
        
        return ActionDisposable {
            
        }
    } |> runOn(lottieThreadPool)
}

private func fetchCachedDiceRepresentation(account: Account, data: Data, representation: CachedDiceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        
        if !data.isEmpty {
            let renderer = LottieRenderHooks.shared.makeRendererFromData(data, nil, 8 * 1024 * 1024)
            if let renderer = renderer {

                let s:(w: Int, h: Int) = (w: Int(representation.size.width) * 2, h: Int(representation.size.height) * 2)

                let bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)
                let bufferSize = s.h * bytesPerRow
                let memoryData = malloc(bufferSize)!
                let frameData = memoryData.assumingMemoryBound(to: UInt8.self)

                guard renderer.renderFrameIfPossible(with: representation.value == diceIdle ? 0 : renderer.endFrame() - 1, into: frameData, width: Int32(s.w), height: Int32(s.h), bytesPerRow: Int32(bytesPerRow)) else {
                    free(memoryData)
                    subscriber.putCompletion()
                    return ActionDisposable {}
                }

                let colorImage = generateImagePixel(representation.size, scale: 2, pixelGenerator: { (_, pixelData, bytesPerRow) in
                    memcpy(pixelData, frameData, bufferSize)
                })!
                free(memoryData)
                
                
                let path = NSTemporaryDirectory() + "\(arc4random64())"
                let url = URL(fileURLWithPath: path)
                
                let colorData = NSMutableData()
                if let colorDestination = CGImageDestinationCreateWithData(colorData as CFMutableData, kUTTypePNG, 1, nil){
                    CGImageDestinationSetProperties(colorDestination, [:] as CFDictionary)
                    let colorQuality: Float
                    colorQuality = 0.4
                    let options = NSMutableDictionary()
                    options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
                    CGImageDestinationAddImage(colorDestination, colorImage, options as CFDictionary)
                    if CGImageDestinationFinalize(colorDestination)  {
                        try? colorData.write(to: url, options: .atomic)
                        subscriber.putNext(.temporaryPath(path))
                        subscriber.putCompletion()
                    }
                } else {
                    subscriber.putCompletion()
                }
            } else {
                subscriber.putCompletion()
            }
            
        }
        
        return ActionDisposable {
            
        }
    } |> runOn(lottieThreadPool)
}

public func getAnimatedStickerThumb(data: Data, size: NSSize = NSMakeSize(512, 512)) -> Signal<String?, NoError> {
    
    return .single(data) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { data -> String? in
        if let renderer = LottieRenderHooks.shared.makeRendererFromData(data, nil, 8 * 1024 * 1024) {
            
            let s:(w: Int, h: Int) = (w: Int(size.width) * 2, h: Int(size.height) * 2)

            let bytesPerRow = DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: s.w)
            let bufferSize = s.h * bytesPerRow
            let memoryData = malloc(bufferSize)!
            let frameData = memoryData.assumingMemoryBound(to: UInt8.self)
            
            let rendered = renderer.renderFrameIfPossible(with: 0, into: frameData, width: Int32(s.w), height: Int32(s.h), bytesPerRow: Int32(bytesPerRow)) == true

            let image = rendered ? generateImagePixel(size, scale: 2, pixelGenerator: { (_, pixelData, bytesPerRow) in
                memcpy(pixelData, frameData, bufferSize)
            }) : nil
            free(memoryData)
            
            if let image = image {
                let rep = NSBitmapImageRep(cgImage: image)
                let data = rep.representation(using: .png, properties: [:])
                let path = NSTemporaryDirectory() + "temp_as_\(arc4random64()).png"
                try? data?.write(to: URL(fileURLWithPath: path))
                return path
            }
        } else {
            if let image = isolatedWebPImage(data)?._cgImage {
                let rep = NSBitmapImageRep(cgImage: image)
                let data = rep.representation(using: .png, properties: [:])
                let path = NSTemporaryDirectory() + "temp_as_\(arc4random64()).png"
                try? data?.write(to: URL(fileURLWithPath: path))
                return path
            }
        }
        return nil
    } |> deliverOnMainQueue
}
