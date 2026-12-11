import Cocoa
import ColorPalette
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaImages
import WallpaperMedia
import TelegramTheme
import TelegramUtils
import TGUIKit
import ThemeSettings

public final class AvatarPatternLoomImages: LoomImageSource {
    public static let prefix = "avatarPattern:"

    private struct Pattern {
        let wallpaper: Wallpaper
        let palette: ColorPalette
    }

    private let account: Account
    private let fallback: LoomImageSource?
    private var patterns: [String: Pattern] = [:]

    public init(account: Account, fallback: LoomImageSource? = nil) {
        self.account = account
        self.fallback = fallback
    }

    public func register(_ id: String, wallpaper: Wallpaper, palette: ColorPalette) -> String {
        patterns[id] = Pattern(wallpaper: wallpaper, palette: palette)
        return Self.prefix + id
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) ? false : fallback?.appliesTransforms(name) ?? false
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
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
        let colors = wallpaper.settings.colors.compactMap { NSColor($0) }
        let emptyColor: TransformImageEmptyColor
        if colors.count > 1 {
            let colors = colors.map {
                $0.withAlphaComponent($0.alpha == 0 ? 0.5 : $0.alpha)
            }
            emptyColor = .gradient(colors: colors, intensity: colors.first!.alpha, rotation: nil)
        } else if let color = colors.first {
            emptyColor = .color(color)
        } else {
            emptyColor = .color(NSColor(rgb: 0xd6e2ee, alpha: 0.5))
        }
        let arguments = TransformImageArguments(corners: ImageCorners(radius: 0), imageSize: wallpaper.dimensions.aspectFilled(NSMakeSize(300, 300)), boundingSize: size, intrinsicInsets: NSEdgeInsets(), emptyColor: emptyColor, someObject: palette.isDark ? 3 : 2)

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

        var representations: [TelegramMediaImageRepresentation] = []
        if let dimensions = file.dimensions {
            representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
        } else {
            representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(size), resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
        }
        let rendered = chatWallpaper(account: account, representations: representations, file: file, mode: .thumbnail, isPattern: true, autoFetchFullSize: true, scale: scale, isBlurred: false, synchronousLoad: false, drawPatternOnly: false, palette: palette)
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
                    guard let context = data.execute(arguments, data.data), let image = context.generateImage() else {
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
