import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import ThemeSettings
import ColorPalette
import InputDataUI
import TelegramContext
import LoomApp; import LoomUI
import LoomCore
import LoomTelegramAPI
import PlatformServices
import TelegramEngineBackend

public final class LoomThemeThumbnails: LoomLayeredImageSource {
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
    public let fallback: LoomImageSource?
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
            if self.themes.updateValue(source, forKey: key) != source || restyled { loads[key]?.values.forEach(start) }
        }
    }

    public func hasThumbnail(_ key: String) -> Bool {
        themes[key].flatMap(cachedImage) != nil
    }

    private func cachedImage(_ source: ThemeSource) -> LoomPixelImage? {
        var image: LoomPixelImage?
        _ = cachedThemeThumb(source: source, bubbled: bubbled, thumbSource: thumbSource).start(next: { image = $0?.image })
        return image
    }

    public func installSource(_ key: String) -> InstallThemeSource? {
        guard let source = themes[key] else { return nil }
        return LoomThemeThumbnails.installed.object(forKey: cacheKey(source))?.source
    }

    func palettes(_ sources: [(key: String, source: ThemeSource)]) -> Value {
        .record(Dictionary(uniqueKeysWithValues: Set(sources.map(\.key)).compactMap { key in
            installSource(key)?.thumbnailPalette.map { (key, themeThumbnailPalette($0)) }
        }))
    }

    public func owns(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) && !name.hasPrefix(Self.prefix + "Icon_") && !name.dropFirst(Self.prefix.count).contains(":")
    }

    public func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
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
            return load.update(nil, false)
        }
        let (bubbled, thumbSource) = (self.bubbled, self.thumbSource)
        let cloud = if case .cloud = source { true } else { false }
        if let cached = cachedImage(source) {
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
    static func cloudKey(_ theme: TelegramTheme) -> String { "c\(theme.id)" }
}

public final class AutoNightThemesPage: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol
    private let thumbnails: LoomThemeThumbnails
    private let night: AutoNightMode

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
        self.night = AutoNightMode(manager: context.sharedContext.accountManager)
        self.thumbnails = LoomThemeThumbnails(context: context, presentation: theme, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = thumbnails }

    public func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        if read.operation == .nightSchedule { return (night.schedule |> deliverOnMainQueue).start(next: emit).dispose }
        guard read.operation == .nightThemes else { return nil }
        let manager = context.sharedContext.accountManager
        let input = combineLatest(autoNightSettings(accountManager: manager), backend.engine.themes.themes(accountManager: manager))
        let palettes = [dayClassicPalette, whitePalette, darkPalette, nightAccentPalette, systemPalette, monochromePalette, monochromeDarkPalette]
        let local: [Value] = palettes.map { ["id": .string($0.name), "parent": .string($0.parent.rawValue), "image": .string(LoomThemeThumbnails.name($0.name))] }
        let thumbnails = self.thumbnails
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
            let sources: [(key: String, source: ThemeSource)] = palettes.map { ($0.name, .local($0, nil)) } + cloud.map { (LoomThemeThumbnails.cloudKey($0), .cloud($0)) }
            thumbnails.update(sources, presentation: appearance.presentation)
            return loaded |> map {
                func entry(_ theme: TelegramTheme) -> Value {
                    let key = LoomThemeThumbnails.cloudKey(theme)
                    return ["id": .string(key), "title": .string(theme.title), "hasFile": .bool(theme.file != nil), "image": .string(LoomThemeThumbnails.name(key)),
                            "thumbnail": .bool(thumbnails.hasThumbnail(key)), "installed": .bool(thumbnails.installSource(key) != nil)]
                }
                return ["local": .list(local), "thumbnailPalettes": thumbnails.palettes(sources), "bubbled": .bool(appearance.presentation.bubbled),
                        "cloud": .list(themes.map(entry)), "localParent": .string(settings.theme.local.palette.parent.rawValue),
                        "cloudSelection": selected.map(entry) ?? .null]
            }
        } |> distinctUntilChanged
        return catalog.start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func perform(_ action: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .setNightMode(mode): night.setMode(mode)
        case let .setNightHours(from, to): night.setHours(from, to)
        case let .setNightTheme(id): setTheme(id)
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        guard write.operation == .locateNight else { return false }
        night.locate(call)
        return true
    }

    private func setTheme(_ id: String) {
        guard let source = thumbnails.installSource(id) else { return }
        let chosen: DefaultTheme
        switch source {
        case let .local(palette): chosen = DefaultTheme(local: palette.parent, cloud: nil)
        case let .cloud(theme, cached):
            guard let cached else { return }
            let wallpaper = AssociatedWallpaper(cloud: cached.cloudWallpaper, wallpaper: cached.wallpaper)
            chosen = DefaultTheme(local: cached.palette.parent, cloud: DefaultCloudTheme(cloud: theme, palette: cached.palette, wallpaper: wallpaper))
        }
        _ = updateAutoNightSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.with(\.theme, chosen) }.startStandalone()
    }
}
