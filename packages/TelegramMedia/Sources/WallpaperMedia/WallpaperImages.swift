import ImageDecodeXPC
import TelegramMediaImages
import Foundation
import SwiftSignalKit
import TelegramCore
import LoomUI; import LoomCore; import Colors
import ColorPalette
import ThemeSettings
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

public func settingsBuiltinWallpaperImage(scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    return builtinWallpaperData() |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawSettingsBuiltinWallpaperImage(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawSettingsBuiltinWallpaperImage(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    arguments.picture(scale: scale) { drawing in
        guard let image = data.fullSizeData.flatMap({ isolatedSvgRaster($0, arguments.drawingSize)?.cgImage }) else { return }
        let rect = arguments.centered(snappedToBoundingSize(image.size.aspectFilled(arguments.boundingSize), arguments), scale: scale)
        drawing.draw(patternGradient([0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884].map { PlatformColor(argb: $0) }, arguments), in: rect)
        drawing.draw(image, in: rect, quality: .medium, blend: .softLight, opacity: 0.25)
    }
}

private func patternGradient(_ colors: [PlatformColor], _ arguments: TransformImageArguments) -> LoomPixelImage {
    LoomWallpaperGradient.preview(size: arguments.drawingSize.fitted(CGSize(width: 30, height: 30)), colors: colors.map(\.cgColor))
}

private func chatWallpaperDatas(account: Account, representations: [TelegramMediaImageRepresentation], file: TelegramMediaFile? = nil, webpage: TelegramMediaWebpage? = nil, isBlurred: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
    guard let small = firstImageRepresentation(representations)?.resource, let large = largestImageRepresentation(representations)?.resource else { return .never() }
    let resources = TelegramEngine(account: account).resources, blurred = isBlurred ? CachedBlurredWallpaperRepresentation() : nil
    let media = webpage.flatMap { page in file.map { AnyMediaReference.webPage(webPage: WebpageReference(page), media: $0) } }
    func fetch(_ resource: TelegramMediaResource) -> Signal<EngineFetchResourceSourceType, EngineFetchResourceError> {
        let reference = media.map { MediaResourceReference.media(media: $0, resource: resource) } ?? .wallpaper(wallpaper: nil, resource: resource)
        return resources.fetch(reference: reference, userLocation: .other, userContentType: .other, statsCategory: .image)
    }
    let fullSize = (blurred.map { resources.cachedRepresentation(resource: EngineMediaResource(large), representation: $0, complete: false, attemptSynchronously: synchronousLoad) }
        ?? resources.data(resource: EngineMediaResource(large), attemptSynchronously: synchronousLoad)) |> map { $0.mediaResourceData }
    let thumbnail = resources.data(resource: EngineMediaResource(small), attemptSynchronously: synchronousLoad) |> whileFetching(fetch(small)) |> map { $0.mediaResourceData.content(of: small) }
    return pictureData(fullSize, of: large, as: blurred, fetching: fetch(large), thumbnail: thumbnail) |> filter { $0.thumbnailData != nil || $0.fullSizeData != nil }
}

public enum PatternWallpaperDrawMode {
    case thumbnail
    case screen
}

public func crossplatformPreview(accountContext: any AccountContextProtocol, palette: ColorPalette, wallpaper: Wallpaper, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    let signal: Signal<Wallpaper, NoError> = moveWallpaperToCache(engine: accountContext.engine, wallpaper: wallpaper)
    
    return signal |> map { wallpaper in
        return ImageDataTransformation(data: ImageRenderData(nil, nil, false), execute: { arguments, data in
            let background = generateBackgroundMode(wallpaper, palette: palette, maxSize: WallpaperDimensions.aspectFilled(NSMakeSize(600, 600)), emoticonThemes: accountEmoticonThemes(for: accountContext))
            let preview = renderThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: background)
            return arguments.picture(scale: scale) { $0.draw(preview, in: arguments.drawingRect) }
        })
    }
}

public func wallpaperPreview(accountContext: any AccountContextProtocol, palette: ColorPalette, wallpaper: Wallpaper, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    let signal: Signal<Wallpaper, NoError> = moveWallpaperToCache(engine: accountContext.engine, wallpaper: wallpaper)
    
    return signal |> map { wallpaper in
        return ImageDataTransformation(data: ImageRenderData(nil, nil, false), execute: { arguments, data in
            let preview = generateBackgroundMode(wallpaper, palette: palette, maxSize: WallpaperDimensions.aspectFilled(arguments.boundingSize), emoticonThemes: accountEmoticonThemes(for: accountContext))
            let image = themeBackgroundImage(arguments.drawingSize, scale: scale, palette: palette, bubbled: true, background: preview)
            return arguments.picture(scale: scale) { drawing in
                guard let image else { return }
                drawing.mirror(vertically: true)
                drawing.draw(image, in: arguments.drawingRect, quality: .none)
            }
        })
    }
}

private func patternWallpaperDatas(account: Account, representations: [ImageRepresentationWithReference], mode: PatternWallpaperDrawMode) -> Signal<ImageRenderData, NoError> {
    let pictures = representations.map(\.representation), resources = TelegramEngine(account: account).resources
    guard let small = firstImageRepresentation(pictures), let large = largestImageRepresentation(pictures),
          let smallReference = representations.first(where: { $0.representation == small })?.reference,
          let largeReference = representations.first(where: { $0.representation == large })?.reference else { return .never() }
    let mask = CachedPatternWallpaperMaskRepresentation(size: mode == .thumbnail ? large.dimensions.size.fitted(CGSize(width: 640, height: 640)) : nil)
    func masked(_ resource: TelegramMediaResource, fetch: Bool = true) -> Signal<EngineRawMediaResourceData, NoError> {
        resources.cachedRepresentation(resource: EngineMediaResource(resource), representation: mask, complete: false, fetch: fetch) |> map { $0.mediaResourceData }
    }
    func fetched(_ reference: MediaResourceReference) -> Signal<EngineFetchResourceSourceType, EngineFetchResourceError> {
        resources.fetch(reference: reference, userLocation: .other, userContentType: .other)
    }
    let thumbnail = masked(small.resource) |> whileFetching(fetched(smallReference)) |> map { $0.content(of: small.resource, as: mask) }
    return pictureData(masked(large.resource), first: masked(large.resource, fetch: false), of: large.resource, as: mask, fetching: fetched(largeReference), thumbnail: thumbnail)
}

private enum WallpaperPreparedImageState {
    case active(fullSize: LoomPixelImage?, thumbnail: LoomPixelImage?)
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

private func decodeWallpaperImages(_ requests: [(Data, ImageDecodeOptions)], completion: @escaping ([LoomPixelImage?]) -> Void) {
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

func chatWallpaperInternal(_ signal: Signal<ImageRenderData, NoError>, prominent: Bool, scale: CGFloat, drawPatternOnly: Bool, palette: ColorPalette, decodeImages: @escaping ([(Data, ImageDecodeOptions)], @escaping ([LoomPixelImage?]) -> Void) -> Void = decodeWallpaperImages) -> Signal<ImageDataTransformation, NoError> {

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
            let retainImages: ([LoomPixelImage?]) -> Void = { images in
                _ = preparedImages.modify { previous in
                    guard case let .active(fullSize, thumbnail) = previous else { return previous }
                    return .active(fullSize: fullSizeIndex.flatMap { images[$0] } ?? fullSize, thumbnail: thumbnailIndex.flatMap { images[$0] } ?? thumbnail)
                }
                completion()
            }
            decodeImages(requests, retainImages)
        }, execute: { arguments, data in
            let images: (fullSize: LoomPixelImage?, thumbnail: LoomPixelImage?)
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
            return arguments.picture(scale: scale) { drawing in
                if !drawPatternOnly {
                    if palette.isDark, let image {
                        let rect = bounds.focus(image.size.aspectFilled(bounds.size))
                        drawing.fill(rect)
                        drawing.clip(to: rect, mask: image)
                        drawing.clear(rect)
                        drawing.fill(rect, PlatformColor.black.withAlphaComponent(0.7).cgColor)
                    }
                    if colors.count > 2 {
                        drawing.isolated {
                            $0.mirror(vertically: true, about: CGPoint(x: bounds.midX, y: bounds.midY))
                            $0.draw(patternGradient(colors, arguments), in: bounds)
                        }
                    } else if colors.count == 2 {
                        drawing.fillGradient(colors.map(\.cgColor), in: bounds, degrees: CGFloat(rotation ?? 0))
                    } else if let color = colors.first {
                        drawing.fill(bounds, color.cgColor)
                    }
                }
                if let image, !palette.isDark {
                    let rect = arguments.centered(snappedToBoundingSize(arguments.imageSize, arguments), scale: scale)
                    if drawPatternOnly { drawing.draw(image, in: rect) } else { drawing.draw(image, in: rect, blend: .softLight, opacity: intensity) }
                }
            }
        })
    }
}

public func chatWallpaper(account: Account, representations: [TelegramMediaImageRepresentation], file: TelegramMediaFile? = nil, webpage: TelegramMediaWebpage? = nil, slug: String? = nil, mode: PatternWallpaperDrawMode, isPattern: Bool, scale: CGFloat = System.backingScale, isBlurred: Bool = false, synchronousLoad: Bool = false, drawPatternOnly: Bool = false, palette: ColorPalette = theme.colors) -> Signal<ImageDataTransformation, NoError> {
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
        signal = chatWallpaperDatas(account: account, representations: representations, file: file, webpage: webpage, isBlurred: isBlurred, synchronousLoad: synchronousLoad)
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
