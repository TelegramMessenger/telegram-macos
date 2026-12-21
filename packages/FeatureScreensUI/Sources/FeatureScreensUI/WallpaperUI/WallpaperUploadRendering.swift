import FoundationUtils
import Cocoa
import CoreGraphics
import ImageDecodeXPC
import Postbox
import SwiftSignalKit
import LoomAppKit; import Colors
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
    static func render(_ source: Signal<ImageDataTransformation, NoError>, _ arguments: TransformImageArguments) -> Signal<(CGImage, Bool, Bool), NoError> {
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

    static func cropWallpaperImage(_ image: CGImage, dimensions: NSSize, rect: NSRect, outputSize: NSSize) -> CGImage {
        let cropped = LoomRaster.image(in: rect.size.bounds, scale: 1.0, flipped: false, space: deviceColorSpace, draw: { [size = rect.size] ctx in
            ctx.clear(size.bounds)
            ctx.interpolationQuality = .high
            ctx.setBlendMode(.normal)
            ctx.draw(image, in: NSMakeRect(-rect.minX, -rect.minY, dimensions.width, dimensions.height))
        })!
        return cropped.size == outputSize ? cropped : LoomRaster.image(in: outputSize.bounds, scale: 1.0, flipped: false, space: deviceColorSpace, draw: { $0.draw(cropped, in: outputSize.bounds) })!
    }

    static func cropWallpaperIfNeeded(_ wallpaper: Wallpaper, account: Account, rect: NSRect) -> Signal<Wallpaper, NoError> {
        Signal { subscriber in
            let box = account.postbox.mediaBox
            func image(_ path: String) -> NSImage? {
                MediaBoxContent.read(path: path).flatMap { NSImage(isolatedData: $0, displayColorSpace: .displayP3) }
            }
            func save(_ image: CGImage, size: CGSize, pattern: Bool) -> Disposable {
                putToTemp(image: NSImage(cgImage: image, size: size), compress: false).start(next: { path in
                    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return subscriber.putCompletion() }
                    let images = storeWallpaper(account.postbox, data, size: size, thumbnail: pattern ? nil : image, thumbnailSize: image.backingSize)
                    if case let .file(slug, file, settings, _, _) = wallpaper, let resource = images.last?.resource {
                        var attributes = file.attributes
                        if let i = attributes.firstIndex(where: { if case .ImageSize = $0 { true } else { false } }) {
                            attributes[i] = .ImageSize(size: PixelDimensions(size))
                        }
                        let media = pattern ? file : file.withUpdatedPreviewRepresentations(images)
                        let updated = media.withUpdatedResource(resource).withUpdatedAttributes(attributes)
                        subscriber.putNext(.file(slug: slug, file: updated, settings: settings, isPattern: pattern, gift: nil))
                    } else { subscriber.putNext(.image(images, settings: wallpaper.settings)) }
                    subscriber.putCompletion()
                })
            }
            let source: NSImage?, dimensions: CGSize, size: CGSize
            switch wallpaper {
            case let .image(images, _):
                guard let largest = largestImageRepresentation(images) else { return EmptyDisposable }
                source = image(box.resourceStoragePath(largest.resource))
                dimensions = largest.dimensions.size
                size = rect.size.fitted(NSMakeSize(customWallpaperMaxPixelSide, customWallpaperMaxPixelSide))
            case let .file(_, file, settings, true, _):
                let path = box.cachedRepresentationStoragePath(file.resource.id, representation: CachedPatternWallpaperMaskRepresentation(size: nil))
                let work = image(path).map { mask in
                    let size = mask.size.aspectFilled(WallpaperDimensions)
                    return save(renderPattern(mask, size: size, settings: settings), size: size, pattern: true)
                }
                subscriber.putNext(wallpaper.withUpdatedSettings(settings))
                subscriber.putCompletion()
                return work ?? EmptyDisposable
            case let .file(_, file, _, false, _):
                source = box.completedResourceStoragePath(file.resource).flatMap(image)
                dimensions = file.dimensions?.size ?? WallpaperDimensions
                size = WallpaperDimensions.aspectFitted(dimensions)
            default:
                subscriber.putNext(wallpaper)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            guard let cgImage = source?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                if case .file = wallpaper {
                    subscriber.putNext(wallpaper)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
            return save(cropWallpaperImage(cgImage, dimensions: dimensions, rect: rect, outputSize: size), size: size, pattern: false)
        } |> runOn(resourcesQueue)
    }

    private static func renderPattern(_ image: NSImage, size: CGSize, settings: WallpaperSettings) -> CGImage {
        return LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { ctx in
            let imageRect = NSMakeRect(0, 0, size.width, size.height)
            let colors: [NSColor]
            var intensity: CGFloat = 0.5
            if settings.colors.count == 1 {
                let combinedColor = NSColor(settings.colors.first!)
                intensity = combinedColor.alpha
                colors = [combinedColor.withAlphaComponent(1.0)]
            } else if settings.colors.count > 1 {
                if let i = settings.intensity { intensity = CGFloat(i) / 100.0 }
                colors = settings.colors.map { NSColor(argb: $0) }.reversed().map { $0.withAlphaComponent(1.0) }
            } else { colors = [NSColor(rgb: 0xd6e2ee, alpha: 0.5)] }
            func drawGradient(_ gradient: CGGradient) {
                ctx.translateBy(x: imageRect.width / 2.0, y: imageRect.height / 2.0)
                ctx.rotate(by: CGFloat(settings.rotation ?? 0) * CGFloat.pi / -180.0)
                ctx.translateBy(x: -imageRect.width / 2.0, y: -imageRect.height / 2.0)
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: imageRect.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            ctx.setBlendMode(.copy)
            if colors.count == 1, let color = colors.first {
                ctx.setFillColor(color.cgColor)
                ctx.fill(imageRect)
            } else if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil) {
                ctx.saveGState()
                drawGradient(gradient)
                ctx.restoreGState()
            }
            ctx.setBlendMode(.normal)
            ctx.interpolationQuality = .medium
            if let cgMask = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { ctx.clip(to: imageRect, mask: cgMask) }
            if colors.count == 1, let color = colors.first {
                ctx.setFillColor(patternColor(for: color, intensity: intensity).cgColor)
                ctx.fill(imageRect)
            } else if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map { patternColor(for: $0, intensity: intensity).cgColor } as CFArray, locations: nil) {
                drawGradient(gradient)
            }
        })!
    }

    struct ServiceTints {
        let tint: String, tintAlpha: Double, selected: String, selectedAlpha: Double
        let forBothSelected: String, forBothSelectedAlpha: Double
    }
    static func serviceTints(_ wallpaper: Wallpaper, loadedImage: CGImage?, presentation: TelegramPresentationTheme) -> ServiceTints {
        let service = serviceColor(wallpaper, loadedImage: loadedImage, background: presentation.colors.chatBackground)
        let serviceDarker = service.darker(), forBothDarker = presentation.chatServiceItemColor.darker()
        return ServiceTints(tint: rgbHex(service), tintAlpha: Double(service.alphaComponent),
                            selected: rgbHex(serviceDarker), selectedAlpha: Double(serviceDarker.alphaComponent),
                            forBothSelected: rgbHex(forBothDarker), forBothSelectedAlpha: Double(forBothDarker.alphaComponent))
    }

    private static func serviceColor(_ wallpaper: Wallpaper, loadedImage: CGImage?, background: NSColor) -> NSColor {
        switch wallpaper {
        case let .color(color): return getAverageColor(NSColor(UInt32(color)))
        case let .gradient(_, colors, _): return blendedServiceColor(colors.map { NSColor(argb: $0) }) ?? getAverageColor(background)
        case .file(_, _, let settings, _, _):
            if let blended = blendedServiceColor(settings.colors.map { NSColor(argb: $0) }) { return blended } else if let loadedImage {
                return getAverageColor(NSImage(cgImage: loadedImage, size: loadedImage.size))
            }
            return getAverageColor(background)
        default: return getAverageColor(background)
        }
    }
    private static func blendedServiceColor(_ colors: [NSColor]) -> NSColor? {
        guard let first = colors.first else { return nil }
        return getAverageColor(colors.reduce(first) { $0.blended(withFraction: 0.5, of: $1) ?? $0 })
    }
    private static func rgbHex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        let r = Int(round(max(0, min(1, c.redComponent)) * 255)), g = Int(round(max(0, min(1, c.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, c.blueComponent)) * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }
    static func patternThumbnailFill(rgb colors: [UInt32], intensity: CGFloat, rotation: Int32?) -> TransformImageEmptyColor {
        if colors.count == 1, let color = colors.first { return .color(NSColor(rgb: color, alpha: intensity)) }
        return .gradient(colors: colors.map { NSColor(rgb: $0) }, intensity: intensity, rotation: rotation)
    }
    static func patternPreviewFill(argb: [UInt32]) -> TransformImageEmptyColor {
        let colors = argb.map { NSColor(argb: $0) }
        if colors.count > 1 {
            let resolved = colors.map { $0.withAlphaComponent($0.alpha == 0 ? 0.5 : $0.alpha) }
            return .gradient(colors: resolved, intensity: resolved.first?.alpha ?? 0.5, rotation: nil)
        } else if let color = colors.first { return .color(color) }
        return .color(NSColor(rgb: 0xd6e2ee, alpha: 0.5))
    }
}
