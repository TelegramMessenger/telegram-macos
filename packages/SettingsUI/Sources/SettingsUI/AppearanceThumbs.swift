import Foundation
import InputDataUI
import LoomCore
import TelegramCore
import ColorPalette
import LoomAppKit; import Colors; import FoundationUtils
import SwiftSignalKit
import Postbox
import ThemeSettings
import TelegramTheme
import TelegramContext
import TelegramMedia

func fetchCloudWallpaper(context: any AccountContextProtocol, slug: String, settings: WallpaperSettings) -> Signal<(Wallpaper, TelegramWallpaper), GetWallpaperError> {
    getWallpaper(network: context.account.network, slug: slug)
    |> mapToSignal { cloud in
        context.engine.cacheThemeWallpaper(Wallpaper(cloud).withUpdatedSettings(settings))
        |> map { ($0, cloud) }
        |> castError(GetWallpaperError.self)
    }
}

private typealias CloudPalette = (ColorPalette, Wallpaper, TelegramWallpaper?)

private func cloudPalette(context: any AccountContextProtocol, file: TelegramMediaFile, installed: Bool) -> Signal<CloudPalette?, NoError> {
    context.engine.resources.data(resource: EngineMediaResource(file.resource))
    |> filter { $0.isComplete } |> take(1)
    |> mapToSignal { resource -> Signal<CloudPalette?, NoError> in
        guard let palette = resource.read().flatMap({ String(data: $0, encoding: .utf8) }).flatMap({ importPalette(contents: $0) }) else { return .single(nil) }
        func local(_ cloud: TelegramWallpaper, _ wallpaper: Wallpaper) -> Signal<CloudPalette?, NoError> {
            guard installed else { return .single((palette, wallpaper, nil)) }
            return context.engine.cacheThemeWallpaper(Wallpaper(cloud)) |> map { (palette, $0, cloud) }
        }
        switch palette.wallpaper {
        case .none: return .single((palette, .none, nil))
        case .builtin: return local(.builtin(WallpaperSettings()), .builtin)
        case let .color(color): return local(.color(color.argb), .color(color.argb))
        case let .url(string):
            guard case let .wallpaperSlug(slug, settings) = AppActions.perform(.settingsInAppLink, context, string as NSString) ?? .other else {
                return .single((palette, .none, nil))
            }
            return fetchCloudWallpaper(context: context, slug: slug, settings: settings)
            |> map { (palette, $0.0, $0.1) }
            |> `catch` { _ in installed ? .complete() : .single((palette, .none, nil)) }
        }
    }
}

private func cloudThemeData(context: any AccountContextProtocol, theme: TelegramTheme, file: TelegramMediaFile) -> Signal<CloudPalette, NoError> {
    deferred {
        let fetch = context.engine.resources.fetch(reference: .theme(theme: .slug(theme.slug), resource: file.resource), userLocation: .other, userContentType: .other).start()
        return cloudPalette(context: context, file: file, installed: true) |> filter { $0 != nil } |> map { $0! } |> afterDisposed { fetch.dispose() }
    }
}

func cloudThemePresentation(_ context: any AccountContextProtocol, _ cloud: TelegramTheme, editing: Bool) -> Signal<TelegramPresentationTheme?, NoError> {
    func presentation(_ palette: ColorPalette, _ wallpaper: Wallpaper, _ original: TelegramWallpaper?) -> TelegramPresentationTheme {
        let associated = AssociatedWallpaper(cloud: original, wallpaper: wallpaper)
        return theme.withUpdatedColors(palette).withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper, associated: associated))
    }
    if !editing, let settings = cloud.effectiveSettings {
        let wallpaper = settings.wallpaper.map { Wallpaper($0) } ?? (settings.baseTheme == .classic ? .builtin : .none)
        return context.engine.cacheThemeWallpaper(wallpaper) |> map {
            presentation(settings.palette, $0, settings.wallpaper).withUpdatedBackgroundSize(WallpaperDimensions.aspectFilled(NSMakeSize(600, 600)))
        }
    }
    guard let file = cloud.file else { return .single(editing ? theme : nil) }
    if editing && cloud == theme.cloudTheme { return .single(theme) }
    return Signal { subscriber in
        let reference: MediaResourceReference = editing ? .standalone(resource: file.resource) : .media(media: AnyMediaReference.standalone(media: file), resource: file.resource)
        let fetch = context.engine.resources.fetch(reference: reference, userLocation: .other, userContentType: .other).start(error: { _ in
            if !editing { subscriber.putNext(nil) }
        })
        let load = cloudPalette(context: context, file: file, installed: false).start(next: { data in
            subscriber.putNext(data.map { presentation($0.0, $0.1, $0.2) })
        }, completed: subscriber.putCompletion)
        return ActionDisposable { fetch.dispose(); load.dispose() }
    } |> take(1)
}

extension InstallThemeSource {
    public var thumbnailPalette: ColorPalette? {
        switch self {
        case let .local(palette): return palette
        case let .cloud(_, cached): return cached?.palette
        }
    }
}

func themeInstallation(context: any AccountContextProtocol, parent: ColorPalette, source: ThemeSource) -> Signal<(Wallpaper, InstallThemeSource), NoError> {
    switch source {
    case let .cloud(cloud):
        if let file = cloud.file {
            return cloudThemeData(context: context, theme: cloud, file: file) |> map { palette, wallpaper, original in
                (wallpaper, .cloud(cloud, InstallCloudThemeCachedData(palette: palette, wallpaper: wallpaper, cloudWallpaper: original)))
            }
        }
        guard let palette = cloud.effectiveSettings(for: parent)?.palette else { return .single((.none, .cloud(cloud, nil))) }
        return themeInstallation(context: context, parent: parent, source: .local(palette, cloud))
    case let .local(palette, cloud):
        return themeSettingsView(accountManager: context.sharedContext.accountManager) |> take(1) |> map { settings in
            let resolved = settings.withUpdatedPalette(palette).withUpdatedCloudTheme(cloud).installDefaultAccent().installDefaultWallpaper()
            let wallpaper = resolved.wallpaper.wallpaper
            let install: InstallThemeSource = cloud.map { .cloud($0, InstallCloudThemeCachedData(palette: resolved.palette, wallpaper: wallpaper, cloudWallpaper: $0.effectiveSettings(for: resolved.palette)?.wallpaper)) } ?? .local(resolved.palette)
            return (wallpaper, install)
        }
    }
}

func themeAppearanceThumbAndData(context: any AccountContextProtocol, bubbled: Bool, parent: ColorPalette, source: ThemeSource, thumbSource: AppearanceThumbSource = .general) -> Signal<(TransformImageResult, InstallThemeSource), NoError> {
    themeInstallation(context: context, parent: parent, source: source) |> mapToSignal { wallpaper, install in
        guard let palette = install.thumbnailPalette else { return .single((TransformImageResult(thumbSource == .widget ? theme.icons[.appearanceAddPlatformTheme] : nil, true), install)) }
        return themeThumbnailBackground(palette: palette, bubbled: bubbled, wallpaper: wallpaper, emoticonThemes: accountEmoticonThemes(for: context), source: thumbSource)
        |> map { (TransformImageResult($0, true), install) }
    }
}

private func editThemePresentation(context: any AccountContextProtocol, theme telegramTheme: TelegramTheme) -> Signal<TelegramPresentationTheme, Void> {
    cloudThemePresentation(context, telegramTheme, editing: true) |> castError(Void.self)
    |> mapToSignal { value -> Signal<TelegramPresentationTheme, Void> in
        guard let value else { return .fail(Void()) }
        return .single(value)
    }
}

private func presentEditTheme(context: any AccountContextProtocol, theme telegramTheme: TelegramTheme, presentation: TelegramPresentationTheme) {
    if let controller = LoomScreens.modal("appearance.edittheme", context: context, native: ["theme": telegramTheme, "initial": presentation]) {
        LoomScreens.present(controller, for: context.window)
    }
}

func openEditTheme(context: any AccountContextProtocol, theme telegramTheme: TelegramTheme, call: LoomCall) {
    call.complete(editThemePresentation(context: context, theme: telegramTheme), value: { presentation in
        presentEditTheme(context: context, theme: telegramTheme, presentation: presentation)
        return .null
    })
}

public func showEditThemeModalController(context: any AccountContextProtocol, theme telegramTheme: TelegramTheme) {
    _ = pendingToast(editThemePresentation(context: context, theme: telegramTheme), for: context.window).start(next: { presentation in
        presentEditTheme(context: context, theme: telegramTheme, presentation: presentation)
    }, error: { _ in
        SettingsNotices.show("info", ["failed"], context: context)
    })
}
