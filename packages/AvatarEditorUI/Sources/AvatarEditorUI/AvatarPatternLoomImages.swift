import Cocoa
import ColorPalette
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaImages
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomAppKit; import Colors; import FoundationUtils
import ThemeSettings

final class AvatarPatternLoomImages: LoomImageSource {
    static let prefix = "avatarPattern:"

    private struct Pattern {
        let wallpaper: Wallpaper
        let palette: ColorPalette
    }

    private let account: Account
    private let fallback: LoomImageSource?
    private var patterns: [String: Pattern] = [:]

    init(account: Account, fallback: LoomImageSource? = nil) {
        self.account = account
        self.fallback = fallback
    }

    func register(_ id: String, wallpaper: Wallpaper, palette: ColorPalette) -> String {
        patterns[id] = Pattern(wallpaper: wallpaper, palette: palette)
        return Self.prefix + id
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) ? false : fallback?.appliesTransforms(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        guard let pattern = patterns[String(name.dropFirst(Self.prefix.count))], case let .file(_, file, _, _, _) = pattern.wallpaper, size.width > 0, size.height > 0 else {
            update(nil, false)
            return nil
        }
        let wallpaper = pattern.wallpaper
        let palette = pattern.palette
        let scale = max(1, scale)
        let arguments = avatarPatternWallpaperArguments(wallpaper: wallpaper, targetSize: NSMakeSize(300, 300), boundingSize: size, someObject: palette.isDark ? 3 : 2)

        var delivered = false
        var fullyLoaded = false
        _ = cachedMedia(media: file, arguments: arguments, scale: scale).start(next: { cached in
            if let image = cached?.image {
                update(image, false)
                delivered = true
            }
            fullyLoaded = cached?.highQuality == true
        })
        if fullyLoaded {
            return nil
        }

        let rendered = avatarPatternWallpaperSignal(account: account, file: file, fallbackSize: size, scale: scale, palette: palette)
            |> mapToSignal { data -> Signal<(TransformImageResult, Bool)?, NoError> in
                Signal { subscriber in
                    let render = {
                        subscriber.putNext(data)
                        subscriber.putCompletion()
                    }
                    if let prepare = data.prepare {
                        prepare(arguments, data.data, render)
                    } else {
                        render()
                    }
                    return EmptyDisposable
                }
                |> deliverOn(graphicsThreadPool)
                |> map { data in
                    guard let context = data.execute(arguments, data.data), let image = context.makeImage() else {
                        return nil
                    }
                    return (TransformImageResult(image, context.isHighQuality), data.data.fullSizeComplete)
                }
            }
            |> deliverOnMainQueue
        let disposable = rendered.start(next: { rendered in
            guard let (result, complete) = rendered, let image = result.image else { return }
            update(image, delivered)
            delivered = true
            if complete {
                cacheMedia(result, media: file, arguments: arguments, scale: scale)
            }
        })
        return LoomImageRequest {
            disposable.dispose()
        }
    }
}

func avatarPatternWallpaperArguments(wallpaper: Wallpaper, targetSize: CGSize, boundingSize: CGSize, someObject: Int = 0) -> TransformImageArguments {
    let colors = wallpaper.settings.colors.compactMap { NSColor($0) }
    let emptyColor: TransformImageEmptyColor
    if colors.count > 1 {
        let adjusted = colors.map { $0.withAlphaComponent($0.alpha == 0 ? 0.5 : $0.alpha) }
        emptyColor = .gradient(colors: adjusted, intensity: adjusted[0].alpha, rotation: nil)
    } else if let color = colors.first {
        emptyColor = .color(color)
    } else {
        emptyColor = .color(NSColor(rgb: 0xd6e2ee, alpha: 0.5))
    }
    return TransformImageArguments(corners: LoomImageOptions(radius: 0), imageSize: wallpaper.dimensions.aspectFilled(targetSize), boundingSize: boundingSize, emptyColor: emptyColor, someObject: someObject)
}

func avatarPatternWallpaperSignal(account: Account, file: TelegramMediaFile, fallbackSize: CGSize, scale: CGFloat, palette: ColorPalette) -> Signal<ImageDataTransformation, NoError> {
    let dimensions = file.dimensions ?? PixelDimensions(fallbackSize)
    let representations = [TelegramMediaImageRepresentation(dimensions: dimensions, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
    return chatWallpaper(account: account, representations: representations, file: file, mode: .thumbnail, isPattern: true, autoFetchFullSize: true, scale: scale, isBlurred: false, synchronousLoad: false, drawPatternOnly: false, palette: palette)
}

func drawAvatarGradientBackground(_ colors: [NSColor], in size: CGSize, context ctx: CGContext) -> Bool {
    let imageRect = size.bounds
    if colors.count == 1, let color = colors.first {
        ctx.setFillColor(color.cgColor)
        ctx.fill(imageRect)
    } else if colors.count > 1 {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil) else { return false }
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: imageRect.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    return true
}
