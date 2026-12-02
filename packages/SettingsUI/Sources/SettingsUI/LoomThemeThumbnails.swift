import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import ColorPalette
import TelegramTheme
import TelegramContext
import LoomUI

public final class LoomThemeThumbnails: LoomImageSource {
    private final class Load {
        let key: String
        let size: CGSize
        let scale: CGFloat
        let update: (CGImage?, Bool) -> Void
        let disposable = MetaDisposable()
        var hasImage = false

        init(key: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) {
            self.key = key
            self.size = size
            self.scale = scale
            self.update = update
        }

        deinit {
            disposable.dispose()
        }
    }

    private final class Installed {
        let source: InstallThemeSource
        init(_ source: InstallThemeSource) { self.source = source }
    }

    public static let prefix = "theme:"
    private static let installed: NSCache<NSString, Installed> = {
        let cache = NSCache<NSString, Installed>()
        cache.countLimit = 128
        return cache
    }()

    private let context: any AccountContextProtocol
    private let fallback: LoomImageSource?
    private var presentation: TelegramPresentationTheme
    private var themes: [String: ThemeSource] = [:]
    private var loads: [String: [ObjectIdentifier: Load]] = [:]
    public var onLoad: ((String) -> Void)?

    public init(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, fallback: LoomImageSource? = nil) {
        self.context = context
        self.presentation = presentation
        self.fallback = fallback
    }

    public static func name(_ key: String) -> String {
        prefix + key
    }

    public func update(_ themes: [(key: String, source: ThemeSource)], presentation: TelegramPresentationTheme) {
        let restyled = presentation.colors != self.presentation.colors || presentation.bubbled != self.presentation.bubbled
        self.presentation = presentation
        for (key, source) in themes {
            let previous = self.themes[key]
            self.themes[key] = source
            if previous == source && !restyled { continue }
            loads[key]?.values.forEach(start)
        }
    }

    public func hasThumbnail(_ key: String) -> Bool {
        guard let source = themes[key] else { return false }
        var image: CGImage?
        _ = cachedThemeThumb(source: source, bubbled: presentation.bubbled).start(next: { image = $0?.image })
        return image != nil
    }

    public func installSource(_ key: String) -> InstallThemeSource? {
        guard let source = themes[key] else { return nil }
        return LoomThemeThumbnails.installed.object(forKey: LoomThemeThumbnails.cacheKey(source, bubbled: presentation.bubbled))?.source
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(LoomThemeThumbnails.prefix) || fallback?.handles(name) == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(LoomThemeThumbnails.prefix) || fallback?.appliesTransforms(name) == true
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(LoomThemeThumbnails.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update) }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(LoomThemeThumbnails.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        let load = Load(key: String(name.dropFirst(LoomThemeThumbnails.prefix.count)), size: size, scale: scale, update: update)
        let id = ObjectIdentifier(load)
        loads[load.key, default: [:]][id] = load
        start(load)
        return LoomImageRequest { [weak self, weak load] in
            guard let load = load else { return }
            load.disposable.dispose()
            self?.loads[load.key]?[id] = nil
            if self?.loads[load.key]?.isEmpty == true { self?.loads[load.key] = nil }
        }
    }

    private func start(_ load: Load) {
        guard let source = themes[load.key] else {
            load.disposable.set(nil)
            load.update(nil, false)
            return
        }
        let bubbled = presentation.bubbled
        let centered: Bool
        let cloud: Bool
        switch source {
        case .local:
            centered = false
            cloud = false
        case let .cloud(theme):
            centered = theme.file == nil
            cloud = true
        }
        let size = load.size, scale = load.scale
        var cached: CGImage?
        _ = cachedThemeThumb(source: source, bubbled: bubbled).start(next: { cached = $0?.image })
        if let cached = cached {
            load.hasImage = true
            load.update(centered ? LoomThemeThumbnails.fit(cached, size: size, scale: scale, centered: true) : cached, false)
        }
        let animated = cloud && !load.hasImage
        let key = LoomThemeThumbnails.cacheKey(source, bubbled: bubbled)
        let signal = themeAppearanceThumbAndData(context: context, bubbled: bubbled, parent: presentation.colors, source: source) |> deliverOnMainQueue
        load.disposable.set(signal.start(next: { [weak self, weak load] result, data in
            cacheThemeThumb(result, source: source, bubbled: bubbled)
            LoomThemeThumbnails.installed.setObject(Installed(data), forKey: key)
            guard let load = load else { return }
            let first = !load.hasImage
            load.hasImage = true
            load.update(centered ? LoomThemeThumbnails.fit(result.image, size: size, scale: scale, centered: true) : result.image, animated)
            if first { self?.onLoad?(load.key) }
        }))
    }

    private static func cacheKey(_ source: ThemeSource, bubbled: Bool) -> NSString {
        String(PhotoCacheKeyEntry.theme(source, bubbled, .general).hashValue) as NSString
    }

    static func fit(_ image: CGImage?, size: CGSize, scale: CGFloat, centered: Bool) -> CGImage? {
        guard let image = image else { return nil }
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return image }
        ctx.interpolationQuality = .default
        if centered {
            let x = ((CGFloat(width) - CGFloat(image.width)) / 2).rounded(.down)
            let y = ((CGFloat(height) - CGFloat(image.height)) / 2).rounded(.down)
            ctx.draw(image, in: CGRect(x: x, y: y, width: CGFloat(image.width), height: CGFloat(image.height)))
        } else {
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return ctx.makeImage()
    }
}
