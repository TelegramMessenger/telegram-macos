import FoundationUtils; import LoomCore
import Foundation
import ImageDecodeXPC
import SwiftSignalKit
import LoomUI; import Colors
import TelegramCore
import TelegramMediaImages
import TelegramMedia
import TelegramTheme
import TelegramUtils
import ThemeSettings

enum WallpaperUploadRendering {
    static func representation(_ file: TelegramMediaFile, fallback: PixelDimensions) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(dimensions: file.dimensions ?? fallback, resource: file.resource,
            progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    }
    static func render(_ source: Signal<ImageDataTransformation, NoError>, _ arguments: TransformImageArguments) -> Signal<(LoomPixelImage, Bool, Bool), NoError> {
        source |> mapToSignal { transform in
            Signal<ImageDataTransformation, NoError> { subscriber in
                let ready = {
                    subscriber.putNext(transform)
                    subscriber.putCompletion()
                }
                if let prepare = transform.prepare { prepare(arguments, transform.data, ready) } else { ready() }
                return EmptyDisposable
            } |> deliverOn(graphicsThreadPool) |> mapToSignal { result in
                guard let drawing = result.execute(arguments, result.data), let image = drawing.makeImage() else { return .complete() }
                return .single((image, result.data.fullSizeComplete, drawing.isHighQuality))
            }
        }
    }

    static func cropWallpaperImage(_ image: LoomPixelImage, dimensions: NSSize, rect: NSRect, outputSize: NSSize) -> LoomPixelImage? {
        var crop = LoomPictureDrawing(size: rect.size, space: deviceColorSpace), fitted = LoomPictureDrawing(size: outputSize, space: deviceColorSpace)
        crop.draw(image, in: NSMakeRect(-rect.minX, -rect.minY, dimensions.width, dimensions.height), quality: .high)
        guard let cropped = crop.image() else { return nil }
        if cropped.size == outputSize { return cropped }
        fitted.draw(cropped, in: fitted.bounds)
        return fitted.image()
    }

    static func cropWallpaperIfNeeded(_ wallpaper: Wallpaper, account: Account, rect: NSRect) -> Signal<Wallpaper, NoError> {
        Signal { subscriber in
            let resources = TelegramEngine(account: account).resources
            func image(_ path: String) -> LoomPixelImage? {
                EngineMediaBoxContent.read(path: path).flatMap { isolatedCGImage(data: $0, displayColorSpace: .displayP3) }
            }
            func save(_ image: LoomPixelImage, size: CGSize) -> Disposable {
                putToTemp(image: image, compress: false).start(next: { path in
                    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return }
                    let images = storeWallpaper(account, data, size: size, thumbnail: prepareWallpaperThumbnail(image, size: image.backingSize))
                    if case let .file(slug, file, settings, _, _) = wallpaper, let resource = images.last?.resource {
                        var attributes = file.attributes
                        if let i = attributes.firstIndex(where: { if case .ImageSize = $0 { true } else { false } }) {
                            attributes[i] = .ImageSize(size: PixelDimensions(size))
                        }
                        let updated = file.withUpdatedPreviewRepresentations(images).withUpdatedResource(resource).withUpdatedAttributes(attributes)
                        subscriber.putNext(.file(slug: slug, file: updated, settings: settings, isPattern: false, gift: nil))
                    } else { subscriber.putNext(.image(images, settings: wallpaper.settings)) }
                }, completed: subscriber.putCompletion)
            }
            let source: LoomPixelImage?, dimensions: CGSize, size: CGSize
            switch wallpaper {
            case let .image(images, _):
                guard let largest = largestImageRepresentation(images) else { return EmptyDisposable }
                source = image(resources.resourceStoragePath(resource: EngineMediaResource(largest.resource)))
                dimensions = largest.dimensions.size
                size = rect.size.fitted(NSMakeSize(customWallpaperMaxPixelSide, customWallpaperMaxPixelSide))
            case let .file(_, file, _, false, _):
                source = resources.completedResourceStoragePath(id: EngineMediaResource.Id(file.resource.id)).flatMap(image)
                dimensions = file.dimensions?.size ?? WallpaperDimensions
                size = WallpaperDimensions.aspectFitted(dimensions)
            default:
                subscriber.putNext(wallpaper)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            guard let source, let cropped = cropWallpaperImage(source, dimensions: dimensions, rect: rect, outputSize: size) else {
                if case .file = wallpaper {
                    subscriber.putNext(wallpaper)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
            return save(cropped, size: size)
        } |> runOn(resourcesQueue)
    }

    struct ServiceTints {
        let tint: String, tintAlpha: Double, selected: String, selectedAlpha: Double
        let forBothSelected: String, forBothSelectedAlpha: Double
    }
    static func serviceTints(_ wallpaper: Wallpaper, loadedImage: LoomPixelImage?, presentation: TelegramPresentationTheme) -> ServiceTints {
        let service = serviceColor(wallpaper, loadedImage: loadedImage, background: presentation.colors.chatBackground)
        let serviceDarker = service.darker(), forBothDarker = presentation.chatServiceItemColor.darker()
        return ServiceTints(tint: rgbHex(service), tintAlpha: Double(service.alphaComponent),
                            selected: rgbHex(serviceDarker), selectedAlpha: Double(serviceDarker.alphaComponent),
                            forBothSelected: rgbHex(forBothDarker), forBothSelectedAlpha: Double(forBothDarker.alphaComponent))
    }

    private static func serviceColor(_ wallpaper: Wallpaper, loadedImage: LoomPixelImage?, background: PlatformColor) -> PlatformColor {
        switch wallpaper {
        case let .color(color): return getAverageColor(PlatformColor(UInt32(color)))
        case let .gradient(_, colors, _): return blendedServiceColor(colors.map { PlatformColor(argb: $0) }) ?? getAverageColor(background)
        case .file(_, _, let settings, _, _):
            if let blended = blendedServiceColor(settings.colors.map { PlatformColor(argb: $0) }) { return blended } else if let loadedImage {
                return getAverageColor(LoomImage(loadedImage, size: loadedImage.size))
            }
            return getAverageColor(background)
        default: return getAverageColor(background)
        }
    }
    private static func blendedServiceColor(_ colors: [PlatformColor]) -> PlatformColor? {
        guard let first = colors.first else { return nil }
        return getAverageColor(colors.reduce(first) { $0.blended(withFraction: 0.5, of: $1) })
    }
    private static func rgbHex(_ color: PlatformColor) -> String {
        let c = color.sRGB
        let r = Int(round(max(0, min(1, c.redComponent)) * 255)), g = Int(round(max(0, min(1, c.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, c.blueComponent)) * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }
    static func patternThumbnailFill(rgb colors: [UInt32], intensity: CGFloat, rotation: Int32?) -> TransformImageEmptyColor {
        if colors.count == 1, let color = colors.first { return .color(PlatformColor(rgb: color, alpha: intensity).cgColor) }
        return .gradient(colors: colors.map { PlatformColor(rgb: $0).cgColor }, intensity: intensity, rotation: rotation)
    }
    static func patternPreviewFill(argb: [UInt32]) -> TransformImageEmptyColor {
        let colors = argb.map { PlatformColor(argb: $0) }
        if colors.count > 1 {
            let resolved = colors.map { $0.withAlphaComponent($0.alpha == 0 ? 0.5 : $0.alpha) }
            return .gradient(colors: resolved.map(\.cgColor), intensity: resolved.first?.alpha ?? 0.5, rotation: nil)
        } else if let color = colors.first { return .color(color.cgColor) }
        return .color(PlatformColor(rgb: 0xd6e2ee, alpha: 0.5).cgColor)
    }
}
