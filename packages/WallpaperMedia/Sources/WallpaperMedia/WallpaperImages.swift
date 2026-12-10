import ImageDecodeXPC
import TelegramMediaImages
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

private func builtinWallpaperData() -> Signal<ImageRenderData, NoError> {
    return Signal { subscriber in
        if let filePath = Bundle.main.path(forResource: "builtin-wallpaper-svg", ofType: nil), let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)) {
            subscriber.putNext(ImageRenderData(nil, data, true))
        }
        subscriber.putCompletion()
        
        return EmptyDisposable
    } |> runOn(Queue.concurrentDefaultQueue())
}

public func settingsBuiltinWallpaperImage(account: Account, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    return builtinWallpaperData() |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawSettingsBuiltinWallpaperImage(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawSettingsBuiltinWallpaperImage(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

    var fullSizeImage: CGImage?
    if let data = data.fullSizeData, let image = isolatedDrawSvgImageNano(data, arguments.drawingSize, nil) {
        fullSizeImage = image._cgImage
    }
    if let fullSizeImage = fullSizeImage {
        let drawingRect = arguments.drawingRect
        var fittedSize = snappedToBoundingSize(fullSizeImage.size.aspectFilled(drawingRect.size), arguments)

        let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)


        context.withFlippedContext { c in


            let preview = AnimatedGradientBackgroundView.generatePreview(size: arguments.drawingSize.fitted(.init(width: 30, height: 30)), colors: [0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884].map { .init(argb: $0) })

            c.setBlendMode(.normal)
            c.draw(preview, in: fittedRect)

            c.interpolationQuality = .medium
            c.setBlendMode(.softLight)
            c.setAlpha(0.25)
            c.draw(fullSizeImage, in: fittedRect)
        }
    }

    addCorners(context, arguments: arguments, scale: scale)

    return context
}

private func chatWallpaperDatas(account: Account, representations: [TelegramMediaImageRepresentation], file: TelegramMediaFile? = nil, webpage: TelegramMediaWebpage? = nil, slug: String? = nil, autoFetchFullSize: Bool = false, isBlurred: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
    if let smallestRepresentation = firstImageRepresentation(representations), let largestRepresentation = largestImageRepresentation(representations) {
        let fullRepresentation: CachedMediaResourceRepresentation? = isBlurred ? CachedBlurredWallpaperRepresentation() : nil
        let maybeFullSize: Signal<MediaResourceData, NoError>
        if isBlurred {
            maybeFullSize = account.postbox.mediaBox.cachedResourceRepresentation(largestRepresentation.resource, representation: CachedBlurredWallpaperRepresentation(), complete: false, attemptSynchronously: synchronousLoad)
        } else {
            maybeFullSize = account.postbox.mediaBox.resourceData(largestRepresentation.resource, attemptSynchronously: synchronousLoad)
        }
        
        let firstFullSize: Signal<MediaResourceData, NoError> = maybeFullSize |> take(1)
        let mapped: Signal<ImageRenderData, NoError> = firstFullSize |> mapToSignal { (maybeData: MediaResourceData) -> Signal<ImageRenderData, NoError> in
            if maybeData.complete {
                let loadedData: Data? = maybeData.read()
                let identity = mediaDecodeIdentity(largestRepresentation.resource, representation: fullRepresentation, data: loadedData)
                return .single(ImageRenderData(nil, loadedData, true, fullSizeIdentity: identity))
            } else {
                let smallReference: MediaResourceReference
                let fullReference: MediaResourceReference
                if let webpage = webpage, let file = file {
                    let mediaRef = AnyMediaReference.webPage(webPage: WebpageReference(webpage), media: file)
                    smallReference = MediaResourceReference.media(media: mediaRef, resource: smallestRepresentation.resource)
                    fullReference = MediaResourceReference.media(media: mediaRef, resource: largestRepresentation.resource)
                } else {
                    smallReference = MediaResourceReference.wallpaper(wallpaper: slug != nil ? .slug(slug!) : nil, resource: smallestRepresentation.resource)
                    fullReference = MediaResourceReference.wallpaper(wallpaper: slug != nil ? .slug(slug!) : nil, resource: largestRepresentation.resource)
                }
                
                let fetchedThumbnail: Signal<FetchResourceSourceType, FetchResourceError> = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: smallReference, statsCategory: .image)
                let fetchedFullSize: Signal<FetchResourceSourceType, FetchResourceError> = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: fullReference, statsCategory: .image)
                
                let thumbnail = Signal<(Data?, String?), NoError> { subscriber in
                    let fetchedDisposable = fetchedThumbnail.start()
                    let thumbnailDisposable = account.postbox.mediaBox.resourceData(smallestRepresentation.resource, attemptSynchronously: synchronousLoad).start(next: { (next: MediaResourceData) in
                        let data: Data? = next.size == 0 ? nil : next.read()
                        subscriber.putNext((data, mediaDecodeIdentity(smallestRepresentation.resource, data: data, complete: next.complete)))
                    }, error: subscriber.putError, completed: subscriber.putCompletion)
                    
                    return ActionDisposable {
                        fetchedDisposable.dispose()
                        thumbnailDisposable.dispose()
                    }
                }
                
                let fullSizeData: Signal<ImageRenderData, NoError>
                
                if autoFetchFullSize {
                    fullSizeData = Signal<ImageRenderData, NoError> { subscriber in
                        let fetchedFullSizeDisposable = fetchedFullSize.start()
                        
                        let fetchData: Signal<MediaResourceData, NoError>
                        if isBlurred {
                            fetchData = account.postbox.mediaBox.cachedResourceRepresentation(largestRepresentation.resource, representation: CachedBlurredWallpaperRepresentation(), complete: false, attemptSynchronously: synchronousLoad)
                        } else {
                            fetchData = account.postbox.mediaBox.resourceData(largestRepresentation.resource, attemptSynchronously: synchronousLoad)
                        }
                        
                        let fullSizeDisposable = fetchData.start(next: { (next: MediaResourceData) in
                            let data: Data? = next.size == 0 ? nil : next.read()
                            let identity = mediaDecodeIdentity(largestRepresentation.resource, representation: fullRepresentation, data: data, complete: next.complete)
                            subscriber.putNext(ImageRenderData(nil, data, next.complete, fullSizeIdentity: identity))
                        }, error: subscriber.putError, completed: subscriber.putCompletion)
                        
                        return ActionDisposable {
                            fetchedFullSizeDisposable.dispose()
                            fullSizeDisposable.dispose()
                        }
                    }
                } else {
                    let rawFullSize: Signal<MediaResourceData, NoError> = account.postbox.mediaBox.resourceData(largestRepresentation.resource)
                    fullSizeData = rawFullSize |> map { (next: MediaResourceData) -> ImageRenderData in
                        let data: Data? = next.size == 0 ? nil : next.read()
                        let identity = mediaDecodeIdentity(largestRepresentation.resource, data: data, complete: next.complete)
                        return ImageRenderData(nil, data, next.complete, fullSizeIdentity: identity)
                    }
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

public enum PatternWallpaperDrawMode {
    case thumbnail
    case screen
}

public func crossplatformPreview(accountContext: any AccountContextProtocol, palette: ColorPalette, wallpaper: Wallpaper, webpage: TelegramMediaWebpage? = nil, mode: PatternWallpaperDrawMode, autoFetchFullSize: Bool = false, scale: CGFloat = System.backingScale, isBlurred: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal: Signal<Wallpaper, NoError> = moveWallpaperToCache(postbox: accountContext.account.postbox, wallpaper: wallpaper)
    
    return signal |> map { wallpaper in
        return ImageDataTransformation(data: ImageRenderData(nil, nil, false), execute: { arguments, data in
            
            let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)
            let preview = WallpaperMediaHooks.shared.themePreview(palette, wallpaper, generateBackgroundMode(wallpaper, palette: palette, maxSize: WallpaperDimensions.aspectFilled(NSMakeSize(600, 600)), emoticonThemes: accountEmoticonThemes(for: accountContext)))
            
            context.withContext { ctx in
                ctx.draw(preview, in: arguments.drawingRect)
            }
            
            addCorners(context, arguments: arguments, scale: arguments.scale)
            
            return context
        })
    }
}

public func wallpaperPreview(accountContext: any AccountContextProtocol, palette: ColorPalette, wallpaper: Wallpaper, mode: PatternWallpaperDrawMode, autoFetchFullSize: Bool = false, scale: CGFloat = System.backingScale, isBlurred: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal: Signal<Wallpaper, NoError> = moveWallpaperToCache(postbox: accountContext.account.postbox, wallpaper: wallpaper)
    
    return signal |> map { wallpaper in
        return ImageDataTransformation(data: ImageRenderData(nil, nil, false), execute: { arguments, data in
            
            let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)
            let preview = generateBackgroundMode(wallpaper, palette: palette, maxSize: WallpaperDimensions.aspectFilled(arguments.boundingSize), emoticonThemes: accountEmoticonThemes(for: accountContext))
            
            
            context.withContext { ctx in
                ctx.translateBy(x: arguments.drawingSize.width / 2.0, y: arguments.drawingSize.height / 2.0)
                ctx.rotate(by: 180 * CGFloat.pi / -180.0)
                ctx.scaleBy(x: -1, y: 1)
                ctx.translateBy(x: -arguments.drawingSize.width / 2.0, y: -arguments.drawingSize.height / 2.0)
                
                WallpaperMediaHooks.shared.drawBackground(preview, palette, true, arguments.drawingRect, ctx)
            }
            
            addCorners(context, arguments: arguments, scale: arguments.scale)
            
            return context
        })
    }
}

private func patternWallpaperDatas(account: Account, representations: [ImageRepresentationWithReference], mode: PatternWallpaperDrawMode, autoFetchFullSize: Bool = false) -> Signal<ImageRenderData, NoError> {
    if let smallestRepresentation = firstImageRepresentation(representations.map({ $0.representation })), let largestRepresentation = largestImageRepresentation(representations.map({ $0.representation })), let smallestIndex = representations.firstIndex(where: { $0.representation == smallestRepresentation }), let largestIndex = representations.firstIndex(where: { $0.representation == largestRepresentation }) {
        
        let size: CGSize?
        switch mode {
        case .thumbnail:
            size = largestRepresentation.dimensions.size.fitted(CGSize(width: 640.0, height: 640.0))
        default:
            size = nil
        }
        let maskRepresentation = CachedPatternWallpaperMaskRepresentation(size: size)
        let maybeFullSize = account.postbox.mediaBox.cachedResourceRepresentation(largestRepresentation.resource, representation: maskRepresentation, complete: false, fetch: false)
        
        let signal = maybeFullSize
            |> take(1)
            |> mapToSignal { maybeData -> Signal<ImageRenderData, NoError> in
                if maybeData.complete {
                    let loadedData: Data? = maybeData.read()
                    return .single(ImageRenderData(nil, loadedData, true, fullSizeIdentity: mediaDecodeIdentity(largestRepresentation.resource, representation: maskRepresentation, data: loadedData)))
                } else {
                    let fetchedThumbnail = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: representations[smallestIndex].reference)
                    let fetchedFullSize = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: representations[largestIndex].reference)
                    
                    let thumbnailResource = representations[smallestIndex].representation.resource
                    let thumbnailData = Signal<(Data?, String?), NoError> { subscriber in
                        let fetchedDisposable = fetchedThumbnail.start()
                        let thumbnailDisposable = account.postbox.mediaBox.cachedResourceRepresentation(thumbnailResource, representation: maskRepresentation, complete: false, fetch: true).start(next: { next in
                            let data = next.size == 0 ? nil : next.read()
                            subscriber.putNext((data, mediaDecodeIdentity(thumbnailResource, representation: maskRepresentation, data: data, complete: next.complete)))
                        }, error: subscriber.putError, completed: subscriber.putCompletion)
                        
                        return ActionDisposable {
                            fetchedDisposable.dispose()
                            thumbnailDisposable.dispose()
                        }
                    }
                    
                    let fullSizeResource = representations[largestIndex].representation.resource
                    let fullSizeData = Signal<(Data?, Bool, String?), NoError> { subscriber in
                        let fetchedFullSizeDisposable = fetchedFullSize.start()
                        let fullSizeDisposable = account.postbox.mediaBox.cachedResourceRepresentation(fullSizeResource, representation: maskRepresentation, complete: false, fetch: true).start(next: { next in
                            let data = next.size == 0 ? nil : next.read()
                            subscriber.putNext((data, next.complete, mediaDecodeIdentity(fullSizeResource, representation: maskRepresentation, data: data, complete: next.complete)))
                        }, error: subscriber.putError, completed: subscriber.putCompletion)
                        
                        return ActionDisposable {
                            fetchedFullSizeDisposable.dispose()
                            fullSizeDisposable.dispose()
                        }
                    }
                    
                    return thumbnailData |> mapToSignal { thumbnailData, thumbnailIdentity in
                        return fullSizeData |> map { (fullSizeData, complete, fullSizeIdentity) in
                            return ImageRenderData(thumbnailData, fullSizeData, complete, thumbnailIdentity: thumbnailIdentity, fullSizeIdentity: fullSizeIdentity)
                        }
                    }
                }
        }
        
        return signal
    } else {
        return .never()
    }
}

private enum WallpaperPreparedImageState {
    case active(fullSize: CGImage?, thumbnail: CGImage?)
    case released
    case obsolete
}

private typealias WallpaperPreparedImages = Atomic<WallpaperPreparedImageState>

private func wallpaperTransformations(_ signal: Signal<ImageRenderData, NoError>, transform: @escaping (ImageRenderData, WallpaperPreparedImages) -> ImageDataTransformation) -> Signal<ImageDataTransformation, NoError> {
    return Signal { subscriber in
        let latest = Atomic<(completed: Bool, setImages: ((WallpaperPreparedImageState) -> Void)?)?>(value: (false, nil))
        let disposable = signal.start(next: { data in
            let images = WallpaperPreparedImages(value: .active(fullSize: nil, thumbnail: nil))
            _ = latest.modify { state in
                guard let state = state else {
                    _ = images.swap(.obsolete)
                    return nil
                }
                state.setImages?(.obsolete)
                return (state.completed, { [weak images] state in
                    _ = images?.swap(state)
                })
            }
            subscriber.putNext(transform(data, images))
        }, completed: {
            _ = latest.modify { state in state.map { (true, $0.setImages) } }
            subscriber.putCompletion()
        })
        return ActionDisposable {
            disposable.dispose()
            _ = latest.modify { state in
                guard let state = state, !state.completed else { return state }
                state.setImages?(.released)
                return nil
            }
        }
    }
}

private func decodeWallpaperImages(_ requests: [(Data, ImageDecodeOptions)], completion: @escaping ([CGImage?]) -> Void) {
    let cachedImages = ImageDecodeCacheLookup.perform {
        requests.map { ImageDecodeClient.shared.decodeSynchronously($0.0, options: $0.1)?.image }
    }.value
    if cachedImages.allSatisfy({ $0 != nil }) {
        completion(cachedImages)
    } else {
        ImageDecodeClient.shared.decodeBatch(requests) { results in
            completion(results.map { $0?.image })
        }
    }
}

func chatWallpaperInternal(_ signal: Signal<ImageRenderData, NoError>, prominent: Bool, scale: CGFloat, drawPatternOnly: Bool, palette: ColorPalette, decodeImages: @escaping ([(Data, ImageDecodeOptions)], @escaping ([CGImage?]) -> Void) -> Void = decodeWallpaperImages) -> Signal<ImageDataTransformation, NoError> {

    return wallpaperTransformations(signal) { data, preparedImages in
        return ImageDataTransformation(data: data, prepare: { _, data, completion in
            guard case let .active(fullSize, thumbnail) = preparedImages.with({ $0 }) else {
                completion()
                return
            }
            var requests: [(Data, ImageDecodeOptions)] = []
            var fullSizeIndex: Int?
            var thumbnailIndex: Int?
            if fullSize == nil, let fullSizeData = data.fullSizeData, data.fullSizeComplete {
                fullSizeIndex = requests.count
                var options = ImageDecodeOptions(maxPixelSize: prominent ? 960 : 4096, thumbnail: prominent, transform: false)
                options.sourceIdentity = data.fullSizeIdentity
                requests.append((fullSizeData, options))
            }
            if thumbnail == nil, let thumbnailData = data.thumbnailData {
                thumbnailIndex = requests.count
                var options = ImageDecodeOptions(thumbnail: false, transform: false)
                options.sourceIdentity = data.thumbnailIdentity
                requests.append((thumbnailData, options))
            }
            if requests.isEmpty {
                completion()
                return
            }
            let retainImages: ([CGImage?]) -> Void = { images in
                _ = preparedImages.modify { previous in
                    guard case let .active(fullSize, thumbnail) = previous else { return previous }
                    return .active(fullSize: fullSizeIndex.flatMap { images[$0] } ?? fullSize, thumbnail: thumbnailIndex.flatMap { images[$0] } ?? thumbnail)
                }
                completion()
            }
            decodeImages(requests, retainImages)
        }, execute: { arguments, data in
            let images: (fullSize: CGImage?, thumbnail: CGImage?)
            switch preparedImages.with({ $0 }) {
            case let .active(fullSize, thumbnail):
                images = (fullSize, thumbnail)
            case .released:
                images = (nil, nil)
            case .obsolete:
                return nil
            }
            var fullSizeImage = images.fullSize
            if fullSizeImage == nil, let fullSizeData = data.fullSizeData, data.fullSizeComplete {

                if prominent {
                    let options = NSMutableDictionary()
                    options.setValue(960 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                    options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
                    if let imageSource = remoteImageSourceCreateWithData(fullSizeData as CFData, nil, sourceIdentity: data.fullSizeIdentity), let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options) {
                        fullSizeImage = image
                    }
                } else {
                    let options = NSMutableDictionary()
                    options[kCGImageSourceShouldCache as NSString] = false as NSNumber
                    if let imageSource = remoteImageSourceCreateWithData(fullSizeData as CFData, nil, sourceIdentity: data.fullSizeIdentity), let image = remoteImageSourceCreateImageAtIndex(imageSource, 0, options as CFDictionary) {
                        fullSizeImage = image
                    }
                }
            }

            let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)
            
            let thumbnailData = data.thumbnailData
            
            let drawingRect = arguments.drawingRect
            var fittedSize = snappedToBoundingSize(arguments.imageSize, arguments)
            
            let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)
        
            
            var thumbnailImage = images.thumbnail
            let options = NSMutableDictionary()
            options[kCGImageSourceShouldCache as NSString] = false as NSNumber
            
            if thumbnailImage == nil, let thumbnailData = thumbnailData, let imageSource = remoteImageSourceCreateWithData(thumbnailData as CFData, options, sourceIdentity: data.thumbnailIdentity), let image = remoteImageSourceCreateImageAtIndex(imageSource, 0, options) {
                thumbnailImage = image
            }
            
            var blurredThumbnailImage: CGImage?
            if let thumbnailImage = thumbnailImage {
                let thumbnailSize = CGSize(width: thumbnailImage.width, height: thumbnailImage.height)
                let thumbnailContextSize = thumbnailSize.aspectFitted(CGSize(width: 150.0, height: 150.0))
                let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
                thumbnailContext.withFlippedContext { c in
                    c.interpolationQuality = .none
                    c.draw(thumbnailImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
                }
                telegramFastBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)
                
                blurredThumbnailImage = thumbnailContext.generateImage()
            }
            
            
            if let combinedColor = arguments.emptyColor {
                
                let colors:[NSColor]
                let intensity: CGFloat
                let rotation: Int32?
                switch combinedColor {
                case let .color(combinedColor):
                    let color = combinedColor.withAlphaComponent(1.0)
                    intensity = combinedColor.alpha
                    colors = [color]
                    rotation = nil
                case let .gradient(_colors, _intensity, _rotation):
                    intensity = _intensity
                    colors = _colors.reversed().map { $0.withAlphaComponent(1.0) }
                    rotation = _rotation
                default:
                    fatalError()
                }
                
                let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)
                context.withFlippedContext { c in
                    c.setBlendMode(.normal)

                    if !drawPatternOnly {
                        
                        if palette.isDark, let image = fullSizeImage {
                            let size = image.size.aspectFilled(arguments.drawingRect.size)
                            let rect = arguments.drawingRect.focus(size)

                            c.clear(rect)
                            c.setFillColor(NSColor.black.cgColor)
                            c.fill(rect)
                            c.clip(to: rect, mask: image)
                            
                            c.clear(rect)
                            c.setFillColor(NSColor.black.withAlphaComponent(0.7).cgColor)
                            c.fill(rect)
                        }
                        
                        if !colors.isEmpty {
                            if colors.count == 1, let color = colors.first {
                                c.setFillColor(color.cgColor)
                                c.fill(arguments.drawingRect)
                            } else {
                                if colors.count <= 2 {
                                    let gradientColors = colors.map { $0.cgColor } as CFArray
                                    let delta: CGFloat = 1.0 / (CGFloat(colors.count) - 1.0)

                                    var locations: [CGFloat] = []
                                    for i in 0 ..< colors.count {
                                        locations.append(delta * CGFloat(i))
                                    }
                                    let colorSpace = CGColorSpaceCreateDeviceRGB()
                                    let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: &locations)!
                                    
                                    c.saveGState()
                                    c.translateBy(x: arguments.drawingSize.width / 2.0, y: arguments.drawingSize.height / 2.0)
                                    c.rotate(by: CGFloat(rotation ?? 0) * CGFloat.pi / -180.0)
                                    c.translateBy(x: -arguments.drawingSize.width / 2.0, y: -arguments.drawingSize.height / 2.0)
                                    
                                    c.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: arguments.drawingSize.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                                    c.restoreGState()
                                } else {
                                    let preview = AnimatedGradientBackgroundView.generatePreview(size: arguments.drawingSize.fitted(.init(width: 30, height: 30)), colors: colors)

                                    c.saveGState()
                                    c.translateBy(x: arguments.drawingSize.width / 2.0, y: arguments.drawingSize.height / 2.0)
                                    c.scaleBy(x: 1.0, y: -1.0)
                                    c.translateBy(x: -arguments.drawingSize.width / 2.0, y: -arguments.drawingSize.height / 2.0)
                                    c.draw(preview, in: arguments.drawingSize.bounds)
                                    c.restoreGState()
                                }
                            }
                        }
                    }
                    
                    if let fullSizeImage = fullSizeImage, !palette.isDark {
                        if !drawPatternOnly {
                            c.setBlendMode(.softLight)
                            c.setAlpha(intensity)
                        }
                        c.draw(fullSizeImage, in: fittedRect)
                    }
                    
                }
                addCorners(context, arguments: arguments, scale: scale)
                return context
               
            } else {
                context.withFlippedContext(isHighQuality: fullSizeImage != nil, { c in
                    c.setBlendMode(.copy)
                    if arguments.imageSize.width < arguments.boundingSize.width || arguments.imageSize.height < arguments.boundingSize.height {
                        //c.setFillColor(NSColor(white: 0.0, alpha: 0.4).cgColor)
                        c.fill(arguments.drawingRect)
                    }
                    
                    c.setBlendMode(.copy)
                    if let blurredThumbnailImage = blurredThumbnailImage {
                        c.interpolationQuality = .low
                        c.draw(blurredThumbnailImage, in: fittedRect)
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
        })
    }
}

public func chatWallpaper(account: Account, representations: [TelegramMediaImageRepresentation], file: TelegramMediaFile? = nil, webpage: TelegramMediaWebpage? = nil, slug: String? = nil, mode: PatternWallpaperDrawMode, isPattern: Bool, autoFetchFullSize: Bool = false, scale: CGFloat = System.backingScale, isBlurred: Bool = false, synchronousLoad: Bool = false, drawPatternOnly: Bool = false, palette: ColorPalette = theme.colors) -> Signal<ImageDataTransformation, NoError> {
    var prominent = false
    if case .thumbnail = mode {
        prominent = false
    }
    let signal: Signal<ImageRenderData, NoError>
    if isPattern {
        let reps = representations.map { rep -> ImageRepresentationWithReference in
            if let webpage = webpage, let file = file {
                return ImageRepresentationWithReference(representation: rep, reference: MediaResourceReference.media(media: AnyMediaReference.webPage(webPage: WebpageReference(webpage), media: file), resource: rep.resource))
            } else {
                return ImageRepresentationWithReference(representation: rep, reference: MediaResourceReference.wallpaper(wallpaper: slug != nil ? .slug(slug!) : nil, resource: rep.resource))
            }
        }
        signal = patternWallpaperDatas(account: account, representations: reps, mode: mode, autoFetchFullSize: autoFetchFullSize)
    } else {
        signal = chatWallpaperDatas(account: account, representations: representations, file: file, webpage: webpage, autoFetchFullSize: autoFetchFullSize, isBlurred: isBlurred, synchronousLoad: synchronousLoad)
    }
    return chatWallpaperInternal(signal, prominent: prominent, scale: scale, drawPatternOnly: drawPatternOnly, palette: palette)
}

public func patternColor(for color: NSColor, intensity: CGFloat, prominent: Bool = false) -> NSColor {
    var hue:  CGFloat = 0.0
    var saturation: CGFloat = 0.0
    var brightness: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
    if brightness > 0.5 {
        brightness = max(0.0, brightness * 0.65)
    } else {
        brightness = max(0.0, min(1.0, 1.0 - brightness * 0.65))
    }
    saturation = min(1.0, saturation + 0.05 + 0.1 * (1.0 - saturation))
    alpha = (prominent ? 0.5 : 0.4) * intensity
    return NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: alpha)
}
