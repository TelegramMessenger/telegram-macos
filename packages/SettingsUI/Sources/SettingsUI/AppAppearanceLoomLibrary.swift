import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ThemeSettings
import ColorPalette
import Localization
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AlertsUI
import TelegramMediaUtils
import ImageDecodeXPC
import LoomCore
import LoomUI
import LoomTelegram

private extension TelegramApplicationIcons.Icon {
    var isPremium: Bool {
        if let fileName = file.fileName, fileName.contains("Premium") {
            return true
        }
        return false
    }
}

public enum AppAppearanceLoomLibrary {
    private struct Snapshot {
        let settings: ThemePaletteSettings
        let cloudThemes: [TelegramTheme]
        let autoNight: AutoNightThemePreferences
        let appearance: Appearance
        let dockIcons: TelegramApplicationIcons
        let dock: DockSettings
    }

    private final class Holder {
        let update = MetaDisposable()
        let applyCloud = MetaDisposable()
        let peer = MetaDisposable()
        let nameColors = MetaDisposable()
        let accentData = MetaDisposable()
        let dockFetch = DisposableSet()
        let dockStatus = DisposableSet()
        var snapshot: Snapshot?
        var myPeer: TelegramUser?
        var accents: [AppearanceAccentColor] = []
        var cachedAccents: [Int64: InstallCloudThemeCachedData] = [:]
        var clouds: [String: TelegramTheme] = [:]
        var dockIcons: [String: TelegramApplicationIcons.Icon] = [:]
        var dockLoading: [String: Bool] = [:]
        var dockWatched = Set<String>()
        var building = false
        var previewRevision = 0
        var previewKey: (TelegramPresentationTheme, PeerEquatable?)?
        deinit {
            update.dispose()
            applyCloud.dispose()
            peer.dispose()
            nameColors.dispose()
            accentData.dispose()
            dockFetch.dispose()
            dockStatus.dispose()
        }
    }

    static func cloudKey(_ theme: TelegramTheme) -> String {
        "c\(theme.id)"
    }

    private static func argb(_ color: NSColor) -> Value {
        .int(Int(color.argb))
    }

    private static func hsb(_ color: NSColor) -> Value {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        return .record([
            "hue": .double(Double(rgb.hueComponent * 360)),
            "saturation": .double(Double(rgb.saturationComponent)),
            "brightness": .double(Double(rgb.brightnessComponent)),
        ])
    }

    private static func background(_ presentation: TelegramPresentationTheme) -> Value {
        switch presentation.backgroundMode {
        case .background:
            return .record(["kind": "background"])
        case .tiled:
            return .record(["kind": "tiled"])
        case .gradient:
            return .record(["kind": "gradient"])
        case .plain:
            return .record(["kind": "plain"])
        case let .color(color):
            return .record(["kind": "color", "color": argb(color), "palette": argb(presentation.colors.background)])
        }
    }

    private static func state(_ presentation: TelegramPresentationTheme, active: TelegramPresentationTheme, fields: [String: Value]) -> Value {
        var fields = fields
        let colors = presentation.colors
        fields["bubbled"] = .bool(presentation.bubbled)
        fields["backdrop"] = argb(colors.chatBackground)
        fields["background"] = background(presentation)
        fields["dark"] = .bool(presentation.dark)
        fields["parent"] = .string(colors.parent.rawValue)
        fields["fontSize"] = .double(Double(presentation.fontSize))
        fields["activeParent"] = .string(active.colors.parent.rawValue)
        fields["activeCloud"] = active.cloudTheme.map { .string(cloudKey($0)) } ?? .null
        fields["customAccent"] = .bool(active.colors.accent != active.colors.basicAccent)
        return .record(fields)
    }

    public static func make(context: any AccountContextProtocol) -> (libraries: LoomLibraries, images: LoomImageSource, media: LoomNativeControlFactory, measure: LoomNativeControlMeasure) {
        let libraries = LoomLibraries([LoomTelegramLibraries.appearance])
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        let accountManager = context.sharedContext.accountManager
        let holder = Holder()
        let images = AppearanceLoomImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let thumbnails = LoomThemeThumbnails(context: context, presentation: theme, fallback: images)
        let preview = AppearancePreviewRows(context: context)

        if theme.colors.parent.isMonochrome {
            MonochromeThemeIntroStore.markTried()
        }

        func updateTheme(_ f: @escaping (ThemePaletteSettings) -> ThemePaletteSettings) {
            holder.update.set(updateThemeInteractivetly(accountManager: accountManager, f: f).start())
        }

        func apply(_ source: InstallThemeSource) {
            switch source {
            case let .local(palette):
                updateTheme { settings in
                    var settings = settings.withUpdatedPalette(palette).withUpdatedCloudTheme(nil)
                    let defaultTheme = DefaultTheme(local: palette.parent, cloud: nil)
                    if palette.isDark {
                        settings = settings.withUpdatedDefaultDark(defaultTheme)
                    } else {
                        settings = settings.withUpdatedDefaultDay(defaultTheme)
                    }
                    return settings.installDefaultWallpaper().installDefaultAccent().withUpdatedDefaultIsDark(palette.isDark).withSavedAssociatedTheme()
                }
            case let .cloud(cloud, cached):
                if let cached = cached {
                    holder.update.set(updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                        var settings = settings.withUpdatedPalette(cached.palette).withUpdatedCloudTheme(cloud)
                        settings = settings.updateWallpaper { _ in
                            ThemeWallpaper(wallpaper: cached.wallpaper, associated: AssociatedWallpaper(cloud: cached.cloudWallpaper, wallpaper: cached.wallpaper))
                        }
                        let defaultTheme = DefaultTheme(local: cached.palette.parent, cloud: DefaultCloudTheme(cloud: cloud, palette: cached.palette, wallpaper: AssociatedWallpaper(cloud: cached.cloudWallpaper, wallpaper: cached.wallpaper)))
                        if cached.palette.isDark {
                            settings = settings.withUpdatedDefaultDark(defaultTheme)
                        } else {
                            settings = settings.withUpdatedDefaultDay(defaultTheme)
                        }
                        return settings.saveDefaultWallpaper().withUpdatedDefaultIsDark(cached.palette.isDark).withSavedAssociatedTheme()
                    }).start(completed: {
                        holder.applyCloud.set((AppActions.perform(.settingsDownloadAndApplyCloudTheme, context, (cloud, cached.palette, true)) ?? .complete()).start())
                    }))
                } else if cloud.file != nil {
                    holder.applyCloud.set(showModalProgress(signal: AppActions.perform(.settingsDownloadAndApplyCloudTheme, context, (cloud, nil, true)) ?? .complete(), for: context.window).start())
                } else {
                    showEditThemeModalController(context: context, theme: cloud)
                }
            }
        }

        func reportThemeMode(_ source: InstallThemeSource, systemBased: Bool) {
            let targetIsDark: Bool?
            switch source {
            case let .local(palette):
                targetIsDark = palette.isDark
            case let .cloud(_, cached):
                targetIsDark = cached?.palette.isDark
            }
            if let targetIsDark = targetIsDark, systemBased || targetIsDark != theme.colors.isDark {
                sendThemeModeChange(dark: targetIsDark)
            }
        }

        var send: (() -> Void)?

        func watchDock(id: String, icon: TelegramApplicationIcons.Icon) {
            guard !holder.dockWatched.contains(id) else { return }
            holder.dockWatched.insert(id)
            let mediaBox = context.account.postbox.mediaBox
            holder.dockFetch.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .other, reference: .media(media: AnyMediaReference.message(message: icon.reference, media: icon.file), resource: icon.file.resource)).start())
            let signal = mediaBox.resourceStatus(icon.file.resource, approximateSynchronousValue: true) |> deliverOnMainQueue
            holder.dockStatus.add(signal.start(next: { status in
                let loading: Bool
                if case .Local = status { loading = false } else { loading = true }
                images.dockPath(id, mediaBox.resourceStoragePath(icon.file.resource))
                if holder.dockLoading[id] != loading {
                    holder.dockLoading[id] = loading
                    if !holder.building {
                        send?()
                    }
                }
            }))
        }

        func record(_ snapshot: Snapshot) -> Value {
            let presentation = snapshot.appearance.presentation
            let colors = presentation.colors
            let currentTheme = presentation.cloudTheme
            let extraTheme = currentTheme.flatMap { current in
                snapshot.cloudThemes.contains(where: { $0.id == current.id }) ? nil : current
            }
            var cloudThemes = Array(snapshot.cloudThemes.reversed())
            if let extraTheme { cloudThemes.append(extraTheme) }

            let settings = snapshot.settings
            let dayClassicCloud = settings.associated.first(where: { $0.local == dayClassicPalette.parent })?.cloud?.cloud
            let dayCloud = settings.associated.first(where: { $0.local == whitePalette.parent })?.cloud?.cloud
            let nightAccentCloud = settings.associated.first(where: { $0.local == nightAccentPalette.parent })?.cloud?.cloud
            var locals: [LocalPaletteWithReference] = [LocalPaletteWithReference(palette: dayClassicPalette, cloud: dayClassicCloud),
                                                       LocalPaletteWithReference(palette: whitePalette, cloud: dayCloud),
                                                       LocalPaletteWithReference(palette: nightAccentPalette, cloud: nightAccentCloud),
                                                       LocalPaletteWithReference(palette: systemPalette, cloud: nil),
                                                       LocalPaletteWithReference(palette: colors.isDark ? monochromeDarkPalette : monochromePalette, cloud: nil)]
            for (i, local) in locals.enumerated() {
                if let accent = settings.accents.first(where: { $0.name == local.palette.parent }), accent.color.accent != local.palette.basicAccent {
                    locals[i] = local.withAccentColor(accent.color)
                }
            }

            var clouds: [String: TelegramTheme] = [:]
            var sources: [(key: String, source: ThemeSource)] = []
            var localThemes: [String: Value] = [:]
            for local in locals {
                let key = local.palette.name
                sources.append((key, .local(local.palette, local.cloud)))
                if let cloud = local.cloud {
                    clouds[key] = cloud
                }
                localThemes[key] = .record([
                    "id": .string(key), "parent": .string(local.palette.parent.rawValue),
                    "creator": local.cloud.map { .bool($0.isCreator) } ?? .null,
                ])
            }
            for cloud in cloudThemes where cloud.settings == nil {
                let key = cloudKey(cloud)
                sources.append((key, .cloud(cloud)))
                clouds[key] = cloud
            }
            thumbnails.update(sources, presentation: presentation)

            func cloudRecord(_ cloud: TelegramTheme) -> Value {
                let key = cloudKey(cloud)
                return .record([
                    "id": .string(key), "title": .string(cloud.title), "creator": .bool(cloud.isCreator),
                    "hasSettings": cloud.settings == nil ? .null : .bool(true), "hasFile": .bool(cloud.file != nil),
                    "cached": cloud.settings == nil ? .bool(thumbnails.hasThumbnail(key)) : .null,
                ])
            }

            func cloudSettings(_ cloud: TelegramTheme) -> Value? {
                guard let settings = cloud.settings else { return nil }
                return .record([
                    "id": .string(cloudKey(cloud)), "title": .string(cloud.title),
                    "settings": .list(settings.map { setting in
                        let accent = setting.accent
                        return .record([
                            "base": .int(Int(setting.baseTheme.rawValue)),
                            "color": argb(accent.accent), "messages": .list((accent.messages ?? []).map(argb)),
                        ])
                    }),
                ])
            }

            var accentList: [AppearanceAccentColor] = []
            if currentTheme == nil || currentTheme?.settings != nil {
                accentList = colors.accentList.map { AppearanceAccentColor(accent: $0, cloudTheme: nil) }
                for cloudTheme in cloudThemes {
                    if let settings = cloudTheme.effectiveSettings(for: colors) {
                        accentList.append(AppearanceAccentColor(accent: settings.accent, cloudTheme: cloudTheme))
                    }
                }
            }
            if holder.accents != accentList {
                let accentData = DisposableSet()
                holder.accentData.set(accentData)
                holder.cachedAccents = [:]
                for accent in accentList {
                    guard let cloudTheme = accent.cloudTheme, let settings = cloudTheme.effectiveSettings(for: colors) else { continue }
                    let signal = themeAppearanceThumbAndData(context: context, bubbled: false, parent: settings.palette, source: .local(settings.palette, cloudTheme)) |> deliverOnMainQueue
                    accentData.add(signal.start(next: { result in
                        if case let .cloud(_, cached) = result.1 {
                            holder.cachedAccents[cloudTheme.id] = cached
                        }
                    }))
                }
            }
            holder.accents = accentList
            let current = theme.colors.accent
            for (i, accent) in accentList.enumerated() {
                if let cloud = accent.cloudTheme {
                    clouds["a\(i)"] = cloud
                }
            }
            holder.clouds = clouds
            let peerKey = holder.myPeer.map { PeerEquatable(peer: $0) }
            if holder.previewKey == nil || holder.previewKey!.0 != presentation || holder.previewKey!.1 != peerKey {
                holder.previewRevision += 1
                holder.previewKey = (presentation, peerKey)
                preview.update(presentation: presentation)
            }

            let nameColor = generateSettingsMenuPeerColorsLabelIcon(peer: holder.myPeer, context: context, isDark: colors.isDark)
            let nameColorKey = images.store(nameColor)

            var dock: [Value] = []
            #if BETA || STABLE || DEBUG
            let icons = snapshot.dockIcons.icons
            if !icons.isEmpty {
                var dockIcons: [String: TelegramApplicationIcons.Icon] = [:]
                for (i, icon) in icons.enumerated() {
                    let id = icon.file.fileName ?? "\(i)"
                    dockIcons[id] = icon
                    watchDock(id: id, icon: icon)
                    dock.append(.record([
                        "fileName": icon.file.fileName.map(Value.string) ?? .null,
                        "local": .bool(holder.dockLoading[id] == false),
                    ]))
                }
                holder.dockIcons = dockIcons
            }
            #endif

            return state(presentation, active: theme, fields: [
                "ready": .bool(true),
                "preview": .int(holder.previewRevision),
                "localThemes": .record(localThemes),
                "cloudThemes": .list(snapshot.cloudThemes.map(cloudRecord)),
                "cloudSettings": .list(snapshot.cloudThemes.compactMap(cloudSettings)),
                "presentationTheme": currentTheme.map(cloudRecord) ?? .null,
                "presentationSettings": currentTheme.flatMap(cloudSettings) ?? .null,
                "triedMonochrome": .bool(MonochromeThemeIntroStore.tried),
                "paletteName": .string(colors.name),
                "paletteAccents": .list(colors.accentList.map { accent in
                    .record(["color": argb(accent.accent), "messages": .list((accent.messages ?? []).map(argb)), "hsb": hsb(accent.accent)])
                }),
                "accentBubbles": .bool(theme.bubbled),
                "currentAccent": argb(current),
                "currentHSB": hsb(current),
                "ring": argb(theme.colors.background),
                "nameColor": .string(nameColorKey),
                "nameColorWidth": .int(Int(nameColor.backingSize.width)),
                "saturation": .double(settings.contentFilter.saturation),
                "tint": settings.contentFilter.tint.map { .int(Int($0)) } ?? .null,
                "families": .list(ThemeFontFamily.allCases.map { .string($0.rawValue) }),
                "fontFamily": .string(settings.fontFamily.rawValue),
                "systemBased": .bool(snapshot.autoNight.systemBased),
                "scheduled": .bool(snapshot.autoNight.schedule != nil),
                "dock": .list(dock),
                "dockSelection": snapshot.dock.iconSelected.map(Value.string) ?? .null,
                "premium": .bool(context.isPremium),
            ])
        }

        func initialRecord() -> Value {
            let presentation = theme
            return state(presentation, active: presentation, fields: ["ready": false, "nameColor": ""])
        }

        libraries.implementSource("appearance.state") { _, _, emit in
            emit(initialRecord())
            send = {
                guard let snapshot = holder.snapshot else { return }
                holder.building = true
                let value = record(snapshot)
                holder.building = false
                emit(value)
            }
            thumbnails.onLoad = { _ in send?() }
            let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            holder.peer.set((peer |> deliverOnMainQueue).start(next: { peer in
                holder.myPeer = peer?._asPeer() as? TelegramUser
                send?()
            }))
            holder.nameColors.set(combineLatest(queue: .mainQueue(), context.engine.accountData.observeAvailableColorOptions(scope: .profile), context.engine.accountData.observeAvailableColorOptions(scope: .replies)).start(next: { _ in
                send?()
            }))
            let cloudThemesSignal = AppActions.perform(.settingsCloudThemes, context) ?? .single(CloudThemesCachedData(themes: []))
            let signal = combineLatest(queue: .mainQueue(), themeUnmodifiedSettings(accountManager: accountManager), cloudThemesSignal, autoNightSettings(accountManager: accountManager), appearanceSignal, context.engine.resources.applicationIcons(), dockSettings(accountManager: accountManager))
            let disposable = signal.start(next: { settings, cloud, autoNight, appearance, icons, dock in
                if appearance.presentation.colors.parent.isMonochrome || (autoNight.theme.cloud == nil && autoNight.theme.local.isMonochrome) {
                    MonochromeThemeIntroStore.markTried()
                }
                holder.snapshot = Snapshot(settings: settings, cloudThemes: cloud.themes, autoNight: autoNight, appearance: appearance, dockIcons: icons, dock: dock)
                send?()
            })
            return {
                disposable.dispose()
                holder.peer.set(nil)
                holder.nameColors.set(nil)
                thumbnails.onLoad = nil
                send = nil
            }
        }

        libraries.implementAction("appearance.pickTheme") { args, call in
            guard let id = args.first?.text, let source = thumbnails.installSource(id) else { return }
            if case let .local(palette) = source, palette.parent.isMonochrome {
                MonochromeThemeIntroStore.markTried()
            }
            let origin = call.origin as? NSView
            let night = autoNightSettings(accountManager: accountManager) |> take(1) |> deliverOnMainQueue
            _ = night.start(next: { [weak origin] settings in
                if settings.systemBased || settings.schedule != nil {
                    guard let window = origin?.window as? Window else { return }
                    let data = ModalAlertData(title: L.darkMode.confirmNightModeHeader, info: L.darkMode.confirmNightModeText,
                                              ok: L.darkMode.confirmNightModeOK, mode: .confirm(text: L.alert.cancel, isThird: false))
                    _ = showDismissableModalAlert(for: window, data: data, layout: .init(horizontalInset: 0, usesFullHeaderInset: true), completion: { _ in
                        reportThemeMode(source, systemBased: settings.systemBased)
                        let disable = updateAutoNightSettingsInteractively(accountManager: accountManager) {
                            $0.withUpdatedSystemBased(false).withUpdatedSchedule(nil)
                        } |> deliverOnMainQueue
                        _ = disable.start(next: { apply(source) })
                    })
                } else {
                    reportThemeMode(source, systemBased: settings.systemBased)
                    apply(source)
                }
            })
        }

        libraries.implementAction("appearance.toggleDark") { args, call in
            if args.first?.isTruthy == true {
                applyDarkModeToggle(context: context, disableAutoNight: true)
            } else {
                requestDarkModeToggle(context: context) {
                    call.send("confirmDark", [])
                }
            }
        }

        libraries.implementAction("appearance.bubbles") { args, _ in
            let value = args.first?.isTruthy ?? false
            updateTheme { $0.withUpdatedBubbled(value) }
        }

        libraries.implementAction("appearance.fontSize") { args, _ in
            guard let size = args.first?.asDouble else { return }
            updateTheme { $0.withUpdatedFontSize(CGFloat(size)) }
        }

        libraries.implementAction("appearance.fontFamily") { args, _ in
            guard let family = args.first.flatMap({ ThemeFontFamily(rawValue: $0.text) }) else { return }
            updateTheme { $0.withUpdatedFontFamily(family) }
        }

        libraries.implementAction("appearance.monochrome") { args, _ in
            let filter: ContentFilter = (args.first?.isTruthy ?? false) ? .monochrome : .none
            updateTheme { $0.withUpdatedContentFilter(filter) }
        }

        libraries.implementAction("appearance.accent") { args, _ in
            guard let id = args.first?.text else { return }
            let updateColor: (AppearanceAccentColor) -> Void = { color in
                if let cloudTheme = color.cloudTheme {
                    apply(.cloud(cloudTheme, color.cachedTheme ?? holder.cachedAccents[cloudTheme.id]))
                } else {
                    updateTheme { $0.withUpdatedAccentColor(color.accent) }
                }
            }
            if id == "custom" {
                if let modal = CustomAccentColorModalController(context: context, updateColor: { accent in
                    updateColor(AppearanceAccentColor(accent: accent, cloudTheme: nil))
                }) {
                    showModal(with: modal, for: context.window)
                }
            } else if let index = Int(id.dropFirst()), index >= 0, index < holder.accents.count {
                updateColor(holder.accents[index])
            }
        }

        libraries.implementAction("appearance.chatBackground") { args, call in
            guard let modal = SettingsHooks.shared.makeChatWallpaperModal(context) else { return }
            let view = call.origin as? LoomView
            let id = args.first?.text ?? ""
            showModal(with: modal, for: context.window, morphSource: { [weak view] in
                view?.interactionView(id: id)
            })
        }

        libraries.implementAction("appearance.autoNight") { _, _ in
            LoomScreens.open("settings.autonight", context: context, presentation: .push)
        }

        libraries.implementAction("appearance.nameColor") { _, _ in
            guard let peer = context.myPeer else { return }
            if let controller = AppActions.perform(.settingsMakeSelectColorController, context, peer) ?? nil {
                context.bindings.rootNavigation().push(controller)
            }
        }

        libraries.implementAction("appearance.editTheme") { args, _ in
            guard let cloud = args.first.flatMap({ holder.clouds[$0.text] }) else { return }
            showEditThemeModalController(context: context, theme: cloud)
        }

        libraries.implementAction("appearance.shareTheme") { args, _ in
            guard let cloud = args.first.flatMap({ holder.clouds[$0.text] }) else { return }
            AppActions.perform(.settingsShareLink, context, context.meUrlPrefix + "addtheme/\(cloud.slug)")
        }

        libraries.implementAction("appearance.removeTheme") { args, _ in
            guard let cloudTheme = args.first.flatMap({ holder.clouds[$0.text] }) else { return }
            var signals: [Signal<Void, NoError>] = []
            if theme.cloudTheme?.id == cloudTheme.id {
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
            signals.append(deleteThemeInteractively(account: context.account, accountManager: accountManager, theme: cloudTheme))
            holder.update.set(combineLatest(signals).start())
        }

        libraries.implementAction("appearance.dockIcon") { args, _ in
            guard let icon = args.first.flatMap({ holder.dockIcons[$0.text] }) else { return }
            if icon.isPremium, !context.isPremium {
                AppActions.perform(.settingsShowPremiumBoarding, context, (.settings, false, context.window, nil))
                return
            }
            _ = updateDockSettings(accountManager: accountManager, { $0.withUpdatedIcon(icon.file.fileName) }).startStandalone()
        }

        libraries.implementAction("appearance.newTheme") { _, _ in
            LoomScreens.open("settings.newtheme", context: context, native: ["palette": theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)], presentation: .modal)
        }

        libraries.implementAction("appearance.exportTheme") { _, _ in
            exportPalette(palette: theme.colors.withUpdatedName(theme.cloudTheme?.title ?? theme.colors.name).withUpdatedWallpaper(theme.wallpaper.paletteWallpaper))
        }

        libraries.implementAction("appearance.shareCurrent") { _, _ in
            guard let cloudTheme = theme.cloudTheme else { return }
            AppActions.perform(.settingsShareLink, context, context.meUrlPrefix + "addtheme/\(cloudTheme.slug)")
        }

        libraries.implementAction("appearance.reset") { _, _ in
            _ = updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                var settings = settings
                if settings.defaultIsDark {
                    settings = settings.withUpdatedDefaultDark(DefaultTheme(local: TelegramBuiltinTheme.nightAccent, cloud: nil)).saveDefaultAccent(color: PaletteAccentColor(nightAccentPalette.accent))
                } else {
                    settings = settings.withUpdatedDefaultDay(DefaultTheme(local: TelegramBuiltinTheme.dayClassic, cloud: nil)).saveDefaultAccent(color: PaletteAccentColor(dayClassicPalette.accent))
                }
                return settings.installDefaultAccent().withUpdatedCloudTheme(nil).updateWallpaper({ _ -> ThemeWallpaper in
                    ThemeWallpaper(wallpaper: settings.palette.wallpaper.wallpaper, associated: nil)
                }).installDefaultWallpaper()
            }).start()
        }

        return (libraries, thumbnails, preview.media, preview.measure)
    }
}

final class AppearanceLoomImages: LoomImageSource {
    static let prefix = "appearance."
    private let context: any AccountContextProtocol
    private let fallback: LoomImageSource?
    private var stored: (String, CGImage)?
    private var storeRevision = 0
    private var dockPaths: [String: String] = [:]
    private var dockImages: [String: CGImage] = [:]

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    func store(_ image: CGImage) -> String {
        if let stored, stored.1 === image { return stored.0 }
        storeRevision += 1
        let name = "appearance.nameColor:\(storeRevision)"
        stored = (name, image)
        return name
    }

    func dockPath(_ id: String, _ path: String) {
        if dockPaths[id] != path {
            dockPaths[id] = path
            dockImages[id] = nil
        }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(AppearanceLoomImages.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix("appearance.dock:") || fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(AppearanceLoomImages.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update) }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(AppearanceLoomImages.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        if let stored, stored.0 == name {
            update(stored.1, false)
        } else if name.hasPrefix("appearance.dock:") {
            let id = String(name.dropFirst("appearance.dock:".count))
            if let image = dockImages[id] {
                update(image, false)
                return nil
            }
            guard let path = dockPaths[id] else {
                update(nil, false)
                return nil
            }
            var cancelled = false
            let disposable = (Signal<CGImage?, NoError> { subscriber in
                let data = MediaBoxContent.read(path: path)
                let pixels = Int(ceil(60 * max(scale, 1)))
                let image = data.flatMap { data -> CGImage? in
                    let identity = isolatedFileIdentity(URL(fileURLWithPath: path), count: data.count)
                    if let chunk = icnsRepresentation(data, pixels: pixels), let image = NSImage(isolatedData: chunk, sourceIdentity: identity.map { "\($0):\(pixels)" })?._cgImage {
                        return image
                    }
                    return createNSImage(fromIcnsData: data, identity: identity, withSize: NSMakeSize(60, 60))?._cgImage
                }
                subscriber.putNext(image)
                subscriber.putCompletion()
                return EmptyDisposable
            } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue).start(next: { [weak self] image in
                guard !cancelled else { return }
                if let image { self?.dockImages[id] = image }
                update(image, true)
            })
            return LoomImageRequest {
                cancelled = true
                disposable.dispose()
            }
        } else {
            update(nil, false)
        }
        return nil
    }
}

final class AppearancePreviewRows {
    private let context: any AccountContextProtocol
    private let sampleAuthor: Bool
    private let preview: AppearanceDrawnPreview?

    init(context: any AccountContextProtocol, sampleAuthor: Bool = false) {
        self.context = context
        self.sampleAuthor = sampleAuthor
        self.preview = SettingsHooks.shared.makeDrawnChatPreview(context, sampleAuthor)
    }

    func update(presentation: TelegramPresentationTheme) {
        let messages = Self.messages(context: context, sampleAuthor: sampleAuthor)
        preview?.update(messages: messages, bubbled: presentation.bubbled, presentation: presentation)
    }

    static func messages(context: any AccountContextProtocol, sampleAuthor: Bool) -> [Message] {
        let fromUser1 = TelegramUser(id: PeerId(1), accessHash: nil, firstName: sampleAuthor ? L.appearanceSettings.chatPreviewUserName1 : context.myPeer?.displayTitle ?? "", lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: sampleAuthor ? nil : context.myPeer?.nameColor, backgroundEmojiId: sampleAuthor ? nil : context.myPeer?.backgroundEmojiId, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let fromUser2 = TelegramUser(id: PeerId(2), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName2, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let peers = SimpleDictionary<PeerId, Peer>([fromUser2.id: fromUser2, fromUser1.id: fromUser1])
        let firstMessage = Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 18 + 60 * 60 * 18, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser1, text: L.appearanceSettings.chatPreview1, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let secondMessage = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 20 + 60 * 60 * 18, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser2, text: L.appearanceSettings.chatPreview2, attributes: [ReplyMessageAttribute(messageId: firstMessage.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], media: [], peers: peers, associatedMessages: SimpleDictionary([firstMessage.id: firstMessage]), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let thirdMessage = Message(stableId: 2, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 22 + 60 * 60 * 18, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser1, text: L.appearanceSettings.chatPreview3, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return [firstMessage, secondMessage, thirdMessage]
    }

    var media: LoomNativeControlFactory {
        return { [preview] element, _ in
            guard element.style.image.hasPrefix("appearance.preview:") else { return nil }
            return preview?.makeControl()
        }
    }

    var measure: LoomNativeControlMeasure {
        return { [preview] element, width in
            guard element.style.image.hasPrefix("appearance.preview:"), let preview else { return nil }
            return CGSize(width: width, height: preview.height(width: width))
        }
    }
}

private func icnsRepresentation(_ data: Data, pixels: Int) -> Data? {
    let sizes: [String: Int] = ["icp4": 16, "icp5": 32, "icp6": 64, "ic07": 128, "ic08": 256, "ic09": 512, "ic10": 1024, "ic11": 32, "ic12": 64, "ic13": 256, "ic14": 512]
    let bytes = [UInt8](data)
    func word(_ at: Int) -> Int { Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]) }
    guard bytes.count > 8, String(bytes: bytes[0 ..< 4], encoding: .ascii) == "icns" else { return nil }
    var best: (size: Int, range: Range<Int>)?
    var offset = 8
    while offset + 8 <= bytes.count {
        let length = word(offset + 4)
        guard length >= 8, offset + length <= bytes.count else { break }
        if let type = String(bytes: bytes[offset ..< offset + 4], encoding: .ascii), let size = sizes[type], size >= pixels, best.map({ size < $0.size }) ?? true {
            best = (size, offset + 8 ..< offset + length)
        }
        offset += length
    }
    return best.map { data.subdata(in: $0.range) }
}

private func createNSImage(fromIcnsData data: Data?, identity: String? = nil, withSize size: NSSize) -> NSImage? {
    guard let data, let iconFile = NSImage(isolatedData: data, sourceIdentity: identity),
          let representation = iconFile.bestRepresentation(for: NSRect(origin: .zero, size: size), context: nil, hints: nil) else { return nil }
    let image = NSImage(size: size)
    image.addRepresentation(representation)
    return image
}
