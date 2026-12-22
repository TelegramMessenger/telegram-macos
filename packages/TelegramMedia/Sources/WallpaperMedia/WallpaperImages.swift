import ImageDecodeXPC
import TelegramMediaImages
import Foundation
import SwiftSignalKit
import TelegramCore
import ObjcUtils
import Postbox
import LoomUI; import Colors
import ColorPalette
import ThemeSettings
import RangeSet
import ImageIO
import FoundationUtils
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

public func settingsBuiltinWallpaperImage(account _: Account, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    return builtinWallpaperData() |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawSettingsBuiltinWallpaperImage(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawSettingsBuiltinWallpaperImage(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> CGContext? {
    arguments.bitmap(scale: scale) { context in
        guard let image = data.fullSizeData.flatMap({ isolatedDrawSvgImageNano($0, arguments.drawingSize) }) else { return }
        let rect = arguments.centered(snappedToBoundingSize(image.size.aspectFilled(arguments.boundingSize), arguments), scale: scale)
        context.draw(patternGradient([0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884].map { PlatformColor(argb: $0) }, arguments), in: rect)
        context.interpolationQuality = .medium
        context.setBlendMode(.softLight)
        context.setAlpha(0.25)
        context.draw(image, in: rect)
    }
}

private func patternGradient(_ colors: [PlatformColor], _ arguments: TransformImageArguments) -> CGImage {
    LoomWallpaperGradient.preview(size: arguments.drawingSize.fitted(CGSize(width: 30, height: 30)), colors: colors.map(\.cgColor))
}

private func chatWallpaperDatas(account: Account, representations: [TelegramMediaImageRepresentation], file: TelegramMediaFile? = nil, webpage: TelegramMediaWebpage? = nil, autoFetchFullSize: Bool = false, isBlurred: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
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
                    smallReference = MediaResourceReference.wallpaper(wallpaper: nil, resource: smallestRepresentation.resource)
                    fullReference = MediaResourceReference.wallpaper(wallpaper: nil, resource: largestRepresentation.resource)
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

public func crossplatformPreview(accountContext: any AccountContextProtocol, palette: ColorPalette, wallpaper: Wallpaper, mode _: PatternWallpaperDrawMode, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    let signal: Signal<Wallpaper, NoError> = moveWallpaperToCache(postbox: accountContext.account.postbox, wallpaper: wallpaper)
    
    return signal |> map { wallpaper in
        return ImageDataTransformation(data: ImageRenderData(nil, nil, false), execute: { arguments, data in
            let preview = MediaRenderHooks.shared.themePreview(palette, wallpaper, generateBackgroundMode(wallpaper, palette: palette, maxSize: WallpaperDimensions.aspectFilled(NSMakeSize(600, 600)), emoticonThemes: accountEmoticonThemes(for: accountContext)))
            return arguments.bitmap(scale: scale) { $0.draw(preview, in: arguments.drawingRect) }
        })
    }
}

public func wallpaperPreview(accountContext: any AccountContextProtocol, palette: ColorPalette, wallpaper: Wallpaper, mode _: PatternWallpaperDrawMode, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    let signal: Signal<Wallpaper, NoError> = moveWallpaperToCache(postbox: accountContext.account.postbox, wallpaper: wallpaper)
    
    return signal |> map { wallpaper in
        return ImageDataTransformation(data: ImageRenderData(nil, nil, false), execute: { arguments, data in
            let preview = generateBackgroundMode(wallpaper, palette: palette, maxSize: WallpaperDimensions.aspectFilled(arguments.boundingSize), emoticonThemes: accountEmoticonThemes(for: accountContext))
            return arguments.bitmap(scale: scale) { context in
                context.translateBy(x: 0, y: arguments.drawingSize.height)
                context.scaleBy(x: 1, y: -1)
                MediaRenderHooks.shared.drawBackground(preview, palette, true, arguments.drawingRect, context)
            }
        })
    }
}

private func patternWallpaperDatas(account: Account, representations: [ImageRepresentationWithReference], mode: PatternWallpaperDrawMode) -> Signal<ImageRenderData, NoError> {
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
            let image = images.fullSize ?? (data.fullSizeComplete ? data.fullSizeData : nil).flatMap { bytes in
                prominent ? decodeMediaImage(bytes, identity: data.fullSizeIdentity, complete: true, maxPixelSize: 960) : decodeFullMediaImage(bytes, identity: data.fullSizeIdentity)
            }
            let colors: [PlatformColor], intensity: CGFloat, rotation: Int32?
            switch arguments.emptyColor {
            case nil:
                let thumbnail = images.thumbnail ?? data.thumbnailData.flatMap { decodeFullMediaImage($0, identity: data.thumbnailIdentity) }
                return drawMediaThumbnail(thumbnail, image: image, isHighQuality: image != nil, arguments: arguments, scale: scale)
            case let .color(color):
                (colors, intensity, rotation) = ([PlatformColor(color).withAlphaComponent(1)], color.alpha, nil)
            case let .gradient(gradient, opacity, angle):
                (colors, intensity, rotation) = (gradient.reversed().map { PlatformColor($0).withAlphaComponent(1) }, opacity, angle)
            default:
                fatalError()
            }
            let bounds = arguments.drawingRect
            return arguments.bitmap(scale: scale) { context in
                if !drawPatternOnly {
                    if palette.isDark, let image {
                        let rect = bounds.focus(image.size.aspectFilled(bounds.size))
                        context.setFillColor(PlatformColor.black.cgColor)
                        context.fill(rect)
                        context.clip(to: rect, mask: image)
                        context.clear(rect)
                        context.setFillColor(PlatformColor.black.withAlphaComponent(0.7).cgColor)
                        context.fill(rect)
                    }
                    if colors.count > 2 {
                        context.saveGState()
                        context.translateBy(x: 0, y: bounds.height)
                        context.scaleBy(x: 1, y: -1)
                        context.draw(patternGradient(colors, arguments), in: bounds)
                        context.restoreGState()
                    } else if colors.count == 2, let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil) {
                        context.saveGState()
                        context.translateBy(x: bounds.midX, y: bounds.midY)
                        context.rotate(by: CGFloat(rotation ?? 0) * CGFloat.pi / -180)
                        context.translateBy(x: -bounds.midX, y: -bounds.midY)
                        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: bounds.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                        context.restoreGState()
                    } else if let color = colors.first {
                        context.setFillColor(color.cgColor)
                        context.fill(bounds)
                    }
                }
                if let image, !palette.isDark {
                    if !drawPatternOnly {
                        context.setBlendMode(.softLight)
                        context.setAlpha(intensity)
                    }
                    context.draw(image, in: arguments.centered(snappedToBoundingSize(arguments.imageSize, arguments), scale: scale))
                }
            }
        })
    }
}

public func chatWallpaper(account: Account, representations: [TelegramMediaImageRepresentation], file: TelegramMediaFile? = nil, webpage: TelegramMediaWebpage? = nil, slug: String? = nil, mode: PatternWallpaperDrawMode, isPattern: Bool, autoFetchFullSize: Bool = false, scale: CGFloat = System.backingScale, isBlurred: Bool = false, synchronousLoad: Bool = false, drawPatternOnly: Bool = false, palette: ColorPalette = theme.colors) -> Signal<ImageDataTransformation, NoError> {
    let signal: Signal<ImageRenderData, NoError>
    if isPattern {
        let reps = representations.map { rep -> ImageRepresentationWithReference in
            if let webpage = webpage, let file = file {
                return ImageRepresentationWithReference(representation: rep, reference: MediaResourceReference.media(media: AnyMediaReference.webPage(webPage: WebpageReference(webpage), media: file), resource: rep.resource))
            } else {
                return ImageRepresentationWithReference(representation: rep, reference: MediaResourceReference.wallpaper(wallpaper: slug != nil ? .slug(slug!) : nil, resource: rep.resource))
            }
        }
        signal = patternWallpaperDatas(account: account, representations: reps, mode: mode)
    } else {
        signal = chatWallpaperDatas(account: account, representations: representations, file: file, webpage: webpage, autoFetchFullSize: autoFetchFullSize, isBlurred: isBlurred, synchronousLoad: synchronousLoad)
    }
    return chatWallpaperInternal(signal, prominent: false, scale: scale, drawPatternOnly: drawPatternOnly, palette: palette)
}

public func patternColor(for color: PlatformColor, intensity: CGFloat, prominent: Bool = false) -> PlatformColor {
    var (hue, saturation, brightness) = color.hsb
    if brightness > 0.5 {
        brightness = max(0.0, brightness * 0.65)
    } else {
        brightness = max(0.0, min(1.0, 1.0 - brightness * 0.65))
    }
    saturation = min(1.0, saturation + 0.05 + 0.1 * (1.0 - saturation))
    return PlatformColor(hue: hue, saturation: saturation, brightness: brightness, alpha: (prominent ? 0.5 : 0.4) * intensity)
}
