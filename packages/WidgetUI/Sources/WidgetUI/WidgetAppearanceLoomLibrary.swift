import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import ColorPalette
import InAppSettings
import ThemeSettings
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

struct WidgetInstallCloudThemeCachedData: Equatable {
    let palette: ColorPalette
    let wallpaper: Wallpaper
    let cloudWallpaper: TelegramWallpaper?
}

enum WidgetInstallThemeSource: Equatable {
    case local(ColorPalette)
    case cloud(TelegramTheme, WidgetInstallCloudThemeCachedData?)
}

enum WidgetAppearanceLoomLibrary {
    static func mode(systemBased: Bool, isDark: Bool) -> String {
        if systemBased {
            return "system"
        }
        return isDark ? "dark" : "light"
    }

    static func record(mode: String, bubbled: Bool, revision: Int, palette: Int = 0, monochrome: Bool = false, monochromeBorder: String = "") -> Value {
        .record([
            "mode": .string(mode),
            "bubbled": .bool(bubbled),
            "g": .int(palette),
            "monochrome": .bool(monochrome),
            "monochromeBorder": .string(monochromeBorder),
            "minimalist": .string("widgetAppearance:min:\(revision)"),
            "colorful": .string("widgetAppearance:colorful:\(revision)"),
        ])
    }

    static func hex(_ color: NSColor) -> String {
        let argb = color.argb
        return String(format: "#%06x%02x", argb & 0xffffff, (argb >> 24) & 0xff)
    }

    static func previewSource(_ install: WidgetInstallThemeSource?, palette: ColorPalette) -> ThemeSource {
        guard let install = install else {
            return .local(palette, nil)
        }
        switch install {
        case let .cloud(theme, _):
            return .cloud(theme)
        case let .local(palette):
            return .local(palette, nil)
        }
    }

    private final class Holder {
        var dayInstall: WidgetInstallThemeSource?
        var darkInstall: WidgetInstallThemeSource?
        var systemBased = false
        var source: ThemeSource?
        var revision = 0
        var palette: ColorPalette?
        var paletteRevision = 0
        var update: ((Value) -> Void)?
        let state = MetaDisposable()
        let sources = MetaDisposable()

        deinit {
            state.dispose()
            sources.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, images: WidgetAppearanceLoomImages) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let holder = Holder()
        let accountManager = context.sharedContext.accountManager

        func send() {
            let source = previewSource(theme.colors.isDark ? holder.darkInstall : holder.dayInstall, palette: theme.colors)
            if source != holder.source {
                holder.source = source
                holder.revision += 1
                images.source = source
            }
            if holder.palette !== theme.colors {
                holder.palette = theme.colors
                holder.paletteRevision += 1
            }
            holder.update?(record(mode: mode(systemBased: holder.systemBased, isDark: theme.colors.isDark), bubbled: theme.bubbled, revision: holder.revision, palette: holder.paletteRevision, monochrome: theme.colors.parent.isMonochrome, monochromeBorder: hex(theme.colors.accent.withAlphaComponent(0.65))))
        }

        func apply(_ source: WidgetInstallThemeSource) {
            let update: Signal<Void, NoError>
            switch source {
            case let .local(palette):
                update = updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                    var settings = settings
                    settings = settings.withUpdatedPalette(palette).withUpdatedCloudTheme(nil)
                    let defaultTheme = DefaultTheme(local: palette.parent, cloud: nil)
                    if palette.isDark {
                        settings = settings.withUpdatedDefaultDark(defaultTheme)
                    } else {
                        settings = settings.withUpdatedDefaultDay(defaultTheme)
                    }
                    return settings.installDefaultWallpaper().installDefaultAccent().withUpdatedDefaultIsDark(palette.isDark).withSavedAssociatedTheme()
                })
            case let .cloud(cloud, cached):
                if let cached = cached {
                    update = updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                        var settings = settings
                        settings = settings.withUpdatedPalette(cached.palette)
                        settings = settings.withUpdatedCloudTheme(cloud)
                        settings = settings.updateWallpaper { _ in
                            return ThemeWallpaper(wallpaper: cached.wallpaper, associated: AssociatedWallpaper(cloud: cached.cloudWallpaper, wallpaper: cached.wallpaper))
                        }
                        let defaultTheme = DefaultTheme(local: settings.palette.parent, cloud: DefaultCloudTheme(cloud: cloud, palette: cached.palette, wallpaper: AssociatedWallpaper(cloud: cached.cloudWallpaper, wallpaper: cached.wallpaper)))
                        if cached.palette.isDark {
                            settings = settings.withUpdatedDefaultDark(defaultTheme)
                        } else {
                            settings = settings.withUpdatedDefaultDay(defaultTheme)
                        }
                        return settings.saveDefaultWallpaper().withUpdatedDefaultIsDark(cached.palette.isDark).withSavedAssociatedTheme()
                    })
                    _ = (AppActions.perform(.widgetDownloadAndApplyCloudTheme, context, (cloud, cached.palette, true)) ?? .complete()).start()
                } else if cloud.file != nil {
                    _ = showModalProgress(signal: AppActions.perform(.widgetDownloadAndApplyCloudTheme, context, (cloud, nil, true)) ?? .complete(), for: context.window).start()
                    update = .single(Void())
                } else {
                    update = .single(Void())
                }
            }
            let night = updateAutoNightSettingsInteractively(accountManager: accountManager, { current in
                return current.withUpdatedSchedule(nil).withUpdatedSystemBased(false)
            })
            _ = (update |> then(night)).start()
        }

        libraries.implementSource("widgetAppearance.state") { _, _, update in
            holder.update = update
            let sources: Signal<(WidgetInstallThemeSource, WidgetInstallThemeSource), NoError> = themeSettingsView(accountManager: accountManager) |> map { settings in
                let daySettings = settings.withUpdatedToDefault(dark: false)
                let darkSettings = settings.withUpdatedToDefault(dark: true)
                let day: WidgetInstallThemeSource
                let dark: WidgetInstallThemeSource
                if let cloud = daySettings.defaultDay.cloud?.cloud {
                    day = .cloud(cloud, .init(palette: daySettings.defaultDay.local.palette, wallpaper: daySettings.wallpaper.paletteWallpaper.wallpaper, cloudWallpaper: daySettings.wallpaper.associated?.cloud))
                } else {
                    day = .local(daySettings.defaultDay.local.palette)
                }
                if let cloud = darkSettings.defaultDark.cloud?.cloud {
                    dark = .cloud(cloud, .init(palette: darkSettings.defaultDark.local.palette, wallpaper: darkSettings.wallpaper.paletteWallpaper.wallpaper, cloudWallpaper: darkSettings.wallpaper.associated?.cloud))
                } else {
                    dark = .local(darkSettings.defaultDark.local.palette)
                }
                return (day, dark)
            } |> deliverOnMainQueue
            holder.sources.set(sources.start(next: { day, dark in
                holder.dayInstall = day
                holder.darkInstall = dark
                send()
            }))
            holder.state.set(combineLatest(queue: .mainQueue(), autoNightSettings(accountManager: accountManager), appearanceSignal).start(next: { night, _ in
                holder.systemBased = night.systemBased
                send()
            }))
            return {
                holder.update = nil
                holder.state.set(nil)
                holder.sources.set(nil)
            }
        }

        libraries.implementAction("widgetAppearance.setMode") { args, _ in
            switch args.first?.text {
            case "system":
                _ = updateAutoNightSettingsInteractively(accountManager: accountManager, { current in
                    return current.withUpdatedSchedule(nil).withUpdatedSystemBased(true)
                }).start()
            case "dark":
                if let source = holder.darkInstall {
                    apply(source)
                }
            case "light":
                if let source = holder.dayInstall {
                    apply(source)
                }
            default:
                break
            }
        }

        libraries.implementAction("widgetAppearance.setBubbled") { args, _ in
            let bubbled = args.first?.isTruthy == true
            _ = updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                return settings.withUpdatedBubbled(bubbled)
            }).start()
        }

        libraries.implementAction("widgetAppearance.openAppearance") { _, _ in
            AppActions.perform(.widgetOpenAppearance, context)
        }

        return libraries
    }
}

final class WidgetAppearanceLoomImages: LoomImageSource {
    private final class Load {
        let disposable = MetaDisposable()
        deinit {
            disposable.dispose()
        }
    }

    private let context: any AccountContextProtocol
    private let fallback: LoomImageSource?
    var source: ThemeSource?

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    private func icon(_ name: String) -> CGImage? {
        switch name {
        case "widgetAppearance.system": return theme.icons.empty_chat_system
        case "widgetAppearance.system.active": return theme.icons.empty_chat_system_active
        case "widgetAppearance.dark": return theme.icons.empty_chat_dark
        case "widgetAppearance.dark.active": return theme.icons.empty_chat_dark_active
        case "widgetAppearance.light": return theme.icons.empty_chat_light
        case "widgetAppearance.light.active": return theme.icons.empty_chat_light_active
        default: return nil
        }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("widgetAppearance") || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("widgetAppearance") && fallback?.appliesTransforms(name) == true
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        guard name.hasPrefix("widgetAppearance") else { return fallback?.imageSize(name, scale: scale) }
        guard !name.hasPrefix("widgetAppearance:") else { return nil }
        guard let image = icon(name.split(separator: ":", maxSplits: 1).first.map(String.init) ?? name) else { return nil }
        let factor = max(1, scale)
        return CGSize(width: CGFloat(image.width) / factor, height: CGFloat(image.height) / factor)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("widgetAppearance") else { return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update) }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("widgetAppearance") else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        guard name.hasPrefix("widgetAppearance:") else {
            update(icon(name.split(separator: ":", maxSplits: 1).first.map(String.init) ?? name), false)
            return nil
        }
        guard let source = source else {
            update(nil, false)
            return nil
        }
        let bubbled = name.hasPrefix("widgetAppearance:colorful:")
        var cached: CGImage?
        _ = cachedThemeThumb(source: source, bubbled: bubbled, thumbSource: .widget).start(next: { cached = $0?.image })
        if let cached = cached {
            update(cached, false)
        }
        let load = Load()
        let signal = (AppActions.perform(.widgetThemeAppearanceThumb, context, (bubbled, theme.colors, source)) ?? .complete()) |> deliverOnMainQueue
        load.disposable.set(signal.start(next: { result in
            cacheThemeThumb(result, source: source, bubbled: bubbled, thumbSource: .widget)
            update(result.image, false)
        }))
        return LoomImageRequest {
            load.disposable.dispose()
        }
    }
}

func WidgetAppearanceController(_ context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let images = WidgetAppearanceLoomImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
    let controller = LoomScreens.make(.bundled(id: "widget.appearance", bundle: .module), environment: environment, account: context, libraries: WidgetAppearanceLoomLibrary.make(context: context, images: images), images: images)
    controller?.bar = .init(height: 0)
    return controller
}
