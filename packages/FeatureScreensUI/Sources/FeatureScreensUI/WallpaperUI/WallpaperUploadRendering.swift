import FoundationUtils; import LoomApp
import Foundation
import PlatformServices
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

    private static func cropWallpaperImage(_ image: LoomPixelImage, dimensions: NSSize, rect: NSRect, outputSize: NSSize) -> LoomPixelImage? {
        var crop = LoomPictureDrawing(size: rect.size, space: deviceColorSpace)
        crop.draw(image, in: NSMakeRect(-rect.minX, -rect.minY, dimensions.width, dimensions.height), quality: .high)
        guard let cropped = crop.image() else { return nil }
        if cropped.size == outputSize { return cropped }
        var fitted = LoomPictureDrawing(size: outputSize, space: deviceColorSpace)
        fitted.draw(cropped, in: fitted.bounds)
        return fitted.image()
    }

    static func cropWallpaperIfNeeded(_ wallpaper: Wallpaper, account: Account, rect: NSRect) -> Signal<Wallpaper, NoError> {
        deferred { () -> Signal<Wallpaper, NoError> in
            let resources = TelegramEngine(account: account).resources
            let path: String?, dimensions: CGSize, size: CGSize
            switch wallpaper {
            case let .image(images, _):
                guard let largest = largestImageRepresentation(images) else { return .never() }
                path = resources.resourceStoragePath(resource: EngineMediaResource(largest.resource))
                dimensions = largest.dimensions.size
                size = rect.size.fitted(NSMakeSize(customWallpaperMaxPixelSide, customWallpaperMaxPixelSide))
            case let .file(_, file, _, false, _):
                path = resources.completedResourceStoragePath(id: EngineMediaResource.Id(file.resource.id))
                dimensions = file.dimensions?.size ?? WallpaperDimensions
                size = WallpaperDimensions.aspectFitted(dimensions)
            default: return .single(wallpaper)
            }
            guard let path, let input = EngineMediaBoxContent.read(path: path),
                  let image = isolatedCGImage(data: input, displayColorSpace: .displayP3),
                  let crop = cropWallpaperImage(image, dimensions: dimensions, rect: rect, outputSize: size) else {
                if case .file = wallpaper { return .single(wallpaper) }
                return .never()
            }
            guard let data = Platform.current.imageData(crop, typeIdentifier: "public.jpeg") else { return .complete() }
            let images = storeWallpaper(account, data, size: size, thumbnail: prepareWallpaperThumbnail(crop, size: crop.backingSize))
            guard case let .file(slug, file, settings, _, _) = wallpaper, let resource = images.last?.resource else {
                return .single(.image(images, settings: wallpaper.settings))
            }
            var attributes = file.attributes
            if let i = attributes.firstIndex(where: { if case .ImageSize = $0 { true } else { false } }) {
                attributes[i] = .ImageSize(size: PixelDimensions(size))
            }
            let updated = file.withUpdatedPreviewRepresentations(images).withUpdatedResource(resource).withUpdatedAttributes(attributes)
            return .single(.file(slug: slug, file: updated, settings: settings, isPattern: false, gift: nil))
        } |> runOn(resourcesQueue)
    }

    static func serviceColor(_ wallpaper: Wallpaper, image: LoomPixelImage?) -> PlatformColor {
        switch wallpaper {
        case let .color(color): return getAverageColor(PlatformColor(color))
        case .gradient, .file:
            let colors = wallpaper.settings.colors.map { PlatformColor(argb: $0) }
            if let first = colors.first {
                return getAverageColor(colors.reduce(first) { $0.blended(withFraction: 0.5, of: $1) })
            }
            if case .file = wallpaper, let image { return getAverageColor(LoomImage(image, size: image.size)) }
        default: break
        }
        return getAverageColor(theme.colors.chatBackground)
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
