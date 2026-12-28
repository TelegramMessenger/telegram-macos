import TelegramMediaImages
import DocumentXPC
import ImageDecodeXPC
import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import LoomUI; import LoomCore
import LottiePlayer

import FoundationUtils
import TelegramHelpers
import TelegramMediaResources
import TelegramUtils
import TelegramTheme
import PlatformServices

internal func renderLottieFrameImage(renderer: any LottieRendererBridge, frame: Int32, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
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
    guard renderer.renderFrameIfPossible(with: frame, pixels: &pixels, width: rowWidth, height: rowCount, bytesPerRow: rowBytes) else {
        return nil
    }
    return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: bytesPerRow, space: deviceColorSpace)
}

public func writeCachedImage(_ image: LoomPixelImage, to url: URL, type: String = "public.jpeg", quality: Float, store: (Data, URL) throws -> Void = PlatformFiles.store) -> Bool {
    let data = type == "public.jpeg" ? Platform.current.jpegData(image, quality: quality, preservingColorProfile: true) : Platform.current.imageData(image, typeIdentifier: type)
    return data.map { (try? store($0, url)) != nil } ?? false
}

internal func writeCachedImageFile(_ image: LoomPixelImage, name: String = "\(arc4random64())", directory: String = temporaryMediaFolder, type: String, quality: Float) -> String? {
    let path = directory + name
    #if os(macOS)
    return writeCachedImage(image, to: URL(fileURLWithPath: path), type: type, quality: quality) ? path : nil
    #else
    return writeCachedImage(image, to: URL(fileURLWithPath: path), type: type, quality: quality) { data, url in
        _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        try FileHandle(forWritingTo: url).write(contentsOf: data)
    } ? path : nil
    #endif
}

func lottieRaster(from zippedData: Data, size: CGSize, scale: CGFloat, maxUnzip: UInt32 = 8 * 1024 * 1024, renderer: (Data, Int) -> (any LottieRendererBridge)? = { LottieRemoteHooks.makeRenderer($0, maximumOutputSize: $1) }) -> LoomPixelImage? {
    guard size.width > 0, size.height > 0, scale > 0 else {
        return nil
    }
    return autoreleasepool {
        renderer(zippedData, Int(maxUnzip)).flatMap { renderLottieFrameImage(renderer: $0, frame: 0, size: size, scale: scale) }
    }
}

public func makeLottieImage(from zippedData: Data, size: CGSize = CGSize(width: 512, height: 512), scale: CGFloat = 2, maxUnzip: UInt32 = 8 * 1024 * 1024) -> LoomImage? {
    lottieRaster(from: zippedData, size: size, scale: scale, maxUnzip: maxUnzip).map { LoomImage($0, size: size) }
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
        let fromResource = TelegramEngine(account: account).resources.data(resource: EngineMediaResource(resource))
            |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                if data.isComplete {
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
                    if (try? PlatformFiles.store(frame, to: URL(fileURLWithPath: file.path))) != nil {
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
        return MediaRenderHooks.interactiveSymbolData(representation.emoji, false) |> map { values -> (String, Data?, TelegramMediaFile)? in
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
        return MediaRenderHooks.interactiveSymbolData(slotsEmoji, false) |> filter { $0.count >= 21 } |> map { values -> [(Data?, Int32)] in
            var required: [(Data?, Int32)] = []
            required.append((values[1].1, 1))
            for (index, reel) in [representation.value.left, representation.value.center, representation.value.right].enumerated() {
                var frame = Int32.max
                if case .rolling = reel { frame = 1 }
                required.append((values[representation.value.packIndex[index]].1, frame))
            }
            required.append((values[2].1, 1))
            return required
        } |> filter { !$0.contains(where: { $0.0 == nil} ) } |> map { $0.map { ($0.0!, $0.1) }} |> mapToSignal { data in
            return fetchCachedSlotRepresentation(data: data, representation: representation)
        }
    } else if let representation = representation as? CachedBlurredWallpaperRepresentation {
        return TelegramEngine(account: account).resources.data(resource: EngineMediaResource(resource))
            |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                if !data.isComplete {
                    return .complete()
                }
                return fetchCachedBlurredWallpaperRepresentation(resourceData: data)
        }
    } else if let representation = representation as? CachedPatternWallpaperMaskRepresentation {
        
        let patternSignal = representation.pattern.flatMap {
            return TelegramEngine(account: account).resources.data(resource: EngineMediaResource($0.resource)) |> map(Optional.init)
        } ?? .single(nil)
        
        let modelSignal = representation.model.flatMap {
            return TelegramEngine(account: account).resources.data(resource: EngineMediaResource($0.resource)) |> map(Optional.init)
        } ?? .single(nil)
        
        let resourceSignal = TelegramEngine(account: account).resources.data(resource: EngineMediaResource(resource))
        
        return combineLatest(resourceSignal, modelSignal, patternSignal)
            |> mapToSignal { data, modelData, patternData -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                guard data.isComplete, modelData?.isComplete != false, patternData?.isComplete != false else { return .complete() }
                return fetchCachedPatternWallpaperMaskRepresentation(resourceData: data, representation: representation, patternData: patternData)
        }
    } else if let resource = resource as? MapSnapshotMediaResource, let _ = representation as? MapSnapshotMediaResourceRepresentation {
        return fetchMapSnapshotResource(account: account, resource: resource)
    }

    return .never()
}

private func drawnImage(_ images: [LoomPixelImage], size: CGSize, scale: CGFloat) -> LoomPixelImage? {
    let bounds = CGRect(origin: .zero, size: size)
    #if canImport(CoreGraphics) && !LOOM_PORTABLE
    return LoomRaster.image(in: bounds, scale: scale, flipped: false, space: deviceColorSpace) { context in
        for image in images { context.draw(image, in: bounds) }
    }
    #else
    var drawing = LoomPictureDrawing(size: size, scale: scale, space: deviceColorSpace)
    for image in images { drawing.draw(image, in: bounds) }
    return drawing.image()
    #endif
}

#if canImport(CoreGraphics)
func imageWithEightBitChannels(_ image: LoomPixelImage) -> LoomPixelImage? {
    guard let bitmap = Platform.current.image(image)?.storage.eightBitChannels()?.storage.identity,
          CFGetTypeID(bitmap) == LoomPixelImage.typeID else { return nil }
    return (bitmap as! LoomPixelImage)
}
#else
func imageWithEightBitChannels(_ image: LoomPixelImage) -> LoomPixelImage? { image }
#endif

private func fetchCachedPatternWallpaperMaskRepresentation(resourceData: EngineMediaResource.ResourceData, representation: CachedPatternWallpaperMaskRepresentation, patternData: EngineMediaResource.ResourceData?) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        guard let data = resourceData.read(), data.count <= 8 * 1024 * 1024 else {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var patternPreview: DocumentImagePreview?
        if let patternData, let pattern = representation.pattern, let bytes = patternData.read() {
            let size = pattern.dimensions?.size ?? CGSize(width: 512, height: 512)
            patternPreview = lottieRaster(from: bytes, size: size, scale: 2).flatMap { DocumentImagePreview(image: PlatformImage($0), size: size) }
        }
        let request = DocumentClient.fast.wallpaperSVG(data: data, size: CGSize(width: 400, height: 800), pattern: patternPreview, scale: min(3, max(1, System.backingScale))) { wallpaper in
            if let pixels = wallpaper?.image?.makeImage()?.cgImage {
                let path = temporaryMediaFolder + UUID().uuidString
                if writeCachedImage(imageWithEightBitChannels(pixels) ?? pixels, to: URL(fileURLWithPath: path), type: "public.png", quality: 1) {
                    subscriber.putNext(.temporaryPath(path))
                }
            }
            subscriber.putCompletion()
        }
        return ActionDisposable { request.cancel() }
    } |> runOn(Queue.concurrentDefaultQueue())
}

private enum FetchVideoFirstFrameError {
    case generic
}

private func videoFirstFrameData(account: Account, resource: MediaResource, chunkSize: Int64) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    guard let size = resource.size else { return .complete() }
    return TelegramEngine(account: account).resources.data(resource: EngineMediaResource(resource), incremental: true)
        |> filter { $0.isComplete || $0.availableSize >= chunkSize }
        |> take(1)
        |> mapToSignal { data -> Signal<CachedMediaResourceRepresentationResult, NoError> in
            fetchCachedVideoFirstFrameRepresentation(resource: resource, resourceData: data)
                |> `catch` { _ -> Signal<CachedMediaResourceRepresentationResult, NoError> in
                    guard !data.isComplete, data.availableSize < size else { return .complete() }
                    let nextChunkSize = data.availableSize + min(data.availableSize, size - data.availableSize)
                    return videoFirstFrameData(account: account, resource: resource, chunkSize: nextChunkSize)
                }
        }
}

private func requiresIsolatedVideoThumbnail(_ resource: MediaResource) -> Bool {
    !(resource is LocalFileMediaResource || resource is LocalFileReferenceMediaResource || resource is LocalFileVideoMediaResource || resource is LocalFileGifMediaResource || resource is LocalBundleResource)
}

private func isolatedThumbnailRepresentation(path: String, size: CGSize, type: String, quality: Float, webm: Bool = false, identity: String? = nil) -> Signal<CachedMediaResourceRepresentationResult, FetchVideoFirstFrameError> {
    isolatedMediaThumbnail(path: path, maximumSize: size, webm: webm, identity: identity) |> castError(FetchVideoFirstFrameError.self) |> mapToSignal { image in storedThumbnail(type: type, quality: quality, failure: .generic) { image } }
}

private func fetchCachedVideoFirstFrameRepresentation(resource: MediaResource, resourceData: EngineMediaResource.ResourceData) -> Signal<CachedMediaResourceRepresentationResult, FetchVideoFirstFrameError> {
    let size = CGSize(width: 800, height: 800)
    #if canImport(AVFoundation) && !LOOM_PORTABLE
    if requiresIsolatedVideoThumbnail(resource) {
        return isolatedThumbnailRepresentation(path: resourceData.storagePath, size: size, type: "public.jpeg", quality: 0.6, identity: resource.id.stringRepresentation)
    }
    return storedThumbnail(type: "public.jpeg", quality: 0.6, failure: .generic) { mediaBoxFirstFrame(path: resourceData.storagePath, maximumSize: size) }
    #else
    return isolatedThumbnailRepresentation(path: resourceData.storagePath, size: size, type: "public.jpeg", quality: 0.6, identity: resource.id.stringRepresentation)
    #endif
}

private func storedThumbnail<Failure>(type: String, quality: Float, failure: Failure? = nil, _ make: @escaping () -> LoomPixelImage?) -> Signal<CachedMediaResourceRepresentationResult, Failure> {
    Signal { subscriber in
        if let path = make().flatMap({ writeCachedImageFile($0, type: type, quality: quality) }) {
            subscriber.putNext(.temporaryPath(path))
        } else if let failure {
            subscriber.putError(failure)
        }
        subscriber.putCompletion()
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
            isolatedThumbnailRepresentation(path: resourceData.storagePath, size: CGSize(width: representation.size.width * 2, height: representation.size.height * 2), type: "public.png", quality: 0.4, webm: true)
            |> `catch` { _ in .complete() }
        }
    }

    return data |> filter { $0.complete } |> take(1) |> deliverOn(stickerRepresentationQueue) |> mapToSignal { resourceData in
        guard let data = resourceData.read() else {
            return .complete()
        }
        var image: LoomPixelImage?
        let compressed = data.starts(with: [0x1f, 0x8b])
        if !compressed {
            image = decodeNonCompressedAnimatedSticker(
                data,
                decodeWebPFrame: { RemoteWebPImageDecoder(data: $0)?.frame(at: 0, decodeForDisplay: true)?.image },
                decodeIsolatedWebP: { isolatedWebPRaster($0)?.cgImage },
                decodeFallback: { isolatedCGImage(data: $0) }
            )
        }
        if image == nil, compressed, let renderer = LottieRemoteHooks.makeRenderer(data, fitzModifier: representation.fitzModifier) {
            image = renderLottieFrameImage(renderer: renderer, frame: 0, size: representation.size, scale: 2.0)
        }
        if let image = image, let path = writeCachedImageFile(image, type: "public.png", quality: 0.4) {
            return .single(.temporaryPath(path))
        }
        return .complete()
    }
}

private func fetchCachedStickerAJpegRepresentation(account: Account, resource: MediaResource, representation: CachedStickerAJpegRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    
    let signal: Signal<EngineMediaResource.ResourceData?, NoError>
    
    if resource is LocalFileReferenceMediaResource {
        signal = .single(nil)
    } else {
        signal = TelegramEngine(account: account).resources.data(resource: EngineMediaResource(resource)) |> map(Optional.init)
    }
    
    return signal |> mapToSignal { resourceData in
        return Signal { subscriber in
            
            let complete: Bool
            let resourcePath: String?
            if let resourceData = resourceData {
                resourcePath = resourceData.storagePath
                complete = resourceData.isComplete
            } else if let resource = resource as? LocalFileReferenceMediaResource {
                resourcePath = resource.localFilePath
                complete = true
            } else {
                resourcePath = nil
                complete = false
            }
            
            if let resourcePath = resourcePath, complete {
                if let data = MediaBoxContent.read(path: resourcePath),
                   let image = isolatedWebPRaster(data)?.cgImage ?? isolatedCGImage(data: data) {
                    let colorImage: LoomPixelImage?
                    if let s = representation.size {
                        if s.width > 0, s.height > 0 {
                            colorImage = drawnImage([image], size: s, scale: System.backingScale)
                        } else {
                            colorImage = nil
                        }
                    } else {
                        colorImage = image
                    }
                    let colorQuality: Float = representation.size == nil ? 0.6 : 0.3
                    if let colorImage = colorImage, let path = writeCachedImageFile(colorImage, type: "public.png", quality: colorQuality) {
                        subscriber.putNext(.temporaryPath(path))
                    }
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        } |> runOn(cacheThreadPool)
    }
}

private func cachedScaledPhotoImage(_ data: Data, isLocal: Bool = false, deliverOn threadPool: ThreadPool) -> Signal<LoomPixelImage?, NoError> {
    guard DocumentReceivedMedia.requiresPDFService(data, isLocal: isLocal) else {
        return .single(isolatedCGImage(data: data))
    }
    return Signal { subscriber in
        let request = DocumentClient.shared.renderReceivedPDFPreview(data: data) { page in
            subscriber.putNext(page?.raster.cgImage)
            subscriber.putCompletion()
        }
        return ActionDisposable { request.cancel() }
    } |> deliverOn(threadPool)
}

internal func decodeNonCompressedAnimatedSticker(
    _ data: Data,
    decodeWebPFrame: (Data) -> LoomPixelImage?,
    decodeIsolatedWebP: (Data) -> LoomPixelImage?,
    decodeFallback: (Data) -> LoomPixelImage?
) -> LoomPixelImage? {
    decodeWebPFrame(data) ?? decodeIsolatedWebP(data) ?? decodeFallback(data)
}

internal func scaledImageRepresentationSourceData(_ resourceData: EngineMediaResource.ResourceData) -> Data? {
    resourceData.isComplete ? resourceData.read() : nil
}

private func fetchCachedScaledImageRepresentation(account: Account, resource: MediaResource, representation: CachedScaledImageRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return TelegramEngine(account: account).resources.data(resource: EngineMediaResource(resource)) |> mapToSignal { resourceData in
        return Signal { subscriber in
            if let data = scaledImageRepresentationSourceData(resourceData) {
                return cachedScaledPhotoImage(data, isLocal: resource is LocalFileMediaResource || resource is LocalFileReferenceMediaResource, deliverOn: cacheThreadPool).start(next: { cgImage in
                    guard let cgImage else { return }
                    let size = representation.size
                    guard size.width > 0, size.height > 0 else { return }
                    guard let colorImage = drawnImage([cgImage], size: size, scale: System.backingScale) else { return }
                    if let path = writeCachedImageFile(colorImage, type: "public.jpeg", quality: 0.5) {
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
        return storedThumbnail(type: "public.jpeg", quality: 0.5) {
            let size = representation.size
            guard size.width > 0, size.height > 0,
                  let data = firstFrame.read(),
                  let image = isolatedCGImage(data: data) else { return nil }
            return drawnImage([image], size: size, scale: System.backingScale)
        }
    }
}

private func fetchCachedBlurredWallpaperRepresentation(resourceData: EngineMediaResource.ResourceData) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return storedThumbnail(type: "public.jpeg", quality: 0.5) {
        guard let data = resourceData.read(),
              let image = isolatedCGImage(data: data, displayColorSpace: .displayP3).flatMap(jpegReencodedImage) else { return nil }
        return blurredImage(image, radius: 70)
    }
}

private func fetchCachedSlotRepresentation(data: [(Data, Int32)], representation: CachedSlotMachineRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        var images: [LoomPixelImage] = []
        for (data, frame) in data {
            guard let renderer = LottieRemoteHooks.makeRenderer(data) else {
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
              let colorImage = drawnImage(images, size: CGSize(width: representation.size.width * 2, height: representation.size.height * 2), scale: 1.0) else {
            subscriber.putCompletion()
            return EmptyDisposable
        }
        if let path = writeCachedImageFile(colorImage, type: "public.png", quality: 0.4) {
            subscriber.putNext(.temporaryPath(path))
        }
        subscriber.putCompletion()
        return ActionDisposable {}
    } |> runOn(lottieThreadPool)
}

private func fetchCachedDiceRepresentation(data: Data, representation: CachedDiceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
    return Signal { subscriber in
        if !data.isEmpty,
           let renderer = LottieRemoteHooks.makeRenderer(data),
           let colorImage = renderLottieFrameImage(renderer: renderer, frame: representation.value == diceIdle ? 0 : max(0, renderer.endFrame() - 1), size: representation.size, scale: 2.0) {
            if let path = writeCachedImageFile(colorImage, type: "public.png", quality: 0.4) {
                subscriber.putNext(.temporaryPath(path))
            }
        }
        subscriber.putCompletion()
        return ActionDisposable {}
    } |> runOn(lottieThreadPool)
}

public func getAnimatedStickerThumb(data: Data, size: CGSize = CGSize(width: 512, height: 512)) -> Signal<String?, NoError> {
    return .single(data) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { data -> String? in
        let image = LottieRemoteHooks.makeRenderer(data).map { renderLottieFrameImage(renderer: $0, frame: 0, size: size, scale: 2.0) } ?? isolatedWebPRaster(data)?.cgImage
        let url = URL(fileURLWithPath: temporaryMediaFolder + "temp_as_\(arc4random64()).png")
        return image.flatMap { writeCachedImage($0, to: url, type: "public.png", quality: 1) ? url.path : nil }
    } |> deliverOnMainQueue
}

#if canImport(CoreGraphics)
private func jpegReencodedImage(_ image: LoomPixelImage) -> LoomPixelImage? {
    guard let data = Platform.current.jpegData(image, quality: 1, preservingColorProfile: true), let provider = CGDataProvider(data: data as CFData) else {
        return nil
    }
    return LoomPixelImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}
#else
private func jpegReencodedImage(_ image: LoomPixelImage) -> LoomPixelImage? { image }
#endif
