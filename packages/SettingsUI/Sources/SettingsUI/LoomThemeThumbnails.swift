import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import ThemeSettings
import ColorPalette
import InputDataUI
import TelegramContext
import LoomUI
import LoomCore
import PlatformServices

public final class LoomThemeThumbnails: LoomImageSource {
    private final class Load {
        let key: String
        let update: (LoomPixelImage?, Bool) -> Void
        let disposable = MetaDisposable()
        var hasImage = false

        init(key: String, update: @escaping (LoomPixelImage?, Bool) -> Void) {
            self.key = key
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
    private static let installed: PlatformCache<NSString, Installed> = {
        let cache = PlatformCache<NSString, Installed>()
        cache.countLimit = 128
        return cache
    }()

    var thumbSource: AppearanceThumbSource = .general
    private var bubbled: Bool { thumbSource == .widget || presentation.bubbled }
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
        var image: LoomPixelImage?
        _ = cachedThemeThumb(source: source, bubbled: bubbled, thumbSource: thumbSource).start(next: { image = $0?.image })
        return image != nil
    }

    public func installSource(_ key: String) -> InstallThemeSource? {
        guard let source = themes[key] else { return nil }
        return LoomThemeThumbnails.installed.object(forKey: cacheKey(source))?.source
    }

    func palettes(_ sources: [(key: String, source: ThemeSource)]) -> Value {
        var values: [String: Value] = [:]
        for (key, _) in sources {
            if let palette = installSource(key)?.thumbnailPalette {
                values[key] = themeThumbnailPalette(palette)
            }
        }
        return .record(values)
    }

    private static func owns(_ name: String) -> Bool {
        name.hasPrefix(prefix) && !name.dropFirst(prefix.count).contains(":")
    }

    public func handles(_ name: String) -> Bool {
        LoomThemeThumbnails.owns(name) || fallback?.handles(name) == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        !LoomThemeThumbnails.owns(name) && fallback?.appliesTransforms(name) == true
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard LoomThemeThumbnails.owns(name) else { return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update) }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard LoomThemeThumbnails.owns(name) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        let load = Load(key: String(name.dropFirst(LoomThemeThumbnails.prefix.count)), update: update)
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
        let bubbled = self.bubbled
        let thumbSource = self.thumbSource
        let cloud: Bool = switch source {
        case .local: false
        case .cloud: true
        }
        var cached: LoomPixelImage?
        _ = cachedThemeThumb(source: source, bubbled: bubbled, thumbSource: thumbSource).start(next: { cached = $0?.image })
        if let cached = cached {
            load.hasImage = true
            load.update(cached, false)
        }
        let animated = cloud && !load.hasImage
        let key = cacheKey(source)
        let signal = themeAppearanceThumbAndData(context: context, bubbled: bubbled, parent: presentation.colors, source: source, thumbSource: thumbSource) |> deliverOnMainQueue
        load.disposable.set(signal.start(next: { [weak self, weak load] result, data in
            cacheThemeThumb(result, source: source, bubbled: bubbled, thumbSource: thumbSource)
            let changed = LoomThemeThumbnails.installed.object(forKey: key)?.source != data
            LoomThemeThumbnails.installed.setObject(Installed(data), forKey: key)
            guard let load = load else { return }
            let first = !load.hasImage
            load.hasImage = true
            load.update(result.image, animated)
            if first || changed { self?.onLoad?(load.key) }
        }))
    }

    private func cacheKey(_ source: ThemeSource) -> NSString {
        String(PhotoCacheKeyEntry.theme(source, bubbled, thumbSource).hashValue) as NSString
    }
}

extension LoomThemeThumbnails {
    public static func preferredTheme(_ call: LoomCall, _ id: String) -> DefaultTheme? {
        guard let images = call.ownerScreen?.images as? LoomThemeThumbnails, let source = images.installSource(id) else { return nil }
        switch source {
        case let .local(palette): return DefaultTheme(local: palette.parent, cloud: nil)
        case let .cloud(theme, cached):
            guard let cached else { return nil }
            let wallpaper = AssociatedWallpaper(cloud: cached.cloudWallpaper, wallpaper: cached.wallpaper)
            return DefaultTheme(local: cached.palette.parent, cloud: DefaultCloudTheme(cloud: theme, palette: cached.palette, wallpaper: wallpaper))
        }
    }

    public static func catalog(_ input: Signal<(AutoNightThemePreferences, [TelegramTheme]), NoError>, context: any AccountContextProtocol) -> Signal<(Value, (LoomCall) -> Void), NoError> {
        let thumbnails = LoomThemeThumbnails(context: context, presentation: theme, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let palettes = [dayClassicPalette, whitePalette, darkPalette, nightAccentPalette, systemPalette, monochromePalette, monochromeDarkPalette]
        let local: [Value] = palettes.map { ["id": .string($0.name), "parent": .string($0.parent.rawValue), "image": .string(name($0.name))] }
        let loaded = Signal<Void, NoError> { subscriber in
            subscriber.putNext(())
            thumbnails.onLoad = { _ in subscriber.putNext(()) }
            return ActionDisposable { thumbnails.onLoad = nil }
        }
        let catalog = combineLatest(queue: .mainQueue(), appearanceSignal, input)
        |> mapToSignal { appearance, data -> Signal<Value, NoError> in
            let (settings, themes) = data
            let selected = settings.theme.cloud?.cloud
            let cloud = [selected].compactMap { $0 } + themes.filter { $0.file != nil }
            let sources: [(key: String, source: ThemeSource)] = palettes.map { ($0.name, .local($0, nil)) } + cloud.map { (cloudKey($0), .cloud($0)) }
            thumbnails.update(sources, presentation: appearance.presentation)
            return loaded |> map {
                func entry(_ theme: TelegramTheme) -> Value {
                    let key = cloudKey(theme)
                    return ["id": .string(key), "title": .string(theme.title), "hasFile": .bool(theme.file != nil), "image": .string(name(key)),
                            "thumbnail": .bool(thumbnails.hasThumbnail(key)), "installed": .bool(thumbnails.installSource(key) != nil)]
                }
                return ["local": .list(local), "thumbnailPalettes": thumbnails.palettes(sources), "bubbled": .bool(appearance.presentation.bubbled),
                        "cloud": .list(themes.map(entry)), "localParent": .string(settings.theme.local.palette.parent.rawValue),
                        "cloudSelection": selected.map(entry) ?? .null]
            }
        } |> distinctUntilChanged
        return catalog |> map { value in (value, { call in call.ownerScreen?.images = thumbnails }) }
    }

    static func cloudKey(_ theme: TelegramTheme) -> String { "c\(theme.id)" }
}
