import ColorPalette
import Colors
import Foundation
import ImageDecodeXPC
import LoomApp
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramRust
import TelegramTheme
import TelegramUtils
import ThemeSettings

private func wallpaperPlan(_ mode: UInt8, _ values: Double...) -> [Double] {
    var input: [UInt8] = [mode]
    for value in values { input.append(littleEndian: value.bitPattern) }
    guard let out = telegram_images_file_header(2, input, input.count).bytes else { return [] }
    var reader = TelegramRustReader(out)
    return (0 ..< out.count / 8).compactMap { _ in reader.f64() }
}

private func wallpaperSize(_ kind: Double, _ size: CGSize = .zero) -> CGSize {
    let out = wallpaperPlan(3, kind, Double(size.width), Double(size.height))
    return out.count == 2 ? CGSize(width: out[0], height: out[1]) : size
}

public func settingsBuiltinWallpaperImage(scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    Signal<ImageRenderData, NoError> { subscriber in
        if let filePath = Bundle.main.path(forResource: "builtin-wallpaper-svg", ofType: nil), let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)) {
            subscriber.putNext(ImageRenderData(nil, data, true))
        }
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue.concurrentDefaultQueue()) |> map { data in
        ImageDataTransformation(data: data, execute: { drawSettingsBuiltinWallpaperImage(arguments: $0, data: $1, scale: scale) })
    }
}

func drawSettingsBuiltinWallpaperImage(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    arguments.picture(scale: scale) { drawing in
        guard let image = data.fullSizeData.flatMap({ isolatedSvgRaster($0, arguments.drawingSize)?.cgImage }) else { return }
        let out = wallpaperPlan(2, Double(image.size.width), Double(image.size.height), Double(arguments.boundingSize.width), Double(arguments.boundingSize.height), Double(arguments.drawingSize.width), Double(arguments.drawingSize.height), Double(scale))
        guard out.count == 11 else { return }
        let rect = CGRect(x: out[0], y: out[1], width: out[2], height: out[3])
        let colors = out[7 ..< 11].map { PlatformColor(argb: UInt32($0)).cgColor }
        drawing.draw(LoomWallpaperGradient.preview(size: CGSize(width: out[4], height: out[5]), colors: colors), in: rect)
        drawing.draw(image, in: rect, quality: .medium, blend: .softLight, opacity: CGFloat(out[6]))
    }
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

private func cachedWallpaperPreview(accountContext: any AccountContextProtocol, wallpaper: Wallpaper, draw: @escaping (Wallpaper, TransformImageArguments) -> LoomPicture?) -> Signal<ImageDataTransformation, NoError> {
    moveWallpaperToCache(engine: accountContext.engine, wallpaper: wallpaper) |> map { wallpaper in
        ImageDataTransformation(data: ImageRenderData(nil, nil, false), execute: { arguments, _ in draw(wallpaper, arguments) })
    }
}

public func crossplatformPreview(accountContext: any AccountContextProtocol, palette: ColorPalette, wallpaper: Wallpaper, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    cachedWallpaperPreview(accountContext: accountContext, wallpaper: wallpaper) { wallpaper, arguments in
        let background = generateBackgroundMode(wallpaper, palette: palette, maxSize: wallpaperSize(0), emoticonThemes: accountEmoticonThemes(for: accountContext))
        let preview = renderThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: background)
        return arguments.picture(scale: scale) { $0.draw(preview, in: arguments.drawingRect) }
    }
}

public func wallpaperPreview(accountContext: any AccountContextProtocol, palette: ColorPalette, wallpaper: Wallpaper, scale: CGFloat = System.backingScale) -> Signal<ImageDataTransformation, NoError> {
    cachedWallpaperPreview(accountContext: accountContext, wallpaper: wallpaper) { wallpaper, arguments in
        let preview = generateBackgroundMode(wallpaper, palette: palette, maxSize: wallpaperSize(1, arguments.boundingSize), emoticonThemes: accountEmoticonThemes(for: accountContext))
        let image = themeBackgroundImage(arguments.drawingSize, scale: scale, palette: palette, bubbled: true, background: preview)
        return arguments.picture(scale: scale) { drawing in
            guard let image else { return }
            drawing.mirror(vertically: true)
            drawing.draw(image, in: arguments.drawingRect, quality: .none)
        }
    }
}

private func patternWallpaperDatas(account: Account, representations: [ImageRepresentationWithReference], mode: PatternWallpaperDrawMode) -> Signal<ImageRenderData, NoError> {
    let pictures = representations.map(\.representation), resources = TelegramEngine(account: account).resources
    guard let small = firstImageRepresentation(pictures), let large = largestImageRepresentation(pictures),
          let smallReference = representations.first(where: { $0.representation == small })?.reference,
          let largeReference = representations.first(where: { $0.representation == large })?.reference else { return .never() }
    let mask = CachedPatternWallpaperMaskRepresentation(size: mode == .thumbnail ? wallpaperSize(2, large.dimensions.size) : nil)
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
    Signal { subscriber in
        let latest = Atomic<(completed: Bool, setImages: ((WallpaperPreparedImageState) -> Void)?)?>(value: (false, nil))
        let disposable = signal.start(next: { data in
            let images = WallpaperPreparedImages(value: .active(fullSize: nil, thumbnail: nil))
            _ = latest.modify { state in
                guard let state else { _ = images.swap(.obsolete); return nil }
                state.setImages?(.obsolete)
                return (state.completed, { [weak images] state in _ = images?.swap(state) })
            }
            subscriber.putNext(transform(data, images))
        }, completed: {
            _ = latest.modify { state in state.map { (true, $0.setImages) } }
            subscriber.putCompletion()
        })
        return ActionDisposable {
            disposable.dispose()
            _ = latest.modify { state in
                guard let state, !state.completed else { return state }
                state.setImages?(.released)
                return nil
            }
        }
    }
}

private func decodeWallpaperImages(_ requests: [(Data, ImageDecodeOptions)], completion: @escaping ([LoomPixelImage?]) -> Void) {
    let cached = ImageDecodeCacheLookup.perform { requests.map { ImageDecodeClient.shared.decodeSynchronously($0.0, options: $0.1)?.image } }.value
    if cached.allSatisfy({ $0 != nil }) {
        completion(cached)
    } else {
        ImageDecodeClient.shared.decodeBatch(requests) { completion($0.map { $0?.image }) }
    }
}

func chatWallpaperInternal(_ signal: Signal<ImageRenderData, NoError>, scale: CGFloat, drawPatternOnly: Bool, palette: ColorPalette, decodeImages: @escaping ([(Data, ImageDecodeOptions)], @escaping ([LoomPixelImage?]) -> Void) -> Void = decodeWallpaperImages) -> Signal<ImageDataTransformation, NoError> {
    wallpaperTransformations(signal) { data, preparedImages in
        ImageDataTransformation(data: data, prepare: { _, data, completion in
            guard case let .active(fullSize, thumbnail) = preparedImages.with({ $0 }) else { return completion() }
            var requests: [(Data, ImageDecodeOptions)] = [], fullIndex: Int?, thumbIndex: Int?
            func enqueue(_ data: Data?, _ identity: String?) -> Int? {
                guard let data else { return nil }
                var options = ImageDecodeOptions(thumbnail: false, transform: false)
                options.sourceIdentity = identity
                requests.append((data, options))
                return requests.count - 1
            }
            if fullSize == nil, data.fullSizeComplete { fullIndex = enqueue(data.fullSizeData, data.fullSizeIdentity) }
            if thumbnail == nil { thumbIndex = enqueue(data.thumbnailData, data.thumbnailIdentity) }
            guard !requests.isEmpty else { return completion() }
            decodeImages(requests) { images in
                _ = preparedImages.modify { previous in
                    guard case let .active(fullSize, thumbnail) = previous else { return previous }
                    return .active(fullSize: fullIndex.flatMap { images[$0] } ?? fullSize, thumbnail: thumbIndex.flatMap { images[$0] } ?? thumbnail)
                }
                completion()
            }
        }, execute: { arguments, data in
            let images: (fullSize: LoomPixelImage?, thumbnail: LoomPixelImage?)
            switch preparedImages.with({ $0 }) {
            case let .active(fullSize, thumbnail): images = (fullSize, thumbnail)
            case .released: images = (nil, nil)
            case .obsolete: return nil
            }
            let image = images.fullSize ?? (data.fullSizeComplete ? data.fullSizeData : nil).flatMap { decodeFullMediaImage($0, identity: data.fullSizeIdentity) }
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
            let flags = Double((palette.isDark ? 1 : 0) | (drawPatternOnly ? 2 : 0) | (image != nil ? 4 : 0))
            let out = wallpaperPlan(4, flags, Double(min(colors.count, 255)), Double(bounds.width), Double(bounds.height), Double(arguments.boundingSize.width), Double(arguments.boundingSize.height), Double(arguments.imageSize.width), Double(arguments.imageSize.height), Double(image?.size.width ?? 0), Double(image?.size.height ?? 0), Double(scale))
            guard out.count == 13 else { return nil }
            return arguments.picture(scale: scale) { drawing in
                if out[0] != 0, let image {
                    let rect = CGRect(x: out[3], y: out[4], width: out[5], height: out[6])
                    drawing.fill(rect)
                    drawing.clip(to: rect, mask: image)
                    drawing.clear(rect)
                    drawing.fill(rect, PlatformColor.black.withAlphaComponent(0.7).cgColor)
                }
                switch Int(out[1]) {
                case 3:
                    drawing.isolated {
                        $0.mirror(vertically: true, about: CGPoint(x: bounds.midX, y: bounds.midY))
                        $0.draw(LoomWallpaperGradient.preview(size: CGSize(width: out[7], height: out[8]), colors: colors.map(\.cgColor)), in: bounds)
                    }
                case 2:
                    drawing.fillGradient(colors.map(\.cgColor), in: bounds, degrees: CGFloat(rotation ?? 0))
                case 1:
                    if let color = colors.first { drawing.fill(bounds, color.cgColor) }
                default:
                    break
                }
                if let image, Int(out[2]) != 0 {
                    let rect = CGRect(x: out[9], y: out[10], width: out[11], height: out[12])
                    if Int(out[2]) == 1 { drawing.draw(image, in: rect) } else { drawing.draw(image, in: rect, blend: .softLight, opacity: intensity) }
                }
            }
        })
    }
}

public func chatWallpaper(account: Account, representations: [TelegramMediaImageRepresentation], file: TelegramMediaFile? = nil, webpage: TelegramMediaWebpage? = nil, slug: String? = nil, mode: PatternWallpaperDrawMode, isPattern: Bool, scale: CGFloat = System.backingScale, isBlurred: Bool = false, synchronousLoad: Bool = false, drawPatternOnly: Bool = false, palette: ColorPalette = theme.colors) -> Signal<ImageDataTransformation, NoError> {
    let signal: Signal<ImageRenderData, NoError>
    if isPattern {
        let reps = representations.map { rep in
            let ref: MediaResourceReference = webpage.flatMap { page in file.map { .media(media: .webPage(webPage: WebpageReference(page), media: $0), resource: rep.resource) } }
                ?? .wallpaper(wallpaper: slug.map(WallpaperReference.slug), resource: rep.resource)
            return ImageRepresentationWithReference(representation: rep, reference: ref)
        }
        signal = patternWallpaperDatas(account: account, representations: reps, mode: mode)
    } else {
        signal = chatWallpaperDatas(account: account, representations: representations, file: file, webpage: webpage, isBlurred: isBlurred, synchronousLoad: synchronousLoad)
    }
    return chatWallpaperInternal(signal, scale: scale, drawPatternOnly: drawPatternOnly, palette: palette)
}
