import FeatureNavigation
import Foundation
import InputDataUI
import LoomUI
import Colors
import TelegramCore
import ThemeSettings
import ColorPalette
import SwiftSignalKit
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import AppAnalytics
import LoomCore
import LoomTelegram; import LoomTelegramAPI; import PlatformServices; import TelegramEngineBackend

private func settingsPeerColorsLabelColors(peer: EnginePeer?, context: any AccountContextProtocol, isDark: Bool) -> [PeerNameColors.Colors] {
    var colors:[PeerNameColors.Colors] = []
    if let nameColor = peer?.nameColor, let peer = peer, !peer._asPeer().isGroup && !peer._asPeer().isSupergroup {
        colors.append(nameColor.nameColors(context, isDark: isDark))
    }
    if let nameColor = peer?.profileColor {
        colors.append(context.peerNameColors.getProfile(nameColor, dark: isDark))
    }
    return colors
}

func peerNameColorFields(_ colors: PeerNameColors.Colors) -> [String: Value] {
    func hex(_ color: PlatformColor?) -> Value {
        color.map { .string(LoomColorHex.clampedSRGB($0, omittingOpaqueAlpha: true)) } ?? .null
    }
    return ["main": hex(colors.main), "secondary": hex(colors.secondary), "tertiary": hex(colors.tertiary), "ink": hex(colors.main.readableInk)]
}

func settingsPeerColorFacts(peer: EnginePeer?, context: any AccountContextProtocol, isDark: Bool) -> Value {
    [
        "name": peer?.nameColor.map { .record(peerNameColorFields($0.nameColors(context, isDark: isDark))) } ?? .null,
        "profile": peer?.profileColor.map { .record(peerNameColorFields(context.peerNameColors.getProfile($0, dark: isDark))) } ?? .null,
        "isGroup": .bool(peer.map { $0._asPeer().isGroup || $0._asPeer().isSupergroup } ?? false),
    ]
}

func settingsPeerColorsLabelValue(peer: EnginePeer?, context: any AccountContextProtocol, isDark: Bool = theme.colors.isDark) -> Value {
    .list(settingsPeerColorsLabelColors(peer: peer, context: context, isDark: isDark).map { .record(peerNameColorFields($0)) })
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
        return UserDefaults.settings.bool(forKey: key)
    }

    static func markTried() {
        if !tried {
            UserDefaults.settings.set(true, forKey: key)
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
    _ = (autoNightSettings(accountManager: context.sharedContext.accountManager) |> take(1) |> deliverOnMainQueue).start(next: { settings in
        settings.systemBased || settings.schedule != nil ? confirm() : applyDarkModeToggle(context: context, disableAutoNight: false)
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
                return EnginePreferencesEntry(settings.with(\.systemBased, false).with(\.schedule, nil))
            })
            transaction.updateSharedData(ApplicationSharedPreferencesKeys.themeSettings, { entry in
                EnginePreferencesEntry(updateTheme(entry?.get(ThemePaletteSettings.self) ?? ThemePaletteSettings.defaultTheme))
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

enum AccentTint {
    static func hex(_ color: PlatformColor) -> Value {
        .string(LoomColorHex.clampedSRGB(color, omittingOpaqueAlpha: true))
    }

    static func components(_ color: PlatformColor) -> Value {
        let rgb = color.sRGB
        return .list([.double(Double(rgb.redComponent)), .double(Double(rgb.greenComponent)), .double(Double(rgb.blueComponent))])
    }

    static func accent(_ colors: ColorPalette, messages: Bool, components: [Value]) -> PaletteAccentColor? {
        let tints = components.compactMap(color)
        guard let first = tints.first, tints.count <= 4 else { return nil }
        return messages ? PaletteAccentColor(colors.accent, tints) : PaletteAccentColor(first, colors.bubbleBackground_outgoing)
    }

    private static func color(_ value: Value) -> PlatformColor? {
        let rgb = (value.asList ?? []).compactMap(\.asDouble).map { max(0, min($0, 1)) }
        guard rgb.count == 3 else { return nil }
        return PlatformColor(red: CGFloat(rgb[0]), green: CGFloat(rgb[1]), blue: CGFloat(rgb[2]), alpha: 1)
    }
}

public final class AppearanceThemeDraft: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol
    private let cloud: TelegramTheme
    private let original: TelegramPresentationTheme?
    private let revisions = ValuePromise<Int>(0, ignoreRepeated: true)
    private var revision = 0
    private let prefix = "theme-preview:\(UUID().uuidString):"
    private let fallback = theme.withUpdatedChatMode(true).withUpdatedBackgroundSize(NSMakeSize(350, 350))
    private var prepared: TelegramPresentationTheme?
    private var paletteChoice = 0
    private var pattern: LoomPixelImage?
    private let environment: LoomUIEnvironment?, preview: (any ChatPagePreview)?

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let cloud: TelegramTheme = arguments.native("theme") else { return nil }
        self.context = context
        self.cloud = cloud
        self.original = arguments.native("initial")
        self.prepared = original
        self.environment = arguments.environment
        self.preview = AppActions.perform(.chatPreview, context, original != nil ? .editor : .theme)
        if arguments.id == "appearance.edittheme", original == nil { return nil }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        guard original == nil else { return bindEditor(&screen) }
        let images = LoomChainedImageSource(.prefix(prefix + "pattern:"), fallback: (context as? LoomUIContextProviding)?.loomImages, forwardsInlineMedia: false) { [weak self] _, _, _, _, update in
            update(self?.pattern, false)
            return nil
        }
        (screen.images, screen.media) = (images, { [prefix, preview] element, _ in element.style.image.hasPrefix(prefix) ? preview?.makeControl() : nil })
    }

    public func attach(_ screen: LoomScreenController) {
        guard original == nil else { return }
        screen.onPublish = { [weak self] value in
            guard let self, case let .list(fields) = value, fields.count == 2, case let .bool(bubbled) = fields[0] else { return }
            preview?.update(messages: settingsPreviewMessages(fields[1]), bubbled: bubbled, presentation: (prepared ?? fallback).withUpdatedChatMode(bubbled))
        }
    }

    public func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        if case let .checkThemeSlug(slug) = read.fields {
            emit(.emptyUpdate)
            guard let slug else { return {} }
            let check = getTheme(account: context.account, slug: slug) |> map { _ in "taken" } |> `catch` { error -> Signal<String, NoError> in .single(error == .slugInvalid ? "invalid" : "") }
            return (check |> delay(0.2, queue: .mainQueue())).start(next: { emit(LoomAppDataUpdate(["slug": .string(slug), "status": .string($0)])) }).dispose
        }
        guard read.operation == .themePreview else { return nil }
        if original != nil {
            let subscription = revisions.get().start(next: { [weak self] revision in
                guard let self, let value = self.prepared else { return }
                emit(LoomAppDataUpdate(["ready": true, "title": .string(self.cloud.title), "slug": .string(self.cloud.slug), "linkPrefix": .string(self.context.meUrlPrefix),
                                        "hasFile": .bool(self.cloud.file != nil), "revision": .int(revision), "dark": .bool(value.colors.isDark)]))
            })
            return { subscription.dispose() }
        }
        emit(LoomAppDataUpdate(record(finished: false)))
        guard prepared == nil else { return {} }
        let load = cloudThemePresentation(context, cloud, editing: false)
        |> deliverOn(Queue(name: "ThemePreview.Preparation"))
        |> map { value in _ = value?.backgroundMode; return value } |> deliverOnMainQueue
        let subscription = load.start(next: { [weak self] value in
            guard let self else { return }
            self.prepared = value
            emit(LoomAppDataUpdate(self.record(finished: true)))
        })
        return { subscription.dispose() }
    }

    public func perform(_ action: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        guard case let .applyThemePreview(bubbled) = action.fields else { return false }
        guard original == nil, let value = prepared else { return true }
        let associated = value.wallpaper.associated ?? AssociatedWallpaper(cloud: nil, wallpaper: value.wallpaper.wallpaper)
        _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager) { [cloud] settings in
            settings.selectingCloudTheme(cloud, palette: value.colors, wallpaper: associated)
                .updateWallpaper { _ in value.wallpaper }.withUpdatedBubbled(bubbled)
                .saveDefaultAccent(color: PaletteAccentColor(value.colors.accent, value.colors.bubbleBackground_outgoing))
                .saveDefaultWallpaper().withSavedAssociatedTheme()
        }.startStandalone()
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case .chooseThemePalette: choosePalette(call)
        case let .updateTheme(title, slug):
            guard let original, let value = prepared else { call.fail("failed"); return true }
            let changed = cloud.file == nil || original.colors != value.colors || original.wallpaper != value.wallpaper
            let palette = changed ? value.colors.withUpdatedName(title).toString : nil
            let image = changed ? SettingsHooks.themePreviewPNG(value.colors, value.wallpaper.wallpaper, value.backgroundMode) : nil
            saveCloudTheme(backend: backend, accountManager: context.sharedContext.accountManager, name: Self.edited(title, since: cloud.title), slug: Self.edited(slug, since: cloud.slug), cloud: cloud, palette: palette, preview: image, call: call) { [cloud, manager = context.sharedContext.accountManager] updated in
                updateThemeInteractivetly(accountManager: manager) { settings in
                    guard settings.cloudTheme?.id == cloud.id else { return settings }
                    let associated = AssociatedWallpaper(cloud: value.wallpaper.associated?.cloud, wallpaper: value.wallpaper.wallpaper)
                    return settings.selectingCloudTheme(updated, palette: value.colors, wallpaper: associated, isDark: original.colors.isDark)
                }
            }
        default: return false
        }
        return true
    }

    static func edited(_ value: String, since opened: String) -> String? { value == opened ? nil : value }

    private func record(finished: Bool) -> Value {
        let value = prepared ?? fallback
        let wallpaper: Value
        pattern = nil
        switch value.withUpdatedChatMode(true).controllerBackgroundMode {
        case let .color(color): wallpaper = ["colors": [.int(Int(PlatformColor(color).rgb))]]
        case let .gradient(colors, rotation):
            wallpaper = ["colors": .list(colors.map { .int(Int(PlatformColor($0).rgb)) }), "rotation": rotation.map { .int(Int($0)) } ?? .null]
        case let .background(image, intensity, colors, rotation):
            pattern = image.cgImage
            wallpaper = ["colors": colors.map { .list($0.map { .int(Int(PlatformColor($0).rgb)) }) } ?? .null, "hasPattern": .bool(pattern != nil),
                         "rotation": rotation.map { .int(Int($0)) } ?? .null, "intensity": intensity.map { .int(Int($0)) } ?? .null]
        case .plain, .tiled: wallpaper = .record([:])
        }
        return ["prepared": .bool(prepared != nil), "finished": .bool(finished), "imagePrefix": .string(prefix),
                "wallpaper": wallpaper, "chatBackground": .int(Int(value.colors.chatBackground.rgb)), "slug": .string(cloud.slug),
                "linkPrefix": .string(context.meUrlPrefix), "glass": .bool(System.liquidGlass)]
    }
}

extension AppearanceThemeDraft {
    private func bindEditor(_ screen: inout LoomScreenConfiguration) {
        guard let environment else { return }
        var shown: Int?
        func rows(_ element: any LoomMediaSlot) -> (any ChatPagePreview)? {
            guard element.image.hasPrefix("editThemePreview:"), let prepared, let preview else { return nil }
            if shown != revision {
                preview.update(messages: settingsPreviewMessages(element.embedState), bubbled: prepared.bubbled, presentation: prepared)
                shown = revision
            }
            return preview
        }
        let resolver = environment.resolver
        screen.environment = LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust) { [weak self] in
            var ui = environment.refresh()
            ui.theme.wallpaperProvider = { [weak self] in
                let mode = self?.prepared.map { LoomWallpaperMode($0.controllerBackgroundMode, plain: $0.colors.background.cgColor) ?? .color($0.colors.background.cgColor) }
                return (mode, 0)
            }
            return ui
        }
        screen.media = { element, _ in rows(element)?.makeControl() }
        screen.mediaMeasure = { element, width in
            guard width.isFinite, width > 0, let preview = rows(element) else { return nil }
            return CGSize(width: width, height: preview.height(width: width))
        }
    }

    func choosePalette(_ call: LoomCall) {
        guard original != nil else { return call.fail("failed") }
        call.waiveTimeout()
        FeatureFilePanelsHooks.filePanel(with: ["palette"], allowMultiple: false, for: context.window) { [weak self] paths in
            guard let self, !call.isCancelled, let presentation = self.prepared else { return }
            guard let path = paths?.first else { return call.reply() }
            self.paletteChoice += 1
            let choice = self.paletteChoice
            Queue.concurrentDefaultQueue().async {
                let palette = importPalette(path)
                Queue.mainQueue().async { [weak self] in
                    guard let self, !call.isCancelled else { return }
                    guard choice == self.paletteChoice else { return call.reply() }
                    guard let palette else { return call.fail("failed") }
                    self.apply(palette, call: call)
                }
            }
        }
    }

    private func apply(_ palette: ColorPalette, call: LoomCall) {
        guard let presentation = prepared else { return call.fail("failed") }
        let updated = presentation.withUpdatedColors(palette)
        func apply(_ value: TelegramPresentationTheme) {
            self.prepared = value
            self.revision += 1
            self.revisions.set(self.revision)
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
        guard let source = themeWallpaper(context: self.context, link: url) else { return call.fail("failed") }
        let load = source
        |> map { ThemeWallpaper(wallpaper: $0.0, associated: AssociatedWallpaper(cloud: $0.1, wallpaper: $0.0)) }
        |> `catch` { _ -> Signal<ThemeWallpaper, NoError> in .single(ThemeWallpaper(wallpaper: .none, associated: AssociatedWallpaper(cloud: nil, wallpaper: .none))) }
        call.complete(load |> take(1), value: { wallpaper in
            apply(updated.withUpdatedWallpaper(wallpaper))
            return .null
        })
    }
}

public final class NewThemePage: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol
    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .createTheme(title) = write.fields else { return false }
        let manager = context.sharedContext.accountManager
        let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
        let preview = SettingsHooks.themePreviewPNG(palette, theme.wallpaper.wallpaper, theme.backgroundMode)
        saveCloudTheme(backend: backend, accountManager: manager, name: title, slug: nil, cloud: nil, palette: palette.toString, preview: preview, call: call) { cloud in
            updateThemeInteractivetly(accountManager: manager) { $0.withUpdatedCloudTheme(cloud) }
        }
        return true
    }
}

private func saveCloudTheme(backend: LoomAppDataAccountBackend, accountManager: AccountManager<TelegramAccountManagerTypes>, name: String?, slug: String?,
                            cloud: TelegramTheme?, palette: String?, preview: Data?, call: LoomCall, applied: @escaping (TelegramTheme) -> Signal<Void, NoError>) {
    var resource: LocalFileReferenceMediaResource?, temporary: URL?
    if let palette {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("palette")
        let data = Data(palette.utf8)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return call.fail("failed") }
        resource = LocalFileReferenceMediaResource(localFilePath: file.path, randomId: Int64.random(in: Int64.min ... Int64.max), isUniquelyReferencedTemporaryFile: true, size: Int64(data.count))
        temporary = file
    }
    let request: Signal<CreateThemeResult, CreateThemeError>
    if let cloud, name == nil, slug == nil, resource == nil {
        request = .single(.result(cloud))
    } else if let cloud {
        request = updateTheme(account: backend.engine.account, accountManager: accountManager, theme: cloud, title: name, slug: slug, resource: resource, thumbnailData: preview, settings: nil)
    } else {
        request = TelegramCore.createTheme(account: backend.engine.account, title: name ?? "", resource: resource, thumbnailData: preview, settings: nil)
    }
    let signal = request |> mapToSignal { result -> Signal<Void, CreateThemeError> in
        guard case let .result(updated) = result else { return .complete() }
        return applied(updated) |> castError(CreateThemeError.self)
    } |> take(1) |> then(.fail(.generic)) |> afterDisposed { [temporary] in if let temporary { try? FileManager.default.removeItem(at: temporary) } }
    backend.complete(call, signal, value: { _ in cloud == nil ? .null : true }, error: { error in
        guard cloud != nil else { return "failed" }
        switch error {
        case .slugOccupied: return "taken"
        case .slugInvalid: return "invalid"
        case .generic: return "failed"
        }
    })
}

final class AppearancePreviewRows {
    private let context: any AccountContextProtocol
    private let sampleAuthor: Bool
    private let preview: (any ChatPagePreview)?
    private var presentation: TelegramPresentationTheme?
    private var sample: Value = .null

    init(context: any AccountContextProtocol, sampleAuthor: Bool = false) {
        self.context = context
        self.sampleAuthor = sampleAuthor
        self.preview = AppActions.perform(.chatPreview, context, sampleAuthor ? .accent : .settings)
    }

    func update(presentation: TelegramPresentationTheme) {
        self.presentation = presentation
        refresh()
    }

    private func adopt(_ next: Value) {
        guard next != sample else { return }
        sample = next
        refresh()
    }

    private func refresh() {
        guard let presentation else { return }
        preview?.update(messages: settingsPreviewMessages(sample, me: sampleAuthor ? nil : context.myPeer.map { (EnginePeer($0), $0.displayTitle) }), bubbled: presentation.bubbled, presentation: presentation)
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self, element.style.image.hasPrefix("appearance.preview:") else { return nil }
            self.adopt(element.style.embedState)
            return self.preview?.makeControl()
        }
    }

    var measure: LoomNativeControlMeasure {
        { [weak self] element, width in
            guard let self, element.style.image.hasPrefix("appearance.preview:"), let preview = self.preview else { return nil }
            self.adopt(element.style.embedState)
            return CGSize(width: width, height: preview.height(width: width))
        }
    }
}
