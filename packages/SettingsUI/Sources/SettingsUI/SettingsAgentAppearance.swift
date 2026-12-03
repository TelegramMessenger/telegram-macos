import Cocoa
import SwiftSignalKit
import TGUIKit
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramCore
import Postbox
import Localization
import TelegramMediaUtils
import WallpaperUI

public struct SettingsAgentAccent: Equatable {
    public let color: String
    public let selected: Bool
}

public enum SettingsAgentAppearance {
    private static var accentList: [PaletteAccentColor] {
        let presentation = theme
        guard presentation.cloudTheme == nil || presentation.cloudTheme?.settings != nil else {
            return []
        }
        return presentation.colors.accentList
    }

    public static func accents() -> [SettingsAgentAccent] {
        let current = theme.colors.accent
        return accentList.map { SettingsAgentAccent(color: String(format: "#%06X", $0.accent.rgb), selected: $0.accent == current) }
    }

    public static func applyAccent<Context: AccountContextProtocol>(context: Context, index: Int) -> Signal<Bool, NoError> {
        let list = accentList
        guard list.indices.contains(index) else {
            return .single(false)
        }
        let color = list[index]
        return updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { settings in
            let clearPalette = settings.palette.withoutAccentColor()
            var settings = settings
            if color.accent == settings.palette.basicAccent {
                settings = settings.withUpdatedPalette(clearPalette)
            } else {
                settings = settings.withUpdatedPalette(clearPalette.withAccentColor(color))
            }
            let defaultTheme = DefaultTheme(local: settings.palette.parent, cloud: nil)
            if settings.palette.isDark {
                settings = settings.withUpdatedDefaultDark(defaultTheme)
            } else {
                settings = settings.withUpdatedDefaultDay(defaultTheme)
            }
            return settings.withUpdatedCloudTheme(nil).saveDefaultAccent(color: color).installDefaultWallpaper().withSavedAssociatedTheme()
        }) |> map { _ in true }
    }
}

public struct SettingsAgentTheme: Equatable {
    public let id: String
    public let name: String
    public let dark: Bool?
    public let link: String?
    public let mine: Bool
    public let selected: Bool
    public let night: Bool
    public let nightSelected: Bool
}

public enum SettingsAgentWallpaper: Equatable {
    case themeDefault
    case plain
    case colors([UInt32])
    case cloud(slug: String, colors: [UInt32], intensity: Int32?, blur: Bool)
    case image(Data, blur: Bool)
}

public struct SettingsAgentNewTheme: Equatable {
    public let name: String
    public let base: String?
    public let dark: Bool?
    public let accent: UInt32?
    public let bubbles: [UInt32]
    public let tint: SettingsAgentThemeTint
    public let wallpaper: String
    public let colors: [String: UInt32]

    public init(name: String, base: String?, dark: Bool?, accent: UInt32?, bubbles: [UInt32], tint: SettingsAgentThemeTint, wallpaper: String, colors: [String: UInt32]) {
        self.name = name
        self.base = base
        self.dark = dark
        self.accent = accent
        self.bubbles = bubbles
        self.tint = tint
        self.wallpaper = wallpaper
        self.colors = colors
    }
}

extension SettingsAgentAppearance {
    private static var locals: [(id: String, palette: ColorPalette)] {
        return [("classic", dayClassicPalette), ("day", whitePalette), ("night", nightAccentPalette), ("system", systemPalette), ("dictator", monochromePalette), ("dictator_dark", monochromeDarkPalette)]
    }

    private static let nightIds: Set<String> = ["night", "system", "dictator_dark"]

    public static let localThemeIds: [String] = ["classic", "day", "night", "system", "dictator", "dictator_dark"]
    public static let nightThemeIds: [String] = ["night", "system", "dictator_dark"]

    public static func themeSlug(_ value: String) -> String? {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "addtheme/") {
            text = String(text[range.upperBound...])
        } else if let range = text.range(of: "addtheme?slug=") {
            text = String(text[range.upperBound...])
        }
        if let end = text.firstIndex(where: { $0 == "?" || $0 == "/" || $0 == "&" || $0 == "#" }) {
            text = String(text[..<end])
        }
        guard !text.isEmpty, text.count <= 64, text.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" }) else {
            return nil
        }
        return text
    }

    public static func paletteColorKeys(_ palette: ColorPalette = dayClassicPalette) -> [String] {
        return palette.listProperties().compactMap { property in
            guard palette.colorFromStringVariable(property) != nil else {
                return nil
            }
            return String(property.dropFirst())
        }
    }

    private static func cloudThemeList<Context: AccountContextProtocol>(context: Context) -> Signal<[TelegramTheme], NoError> {
        return (AppActions.perform(.settingsCloudThemes, context) ?? .single(CloudThemesCachedData(themes: []))) |> take(1) |> map { $0.themes } |> timeout(10, queue: .mainQueue(), alternate: .single([]))
    }

    public static func themes<Context: AccountContextProtocol>(context: Context) -> Signal<[SettingsAgentTheme], NoError> {
        let prefix = context.meUrlPrefix
        return combineLatest(cloudThemeList(context: context), autoNightSettings(accountManager: context.sharedContext.accountManager) |> take(1)) |> deliverOnMainQueue |> map { cloudThemes, night in
            let current = theme
            var result: [SettingsAgentTheme] = locals.map { local in
                SettingsAgentTheme(id: local.id, name: localizedString("AppearanceSettings.ColorTheme.\(local.palette.name)"), dark: local.palette.isDark, link: nil, mine: false, selected: current.cloudTheme == nil && current.colors.parent == local.palette.parent, night: nightIds.contains(local.id), nightSelected: night.theme.cloud == nil && night.theme.local == local.palette.parent)
            }
            var all = cloudThemes
            if let active = current.cloudTheme, !all.contains(where: { $0.id == active.id }) {
                all.append(active)
            }
            for cloud in all where !cloud.slug.isEmpty && !result.contains(where: { $0.id == cloud.slug }) {
                result.append(SettingsAgentTheme(id: cloud.slug, name: cloud.title, dark: nil, link: prefix + "addtheme/" + cloud.slug, mine: cloud.isCreator, selected: current.cloudTheme?.id == cloud.id, night: false, nightSelected: night.theme.cloud?.cloud.id == cloud.id))
            }
            return result
        }
    }

    public static func describeWallpaper(_ wallpaper: Wallpaper) -> String {
        switch wallpaper {
        case .builtin:
            return "builtin"
        case .none:
            return "none"
        case let .color(color):
            return String(format: "#%06X", color & 0xFFFFFF)
        case let .gradient(_, colors, _):
            return colors.map { String(format: "#%06X", $0 & 0xFFFFFF) }.joined(separator: ",")
        case let .file(slug, _, settings, isPattern, _):
            if isPattern, !settings.colors.isEmpty {
                return slug + " " + settings.colors.map { String(format: "#%06X", $0 & 0xFFFFFF) }.joined(separator: ",")
            }
            return slug
        case .image, .custom:
            return "photo"
        case let .emoticon(emoticon):
            return emoticon
        }
    }

    public static var currentWallpaper: String {
        return describeWallpaper(theme.wallpaper.wallpaper)
    }

    private static func turnOffAutoNight(_ accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Bool, NoError> {
        return autoNightSettings(accountManager: accountManager) |> take(1) |> mapToSignal { settings -> Signal<Bool, NoError> in
            guard settings.systemBased || settings.schedule != nil else {
                return .single(false)
            }
            return updateAutoNightSettingsInteractively(accountManager: accountManager, { $0.withUpdatedSystemBased(false).withUpdatedSchedule(nil) }) |> map { _ in true }
        }
    }

    private static func applyLocal(_ palette: ColorPalette, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Void, NoError> {
        if palette.parent.isMonochrome {
            MonochromeThemeIntroStore.markTried()
        }
        return updateThemeInteractivetly(accountManager: accountManager, f: { settings in
            var settings = settings.withUpdatedPalette(palette).withUpdatedCloudTheme(nil)
            let defaultTheme = DefaultTheme(local: palette.parent, cloud: nil)
            if palette.isDark {
                settings = settings.withUpdatedDefaultDark(defaultTheme)
            } else {
                settings = settings.withUpdatedDefaultDay(defaultTheme)
            }
            return settings.installDefaultWallpaper().installDefaultAccent().withUpdatedDefaultIsDark(palette.isDark).withSavedAssociatedTheme()
        })
    }

    private static func settled(_ predicate: @escaping (TelegramPresentationTheme) -> Bool) -> Signal<Void, NoError> {
        return appearanceSignal |> filter { predicate($0.presentation) } |> take(1) |> map { _ in Void() } |> timeout(5, queue: .mainQueue(), alternate: .single(Void()))
    }

    public static func applyTheme<Context: AccountContextProtocol>(context: Context, id: String) -> Signal<(error: String?, autoNightOff: Bool), NoError> {
        let accountManager = context.sharedContext.accountManager
        if let local = locals.first(where: { $0.id == id }) {
            let parent = local.palette.parent
            return turnOffAutoNight(accountManager) |> mapToSignal { off in
                applyLocal(local.palette, accountManager: accountManager) |> mapToSignal { _ in
                    settled { $0.cloudTheme == nil && $0.colors.parent == parent }
                } |> map { _ in (nil, off) }
            }
        }
        guard let slug = themeSlug(id) else {
            return .single(("\(id) is not a theme; app_appearance lists them, or pass a t.me/addtheme/… link", false)) //TODOLANG
        }
        let found = cloudThemeList(context: context) |> map { $0.first(where: { $0.slug == slug }) } |> mapToSignal { installed -> Signal<TelegramTheme?, NoError> in
            if let installed {
                return .single(installed)
            }
            return getTheme(account: context.account, slug: slug) |> map(Optional.init) |> `catch` { _ in .single(nil) }
        }
        return found |> deliverOnMainQueue |> mapToSignal { cloud -> Signal<(error: String?, autoNightOff: Bool), NoError> in
            guard let cloud else {
                return .single(("Telegram has no theme \(slug)", false)) //TODOLANG
            }
            let settingsBase: ColorPalette?
            if cloud.file == nil {
                let all = cloud.settings ?? []
                guard let chosen = all.first(where: { $0.baseTheme.palette.isDark == theme.colors.isDark }) ?? all.first else {
                    return .single(("The theme \(cloud.title) has no colors yet", false)) //TODOLANG
                }
                settingsBase = chosen.baseTheme.palette
            } else {
                settingsBase = nil
            }
            return turnOffAutoNight(accountManager) |> deliverOnMainQueue |> mapToSignal { off in
                let apply: Signal<String?, NoError> = (AppActions.perform(.settingsDownloadAndApplyCloudTheme, context, (cloud, settingsBase, true)) ?? .complete()) |> map { _ -> String? in nil } |> `catch` { _ -> Signal<String?, NoError> in .single("The theme didn't download. Try again.") } //TODOLANG
                return (apply |> then(.single(nil)) |> take(1) |> timeout(45, queue: .mainQueue(), alternate: .single("The theme didn't download in time. Try again."))) //TODOLANG
                    |> mapToSignal { error -> Signal<(error: String?, autoNightOff: Bool), NoError> in
                        guard error == nil else {
                            return .single((error, off))
                        }
                        return settled { $0.cloudTheme?.id == cloud.id } |> map { _ in (nil, off) }
                    }
            }
        }
    }

    public static func applyCustomAccent<Context: AccountContextProtocol>(context: Context, accent: UInt32, bubbles: [UInt32]) -> Signal<String?, NoError> {
        guard theme.cloudTheme == nil || theme.cloudTheme?.settings != nil else {
            return .single("This theme has its own colors; pick a built-in theme first to change the accent") //TODOLANG
        }
        let color = PaletteAccentColor(NSColor(rgb: accent), bubbles.isEmpty ? nil : bubbles.map { NSColor(rgb: $0) })
        return updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { $0.withUpdatedAccentColor(color) }) |> mapToSignal { _ in
            settled { $0.colors.accent.rgb == accent & 0xFFFFFF }
        } |> map { _ in nil }
    }

    public static func applyWallpaper<Context: AccountContextProtocol>(context: Context, wallpaper: SettingsAgentWallpaper) -> Signal<String?, NoError> {
        let accountManager = context.sharedContext.accountManager
        let account = context.account
        let install: (Wallpaper, TelegramWallpaper?) -> Signal<String?, NoError> = { value, cloud in
            return moveWallpaperToCache(postbox: account.postbox, wallpaper: value) |> take(1) |> mapToSignal { cached in
                updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                    settings.updateWallpaper { $0.withUpdatedWallpaper(cached) }.saveDefaultWallpaper().withSavedAssociatedTheme().withUpdatedBubbled(true)
                }) |> mapToSignal { _ in
                    settled { $0.wallpaper.wallpaper == cached }
                }
            } |> map { _ -> String? in
                if let cloud {
                    _ = installWallpaper(account: account, wallpaper: cloud).start()
                }
                return nil
            }
        }
        switch wallpaper {
        case .themeDefault:
            return updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                settings.updateWallpaper { $0.withUpdatedWallpaper(settings.palette.wallpaper.wallpaper) }.saveDefaultWallpaper()
            }) |> mapToSignal { _ in
                settled { $0.wallpaper.wallpaper == $0.colors.wallpaper.wallpaper }
            } |> map { _ in nil }
        case .plain:
            return updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                settings.updateWallpaper { $0.withUpdatedWallpaper(.none) }.saveDefaultWallpaper()
            }) |> mapToSignal { _ in
                settled { $0.wallpaper.wallpaper == .none }
            } |> map { _ in nil }
        case let .colors(colors):
            guard let first = colors.first else {
                return .single("pass one to four colors") //TODOLANG
            }
            let cloud: TelegramWallpaper = colors.count == 1 ? .color(first) : .gradient(.init(id: nil, colors: colors, settings: WallpaperSettings(colors: colors)))
            return install(Wallpaper(cloud), nil)
        case let .image(data, blur):
            return importWallpaperImage(postbox: account.postbox, data: data) |> mapToSignal { representations -> Signal<String?, NoError> in
                guard let representations else {
                    return .single("The image didn't open; use a JPEG or PNG larger than 500×500 and under 10 MB") //TODOLANG
                }
                return install(.image(representations, settings: WallpaperSettings(blur: blur)), nil)
            }
        case let .cloud(slug, colors, intensity, blur):
            return getWallpaper(network: account.network, slug: slug) |> map(Optional.init) |> `catch` { _ in .single(nil) } |> deliverOnMainQueue |> mapToSignal { found -> Signal<String?, NoError> in
                guard var cloud = found, case let .file(file) = cloud else {
                    return .single("\(slug) is not one of Telegram's wallpapers; wallpapers lists them") //TODOLANG
                }
                var settings = file.settings
                if file.isPattern {
                    if !colors.isEmpty {
                        settings.colors = colors
                    }
                    if let intensity {
                        settings.intensity = intensity
                    } else if settings.intensity == nil {
                        settings.intensity = 50
                    }
                    if settings.colors.isEmpty {
                        settings.colors = [0xD6E2EE]
                    }
                } else {
                    settings.blur = blur
                }
                cloud = cloud.withUpdatedSettings(settings)
                return install(Wallpaper(cloud), cloud)
            }
        }
    }

    public static func setNightTheme<Context: AccountContextProtocol>(context: Context, id: String) -> Signal<String?, NoError> {
        guard nightIds.contains(id), let local = locals.first(where: { $0.id == id }) else {
            return .single("night_theme is one of \(nightThemeIds.joined(separator: ", "))") //TODOLANG
        }
        return updateAutoNightSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTheme(DefaultTheme(local: local.palette.parent, cloud: nil)) }) |> map { _ in nil }
    }

    static func wallpaperLink(_ wallpaper: Wallpaper) -> String? {
        let hex: (UInt32) -> String = { String(format: "%06x", $0 & 0xFFFFFF) }
        switch wallpaper {
        case let .color(color):
            return "#" + hex(color)
        case let .gradient(_, colors, rotation):
            guard !colors.isEmpty else {
                return nil
            }
            return "https://t.me/bg/" + colors.map(hex).joined(separator: "~") + (rotation.map { "?rotation=\($0)" } ?? "")
        case let .file(slug, _, settings, isPattern, _):
            var options: [String] = []
            if settings.blur {
                options.append("mode=blur")
            }
            if isPattern {
                if !settings.colors.isEmpty {
                    options.append("bg_color=" + settings.colors.map(hex).joined(separator: "~"))
                }
                if let intensity = settings.intensity {
                    options.append("intensity=\(intensity)")
                }
            }
            return "https://t.me/bg/\(slug)" + (options.isEmpty ? "" : "?" + options.joined(separator: "&"))
        case .builtin:
            return "builtin"
        case .none:
            return "none"
        default:
            return nil
        }
    }

    private static func mimeType(_ postbox: Postbox, _ resource: MediaResource) -> String {
        guard let path = postbox.mediaBox.completedResourcePath(resource), let handle = FileHandle(forReadingAtPath: path) else {
            return "image/jpeg"
        }
        defer { handle.closeFile() }
        return handle.readData(ofLength: 4) == Data([0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
    }

    public static func createTheme<Context: AccountContextProtocol>(context: Context, spec: SettingsAgentNewTheme) -> Signal<(theme: SettingsAgentTheme?, error: String?), NoError> {
        let current = theme
        var base: ColorPalette = current.colors
        if let id = spec.base {
            guard let local = locals.first(where: { $0.id == id }) else {
                return .single((nil, "base is one of \(localThemeIds.joined(separator: ", "))")) //TODOLANG
            }
            base = local.palette
        } else if let dark = spec.dark {
            base = dark ? nightAccentPalette : whitePalette
        }
        let known = Set(paletteColorKeys(base)).union(["bubbleBackground_outgoing"])
        if let unknown = spec.colors.keys.sorted().first(where: { !known.contains($0) }) {
            return .single((nil, "\(unknown) is not a theme color; use names like background, text, grayText, accent, bubbleBackground_incoming, bubbleBackground_outgoing, chatBackground")) //TODOLANG
        }
        let name = spec.name.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "=", with: " ").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else {
            return .single((nil, "name is required")) //TODOLANG
        }
        let dark = base.isDark
        let accentRGB = spec.accent.map { SettingsAgentThemeDesign.readableAccent($0, dark: dark) } ?? base.accent.rgb
        let designed = SettingsAgentThemeDesign.designed(base: base, name: name, accent: spec.accent, bubbles: spec.bubbles, tint: spec.tint)
        var body = designed.text
        for (key, color) in spec.colors.sorted(by: { $0.key < $1.key }) {
            body += "\(key) = " + String(format: "#%06x", color & 0xFFFFFF) + "\n"
        }

        let wallpaperStep: Signal<Wallpaper, NoError>
        let currentWallpaper = current.wallpaper.wallpaper
        var choice = spec.wallpaper
        if choice == "auto" {
            switch currentWallpaper {
            case .image, .custom, .file:
                choice = "keep"
            default:
                choice = "gradient"
            }
        }
        switch choice {
        case "gradient":
            let colors = SettingsAgentThemeDesign.wallpaper(accent: accentRGB, dark: dark, tint: spec.tint)
            let wallpaper = Wallpaper.gradient(nil, colors, nil)
            wallpaperStep = applyWallpaper(context: context, wallpaper: .colors(colors)) |> map { _ in wallpaper }
        case "none":
            wallpaperStep = applyWallpaper(context: context, wallpaper: .plain) |> map { _ in Wallpaper.none }
        default:
            wallpaperStep = .single(currentWallpaper)
        }

        let account = context.account
        return wallpaperStep |> deliverOnMainQueue |> mapToSignal { wallpaper -> Signal<(theme: SettingsAgentTheme?, error: String?), NoError> in
            let line: Signal<String, NoError>
            switch wallpaper {
            case let .image(representations, settings):
                if let largest = largestImageRepresentation(representations) {
                    line = uploadWallpaper(account: account, resource: largest.resource, mimeType: mimeType(account.postbox, largest.resource), settings: settings, forChat: false)
                        |> map { status -> String? in
                            if case let .complete(uploaded) = status, case let .file(file) = uploaded, !file.slug.isEmpty {
                                return "https://t.me/bg/\(file.slug)" + (settings.blur ? "?mode=blur" : "")
                            }
                            return nil
                        }
                        |> filter { $0 != nil }
                        |> map { $0! }
                        |> take(1)
                        |> `catch` { _ -> Signal<String, NoError> in .single("none") }
                        |> timeout(45, queue: .mainQueue(), alternate: .single("none"))
                } else {
                    line = .single("none")
                }
            default:
                line = .single(wallpaperLink(wallpaper) ?? "none")
            }
            return line |> deliverOnMainQueue |> mapToSignal { link in
                saveTheme(context: context, name: name, text: body + "wallpaper = \(link)\n", wallpaper: wallpaper)
            }
        }
    }

    private static func saveTheme<Context: AccountContextProtocol>(context: Context, name: String, text: String, wallpaper: Wallpaper) -> Signal<(theme: SettingsAgentTheme?, error: String?), NoError> {
        let current = theme
        guard let palette = importPalette(contents: text) else {
            return .single((nil, "The theme colors didn't work out. Try again.")) //TODOLANG
        }
        let accountManager = context.sharedContext.accountManager
        let prefix = context.meUrlPrefix
        let path = NSTemporaryDirectory() + "\(arc4random()).palette"
        guard (try? palette.toString.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)) != nil else {
            return .single((nil, "The theme file couldn't be written. Try again.")) //TODOLANG
        }
        let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true, size: (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value)
        var thumbnail: Data?
        let preview = SettingsHooks.shared.generateThemePreview(palette, wallpaper, current.backgroundMode)
        if let data = CFDataCreateMutable(nil, 0), let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, preview, nil)
            if CGImageDestinationFinalize(destination) {
                thumbnail = data as Data
            }
        }
        let record: (TelegramTheme?) -> Signal<Void, NoError> = { cloud in
            updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                var settings = settings.withUpdatedPalette(palette).withUpdatedCloudTheme(cloud)
                let defaultTheme = DefaultTheme(local: palette.parent, cloud: cloud.map { DefaultCloudTheme(cloud: $0, palette: palette, wallpaper: AssociatedWallpaper(cloud: nil, wallpaper: settings.wallpaper.wallpaper)) })
                if palette.isDark {
                    settings = settings.withUpdatedDefaultDark(defaultTheme)
                } else {
                    settings = settings.withUpdatedDefaultDay(defaultTheme)
                }
                settings = settings.withUpdatedDefaultIsDark(palette.isDark)
                return cloud == nil ? settings : settings.withSavedAssociatedTheme()
            })
        }
        let created = TelegramCore.createTheme(account: context.account, title: name, resource: resource, thumbnailData: thumbnail, settings: nil)
            |> map { result -> TelegramTheme? in
                if case let .result(cloud) = result {
                    return cloud
                }
                return nil
            }
            |> filter { $0 != nil }
            |> take(1)
            |> `catch` { _ -> Signal<TelegramTheme?, NoError> in .single(nil) }
            |> timeout(45, queue: .mainQueue(), alternate: .single(nil))
        return turnOffAutoNight(accountManager) |> mapToSignal { _ in record(nil) } |> mapToSignal { _ in created } |> mapToSignal { cloud -> Signal<(theme: SettingsAgentTheme?, error: String?), NoError> in
            guard let cloud else {
                return .single((nil, "The theme is applied on this Mac but Telegram didn't save it, so it has no link. Try again.")) //TODOLANG
            }
            return record(cloud) |> map { _ in
                (SettingsAgentTheme(id: cloud.slug, name: cloud.title, dark: palette.isDark, link: prefix + "addtheme/" + cloud.slug, mine: true, selected: true, night: false, nightSelected: false), nil)
            }
        }
    }

    public static func removeTheme<Context: AccountContextProtocol>(context: Context, id: String) -> Signal<(name: String?, error: String?), NoError> {
        guard let slug = themeSlug(id), !localThemeIds.contains(id) else {
            return .single((nil, "Only themes from Telegram's cloud can be removed; app_appearance lists them")) //TODOLANG
        }
        let accountManager = context.sharedContext.accountManager
        return cloudThemeList(context: context) |> deliverOnMainQueue |> mapToSignal { themes -> Signal<(name: String?, error: String?), NoError> in
            guard let cloud = themes.first(where: { $0.slug == slug }) ?? (theme.cloudTheme?.slug == slug ? theme.cloudTheme : nil) else {
                return .single((nil, "\(slug) is not one of the installed themes")) //TODOLANG
            }
            var signals: [Signal<Void, NoError>] = []
            if theme.cloudTheme?.id == cloud.id {
                signals.append(updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                    var settings = settings.withUpdatedCloudTheme(nil).withUpdatedToDefault(dark: settings.defaultIsDark, onlyLocal: true)
                    let defaultTheme = DefaultTheme(local: settings.palette.parent, cloud: nil)
                    if settings.defaultIsDark {
                        settings = settings.withUpdatedDefaultDark(defaultTheme)
                    } else {
                        settings = settings.withUpdatedDefaultDay(defaultTheme)
                    }
                    return settings.withSavedAssociatedTheme()
                }))
            }
            signals.append(deleteThemeInteractively(account: context.account, accountManager: accountManager, theme: cloud))
            return combineLatest(signals.map { $0 |> then(.single(Void())) |> take(1) }) |> take(1) |> timeout(30, queue: .mainQueue(), alternate: .single([])) |> map { _ in (cloud.title, nil) }
        }
    }

    public static func themeName(_ id: String) -> String? {
        return locals.first(where: { $0.id == id }).map { localizedString("AppearanceSettings.ColorTheme.\($0.palette.name)") }
    }
}
