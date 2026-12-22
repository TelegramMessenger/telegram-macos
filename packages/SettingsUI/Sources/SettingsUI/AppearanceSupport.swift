import FeatureNavigation
import Cocoa
import InputDataUI
import LoomUI
import LoomAppKit; import Colors; import ColorEquality
import TelegramCore
import ThemeSettings
import ColorPalette
import SwiftSignalKit
import Postbox
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import AppAnalytics
import LoomCore
import LoomTelegram

private func settingsPeerColorsLabelColors(peer: Peer?, context: any AccountContextProtocol, isDark: Bool) -> [PeerNameColors.Colors] {
    var colors:[PeerNameColors.Colors] = []
    if let nameColor = peer?.nameColor, let peer = peer, !peer.isGroup && !peer.isSupergroup {
        colors.append(nameColor.nameColors(context, isDark: isDark))
    }
    if let nameColor = peer?.profileColor {
        colors.append(context.peerNameColors.getProfile(nameColor, dark: isDark))
    }
    return colors
}

func peerNameColorFields(_ colors: PeerNameColors.Colors) -> [String: Value] {
    func hex(_ color: NSColor?) -> Value {
        color.map { .string(LoomColorHex.clampedSRGB($0.srgba, omittingOpaqueAlpha: true)) } ?? .null
    }
    return ["main": hex(colors.main), "secondary": hex(colors.secondary), "tertiary": hex(colors.tertiary)]
}

func settingsPeerColorFacts(peer: Peer?, context: any AccountContextProtocol, isDark: Bool) -> Value {
    [
        "name": peer?.nameColor.map { .record(peerNameColorFields($0.nameColors(context, isDark: isDark))) } ?? .null,
        "profile": peer?.profileColor.map { .record(peerNameColorFields(context.peerNameColors.getProfile($0, dark: isDark))) } ?? .null,
        "isGroup": .bool(peer.map { $0.isGroup || $0.isSupergroup } ?? false),
    ]
}

public func settingsPeerColorsLabelValue(peer: Peer?, context: any AccountContextProtocol, isDark: Bool = theme.colors.isDark) -> Value {
    .list(settingsPeerColorsLabelColors(peer: peer, context: context, isDark: isDark).map { .record(peerNameColorFields($0)) })
}

public struct CloudThemesCachedData {
    public let themes: [TelegramTheme]

    public init(themes: [TelegramTheme]) {
        self.themes = themes
    }
}


public struct InstallCloudThemeCachedData : Equatable {
    public let palette: ColorPalette
    public let wallpaper: Wallpaper
    public let cloudWallpaper: TelegramWallpaper?
}
public enum InstallThemeSource : Equatable {
    case local(ColorPalette)
    case cloud(TelegramTheme, InstallCloudThemeCachedData?)
}


enum MonochromeThemeIntroStore {
    private static let key = "monochromeThemeTried"

    static var tried: Bool {
        return UserDefaults.standard.bool(forKey: key)
    }

    static func markTried() {
        if !tried {
            UserDefaults.standard.set(true, forKey: key)
        }
    }
}

public func toggleDarkMode(context: any AccountContextProtocol) {
    requestDarkModeToggle(context: context) {
        SettingsNotices.show("disableAutoNight", context: context) { answer in
            if answer == "disable" { applyDarkModeToggle(context: context, disableAutoNight: true) }
        }
    }
}

func requestDarkModeToggle(context: any AccountContextProtocol, confirm: @escaping () -> Void) {
    let nightSettings = autoNightSettings(accountManager: context.sharedContext.accountManager) |> take(1) |> deliverOnMainQueue
    _ = nightSettings.start(next: { settings in
        if settings.systemBased || settings.schedule != nil {
            confirm()
        } else {
            applyDarkModeToggle(context: context, disableAutoNight: false)
        }
    })
}

func applyDarkModeToggle(context: any AccountContextProtocol, disableAutoNight: Bool) {
    let targetDark = !theme.colors.isDark
    sendThemeModeChange(dark: targetDark)
    let updateTheme: (ThemePaletteSettings) -> ThemePaletteSettings = {
        $0.withUpdatedToDefault(dark: targetDark).withUpdatedDefaultIsDark(targetDark)
    }
    if disableAutoNight {
        _ = context.sharedContext.accountManager.transaction { transaction -> Void in
            transaction.updateSharedData(ApplicationSharedPreferencesKeys.autoNight, { entry in
                let settings = entry?.get(AutoNightThemePreferences.self) ?? AutoNightThemePreferences.defaultSettings
                return PreferencesEntry(settings.withUpdatedSystemBased(false).withUpdatedSchedule(nil))
            })
            transaction.updateSharedData(ApplicationSharedPreferencesKeys.themeSettings, { entry in
                PreferencesEntry(updateTheme(entry?.get(ThemePaletteSettings.self) ?? ThemePaletteSettings.defaultTheme))
            })
        }.start()
    } else {
        _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: updateTheme).start()
    }
}

public func nightModeChanged(_ system: Bool) {
    if system { sendThemeModeSystem() }
    else { sendThemeModeChange(dark: theme.colors.isDark) }
}

func sendThemeModeChange(dark: Bool) {
    Analytics.shared.send(AnalyticsEvents.settingsChange(.appearanceThemeMode(dark ? .dark : .light)))
}

func sendThemeModeSystem() {
    Analytics.shared.send(AnalyticsEvents.settingsChange(.appearanceThemeMode(.system)))
}

extension ThemePaletteSettings {
    func updatingDefaultTheme(_ defaultTheme: DefaultTheme, isDark: Bool) -> ThemePaletteSettings {
        isDark ? withUpdatedDefaultDark(defaultTheme) : withUpdatedDefaultDay(defaultTheme)
    }

    func selectingLocalPalette(_ palette: ColorPalette) -> ThemePaletteSettings {
        withUpdatedPalette(palette).withUpdatedCloudTheme(nil)
            .updatingDefaultTheme(DefaultTheme(local: palette.parent, cloud: nil), isDark: palette.isDark)
            .installDefaultWallpaper().installDefaultAccent()
            .withUpdatedDefaultIsDark(palette.isDark).withSavedAssociatedTheme()
    }

    func selectingCloudTheme(_ cloud: TelegramTheme, palette: ColorPalette, wallpaper: AssociatedWallpaper, isDark: Bool? = nil) -> ThemePaletteSettings {
        let dark = isDark ?? palette.isDark
        let defaultTheme = DefaultTheme(local: palette.parent, cloud: DefaultCloudTheme(cloud: cloud, palette: palette, wallpaper: wallpaper))
        return withUpdatedPalette(palette).withUpdatedCloudTheme(cloud)
            .updatingDefaultTheme(defaultTheme, isDark: dark)
            .withUpdatedDefaultIsDark(dark)
    }

    func restoringLocalPalette() -> ThemePaletteSettings {
        let settings = withUpdatedCloudTheme(nil).withUpdatedToDefault(dark: defaultIsDark, onlyLocal: true)
        return settings.updatingDefaultTheme(DefaultTheme(local: settings.palette.parent, cloud: nil), isDark: settings.defaultIsDark)
            .withSavedAssociatedTheme()
    }

    func resettingToDefaults() -> ThemePaletteSettings {
        let builtin: TelegramBuiltinTheme = defaultIsDark ? .nightAccent : .dayClassic
        let accent = defaultIsDark ? nightAccentPalette.accent : dayClassicPalette.accent
        let base = palette.parent.palette.isDark == palette.isDark ? palette.parent.palette : builtin.palette
        return withUpdatedPalette(base, selecting: false)
            .updatingDefaultTheme(DefaultTheme(local: builtin, cloud: nil), isDark: defaultIsDark)
            .saveDefaultAccent(color: PaletteAccentColor(accent))
            .installDefaultAccent().withUpdatedCloudTheme(nil)
            .installDefaultWallpaper()
    }
}

enum AccentTint {
    static func hex(_ color: NSColor) -> Value {
        .string(LoomColorHex.clampedSRGB(color.srgba, omittingOpaqueAlpha: true))
    }

    static func components(_ color: NSColor) -> Value {
        let rgb = color.usingColorSpaceName(.deviceRGB)!
        return .list([.double(Double(rgb.redComponent)), .double(Double(rgb.greenComponent)), .double(Double(rgb.blueComponent))])
    }

    static func accent(_ colors: ColorPalette, messages: Bool, components: [Value]) -> PaletteAccentColor? {
        let tints = components.compactMap(color)
        guard let first = tints.first, tints.count <= 4 else { return nil }
        return messages ? PaletteAccentColor(colors.accent, tints) : PaletteAccentColor(first, colors.bubbleBackground_outgoing)
    }

    private static func color(_ value: Value) -> NSColor? {
        let rgb = (value.asList ?? []).compactMap(\.asDouble).map { max(0, min($0, 1)) }
        guard rgb.count == 3 else { return nil }
        return NSColor(deviceRed: CGFloat(rgb[0]), green: CGFloat(rgb[1]), blue: CGFloat(rgb[2]), alpha: 1)
    }
}

public final class AppearanceThemeDraft {
    private let context: any AccountContextProtocol
    private let cloud: TelegramTheme
    private let original: TelegramPresentationTheme?
    private let revisions = ValuePromise<Int>(0, ignoreRepeated: true)
    private var revision = 0
    private let prefix = "theme-preview:\(UUID().uuidString):"
    private let fallback = theme.withUpdatedChatMode(true).withUpdatedBackgroundSize(NSMakeSize(350, 350))
    private var prepared: TelegramPresentationTheme?
    private var pattern: CGImage?

    init(context: any AccountContextProtocol, cloud: TelegramTheme, editing: TelegramPresentationTheme? = nil) {
        self.context = context
        self.cloud = cloud
        self.original = editing
        self.prepared = editing
    }

    func configuration() -> LoomScreenConfiguration {
        let preview = SettingsHooks.shared.makeThemeChatPreview(context, false)
        let images = LoomChainedImageSource(.prefix(prefix + "pattern:"), fallback: (context as? LoomUIContextProviding)?.loomImages, forwardsInlineMedia: false) { [weak self] _, _, _, _, update in
            update(self?.pattern, false)
            return nil
        }
        return LoomScreenConfiguration(media: { [prefix] element, _ in
            guard element.style.image.hasPrefix(prefix) else { return nil }
            return preview?.makeControl()
        }, images: images, configure: { [self] controller in
            guard let screen = (controller as? LoomScreenModal)?.screen else { return }
            _ = screen.hostObject("theme.draft") { self }
            screen.onPublish = { [weak self] value in
                guard let self, case let .list(fields) = value, fields.count == 2, case let .bool(bubbled) = fields[0] else { return }
                let presentation = (self.prepared ?? self.fallback).withUpdatedChatMode(bubbled)
                preview?.update(messages: settingsPreviewMessages(fields[1]), bubbled: bubbled, presentation: presentation)
            }
        })
    }

    public static func observe(_ call: LoomCall, emit: @escaping (Value) -> Void) -> () -> Void {
        guard let draft: AppearanceThemeDraft = call.ownerScreen?.hostObject("theme.draft") else { return {} }
        if draft.original != nil {
            let subscription = draft.revisions.get().start(next: { [weak draft] revision in
                guard let draft, let value = draft.prepared else { return }
                emit(["ready": true, "title": .string(draft.cloud.title), "slug": .string(draft.cloud.slug), "linkPrefix": .string(draft.context.meUrlPrefix),
                      "hasFile": .bool(draft.cloud.file != nil), "revision": .int(revision), "dark": .bool(value.colors.isDark)])
            })
            return { subscription.dispose() }
        }
        emit(draft.record(draft.prepared == nil ? "loading" : "ready"))
        guard draft.prepared == nil else { return {} }
        let load = cloudThemePresentation(draft.context, draft.cloud, editing: false)
        |> deliverOn(Queue(name: "ThemePreview.Preparation"))
        |> map { value in
            _ = value?.backgroundMode
            return value
        } |> deliverOnMainQueue
        let subscription = load.start(next: { [weak draft] value in
            guard let draft else { return }
            draft.prepared = value
            emit(draft.record(value == nil ? "failed" : "ready"))
        })
        return { subscription.dispose() }
    }

    public static func apply(_ call: LoomCall, bubbled: Bool) {
        guard let draft: AppearanceThemeDraft = call.ownerScreen?.hostObject("theme.draft"), draft.original == nil, let value = draft.prepared else { return }
        let associated = value.wallpaper.associated ?? AssociatedWallpaper(cloud: nil, wallpaper: value.wallpaper.wallpaper)
        _ = updateThemeInteractivetly(accountManager: draft.context.sharedContext.accountManager) { [cloud = draft.cloud] settings in
            settings.selectingCloudTheme(cloud, palette: value.colors, wallpaper: associated)
                .updateWallpaper { _ in value.wallpaper }.withUpdatedBubbled(bubbled)
                .saveDefaultAccent(color: PaletteAccentColor(value.colors.accent, value.colors.bubbleBackground_outgoing))
                .saveDefaultWallpaper().withSavedAssociatedTheme()
        }.startStandalone()
    }

    private func record(_ status: String) -> Value {
        let value = prepared ?? fallback
        let wallpaper: Value
        pattern = nil
        switch value.withUpdatedChatMode(true).controllerBackgroundMode {
        case let .color(color): wallpaper = ["colors": [.int(Int(color.rgb))]]
        case let .gradient(colors, rotation):
            wallpaper = ["colors": .list(colors.map { .int(Int($0.rgb)) }), "rotation": rotation.map { .int(Int($0)) } ?? .null]
        case let .background(image, intensity, colors, rotation):
            pattern = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            wallpaper = ["colors": colors.map { .list($0.map { .int(Int($0.rgb)) }) } ?? .null, "hasPattern": .bool(pattern != nil),
                         "rotation": rotation.map { .int(Int($0)) } ?? .null, "intensity": intensity.map { .int(Int($0)) } ?? .null]
        case .plain, .tiled: wallpaper = .record([:])
        }
        return ["status": .string(status), "imagePrefix": .string(prefix), "revision": .int(prepared == nil ? 0 : 1),
                "wallpaper": wallpaper, "chatBackground": .int(Int(value.colors.chatBackground.rgb)), "slug": .string(cloud.slug),
                "linkPrefix": .string(context.meUrlPrefix), "glass": .bool(System.liquidGlass)]
    }
}

extension AppearanceThemeDraft {
    func editor(_ environment: LoomUIEnvironment) -> LoomScreenConfiguration {
        let preview = SettingsHooks.shared.makeThemeChatPreview(context, true)
        var shown: Int?
        func rows(_ element: Element) -> AppearanceDrawnPreview? {
            guard element.style.image.hasPrefix("editThemePreview:"), let prepared, let preview else { return nil }
            if shown != revision {
                preview.update(messages: settingsPreviewMessages(element.style.embedState), bubbled: prepared.bubbled, presentation: prepared)
                shown = revision
            }
            return preview
        }
        let resolver = environment.resolver
        let live = LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust) { [weak self] in
            var ui = environment.refresh()
            ui.theme.wallpaperProvider = { [weak self] in
                let mode = self?.prepared.map { settingsWallpaperMode($0.controllerBackgroundMode, plain: $0.colors.background.cgColor) ?? .color($0.colors.background.cgColor) }
                return (mode, 0)
            }
            return ui
        }
        return LoomScreenConfiguration(environment: live, media: { element, _ in rows(element)?.makeControl() }, mediaMeasure: { element, width in
            guard width.isFinite, width > 0, let preview = rows(element) else { return nil }
            return CGSize(width: width, height: preview.height(width: width))
        }, configure: { [self] controller in
            _ = (controller as? LoomScreenModal)?.screen.hostObject("theme.draft") { self }
        })
    }

    public static func choosePalette(_ call: LoomCall) {
        guard let draft: AppearanceThemeDraft = call.ownerScreen?.hostObject("theme.draft"), draft.original != nil else { return call.fail("failed") }
        call.waiveTimeout()
        FeatureFilePanelsHooks.filePanel(with: ["palette"], allowMultiple: false, for: draft.context.window) { [weak draft] paths in
            guard let draft, !call.isCancelled, let presentation = draft.prepared else { return }
            guard let path = paths?.first else { return call.reply() }
            guard let palette = importPalette(path) else { return call.fail("failed") }
            let updated = presentation.withUpdatedColors(palette)
            func apply(_ value: TelegramPresentationTheme) {
                draft.prepared = value
                draft.revision += 1
                draft.revisions.set(draft.revision)
            }
            if palette.wallpaper == presentation.colors.wallpaper {
                apply(updated)
                return call.reply()
            }
            guard case let .url(url) = palette.wallpaper else {
                let wallpaper = palette.wallpaper.wallpaper
                apply(updated.withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper, associated: AssociatedWallpaper(cloud: nil, wallpaper: wallpaper))))
                return call.reply()
            }
            guard case let .wallpaperSlug(slug, settings) = AppActions.perform(.settingsInAppLink, draft.context, url as NSString) ?? .other else { return call.fail("failed") }
            let load = fetchCloudWallpaper(context: draft.context, slug: slug, settings: settings)
            |> map { ThemeWallpaper(wallpaper: $0.0, associated: AssociatedWallpaper(cloud: $0.1, wallpaper: $0.0)) }
            |> `catch` { _ -> Signal<ThemeWallpaper, NoError> in .single(ThemeWallpaper(wallpaper: .none, associated: AssociatedWallpaper(cloud: nil, wallpaper: .none))) }
            call.complete(load |> take(1), value: { wallpaper in
                apply(updated.withUpdatedWallpaper(wallpaper))
                return .null
            })
        }
    }

    public static func upload(_ call: LoomCall, title: String) -> (TelegramTheme?, String?, Data?, (TelegramTheme) -> Signal<Void, NoError>)? {
        guard let draft: AppearanceThemeDraft = call.ownerScreen?.hostObject("theme.draft"), let original = draft.original, let value = draft.prepared else { return nil }
        let cloud = draft.cloud
        let manager = draft.context.sharedContext.accountManager
        let changed = cloud.file == nil || original.colors != value.colors || original.wallpaper != value.wallpaper
        let palette = changed ? value.colors.withUpdatedName(title).toString : nil
        let image = changed ? SettingsHooks.shared.themePreviewPNG(value.colors, value.wallpaper.wallpaper, value.backgroundMode) : nil
        return (cloud, palette, image, { updated in
            updateThemeInteractivetly(accountManager: manager) { settings in
                guard settings.cloudTheme?.id == cloud.id else { return settings }
                let associated = AssociatedWallpaper(cloud: value.wallpaper.associated?.cloud, wallpaper: value.wallpaper.wallpaper)
                return settings.selectingCloudTheme(updated, palette: value.colors, wallpaper: associated, isDark: original.colors.isDark)
            }
        })
    }
}

func settingsWallpaperMode(_ mode: TableBackgroundMode, plain: CGColor) -> LoomWallpaperMode? {
    switch mode {
    case let .color(color):
        return .color(color.cgColor)
    case let .gradient(colors, rotation):
        return .gradient(colors.map(\.cgColor), rotation: CGFloat(rotation ?? 0))
    case let .background(image, intensity, colors, rotation):
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return .pattern(cgImage, size: image.size, colors: (colors ?? []).map(\.cgColor), intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
    case .plain:
        return .color(plain)
    case .tiled:
        return nil
    }
}

final class AppearancePreviewRows {
    private let context: any AccountContextProtocol
    private let sampleAuthor: Bool
    private let preview: AppearanceDrawnPreview?
    private var presentation: TelegramPresentationTheme?
    private var sample: Value = .null

    init(context: any AccountContextProtocol, sampleAuthor: Bool = false) {
        self.context = context
        self.sampleAuthor = sampleAuthor
        self.preview = SettingsHooks.shared.makeDrawnChatPreview(context, sampleAuthor)
    }

    func update(presentation: TelegramPresentationTheme) {
        self.presentation = presentation
        refresh()
    }

    private func adopt(_ element: Element) {
        let next = element.style.embedState
        guard next != sample else { return }
        sample = next
        refresh()
    }

    private func refresh() {
        guard let presentation else { return }
        preview?.update(messages: settingsPreviewMessages(sample, me: sampleAuthor ? nil : context.myPeer.map { ($0, $0.displayTitle) }), bubbled: presentation.bubbled, presentation: presentation)
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self, element.style.image.hasPrefix("appearance.preview:") else { return nil }
            self.adopt(element)
            return self.preview?.makeControl()
        }
    }

    var measure: LoomNativeControlMeasure {
        { [weak self] element, width in
            guard let self, element.style.image.hasPrefix("appearance.preview:"), let preview = self.preview else { return nil }
            self.adopt(element)
            return CGSize(width: width, height: preview.height(width: width))
        }
    }
}
