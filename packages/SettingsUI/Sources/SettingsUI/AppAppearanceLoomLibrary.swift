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
import ChatHistoryModel
import WallpaperUI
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

    static let defaultIconName = "Default.icns"
}

public enum AppAppearanceLoomLibrary {
    static let fontSizes: [Int32] = [11, 12, 13, 14, 15, 16, 17, 18]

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
        var monochromeFirst: Bool?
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

    static func hex(_ color: NSColor) -> String {
        let argb = color.argb
        return String(format: "#%06x%02x", argb & 0xffffff, (argb >> 24) & 0xff)
    }

    static func fontTitle(_ family: ThemeFontFamily) -> String {
        switch family {
        case .system:
            return L.appearance.settingsFontSystem
        case .rounded:
            return L.appearance.settingsFontRounded
        case .serif:
            return L.appearance.settingsFontSerif
        case .monospaced:
            return L.appearance.settingsFontMonospaced
        case .helveticaNeue:
            return "Helvetica Neue"
        case .avenirNext:
            return "Avenir Next"
        }
    }

    static func accentInner(_ color: PaletteAccentColor, bubbled: Bool) -> [Value] {
        guard bubbled, let messages = color.messages, let first = messages.first else { return [] }
        let colors = messages.count > 1 ? messages : [first, first]
        return colors.map { .string(hex($0)) }
    }

    private static func previewBorder(_ presentation: TelegramPresentationTheme) -> Bool {
        switch presentation.backgroundMode {
        case .background, .tiled, .gradient:
            return !presentation.bubbled
        case .plain:
            return true
        case let .color(color):
            return color == presentation.colors.background
        }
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
            let first: Bool
            if let value = holder.monochromeFirst {
                first = value
            } else {
                first = MonochromeThemeIntro.isPending(tried: MonochromeThemeIntroStore.tried, currentIsMonochrome: colors.parent.isMonochrome)
                holder.monochromeFirst = first
            }

            let showsAccents = presentation.cloudTheme == nil || presentation.cloudTheme?.settings != nil
            var accentList = showsAccents ? colors.accentList.map { AppearanceAccentColor(accent: $0, cloudTheme: nil) } : []
            var cloudThemes = Array(snapshot.cloudThemes.reversed())
            if let cloud = presentation.cloudTheme, !cloudThemes.contains(where: { $0.id == cloud.id }) {
                cloudThemes.append(cloud)
            }
            if showsAccents {
                for cloudTheme in cloudThemes {
                    if let settings = cloudTheme.effectiveSettings(for: colors) {
                        accentList.append(AppearanceAccentColor(accent: settings.accent, cloudTheme: cloudTheme))
                    }
                }
            }
            cloudThemes.removeAll(where: { $0.settings != nil })

            let selected: ThemeSource
            if let cloud = presentation.cloudTheme {
                if cloud.settings != nil {
                    selected = .local(colors, cloud)
                } else {
                    selected = .cloud(cloud)
                }
            } else {
                selected = .local(colors, nil)
            }
            let settings = snapshot.settings
            let dayClassicCloud = settings.associated.first(where: { $0.local == dayClassicPalette.parent })?.cloud?.cloud
            let dayCloud = settings.associated.first(where: { $0.local == whitePalette.parent })?.cloud?.cloud
            let nightAccentCloud = settings.associated.first(where: { $0.local == nightAccentPalette.parent })?.cloud?.cloud
            var locals: [LocalPaletteWithReference] = [LocalPaletteWithReference(palette: dayClassicPalette, cloud: dayClassicCloud),
                                                       LocalPaletteWithReference(palette: whitePalette, cloud: dayCloud),
                                                       LocalPaletteWithReference(palette: nightAccentPalette, cloud: nightAccentCloud),
                                                       LocalPaletteWithReference(palette: systemPalette, cloud: nil),
                                                       LocalPaletteWithReference(palette: colors.isDark ? monochromeDarkPalette : monochromePalette, cloud: nil)]
            locals = MonochromeThemeIntro.ordered(locals, pending: first, isMonochrome: { $0.palette.parent.isMonochrome })
            let monochromeBadge = MonochromeThemeIntro.isPending(tried: MonochromeThemeIntroStore.tried, currentIsMonochrome: colors.parent.isMonochrome)
            let newPaletteName = monochromeBadge ? locals.first(where: { $0.palette.parent.isMonochrome })?.palette.name : nil
            for (i, local) in locals.enumerated() {
                if let accent = settings.accents.first(where: { $0.name == local.palette.parent }), accent.color.accent != local.palette.basicAccent {
                    locals[i] = local.withAccentColor(accent.color)
                }
            }

            var clouds: [String: TelegramTheme] = [:]
            var sources: [(key: String, source: ThemeSource)] = []
            var themeInfo: [String: Value] = [:]
            var themes: [Value] = []
            var selectedId = ""
            for local in locals {
                let key = local.palette.name
                sources.append((key, .local(local.palette, local.cloud)))
                if case let .local(current, _) = selected, current.parent == local.palette.parent, selectedId.isEmpty {
                    selectedId = key
                }
                if let cloud = local.cloud {
                    clouds[key] = cloud
                    themeInfo[key] = .record(["creator": .bool(cloud.isCreator)])
                }
                themes.append(.record(["id": .string(key), "title": .string(localizedString("AppearanceSettings.ColorTheme.\(local.palette.name)")), "image": .string(LoomThemeThumbnails.name(key)), "isNew": .bool(local.palette.name == newPaletteName)]))
            }
            for cloud in cloudThemes {
                let key = cloudKey(cloud)
                sources.append((key, .cloud(cloud)))
                if case let .cloud(current) = selected, current.id == cloud.id, selectedId.isEmpty {
                    selectedId = key
                }
                clouds[key] = cloud
                themeInfo[key] = .record(["creator": .bool(cloud.isCreator)])
            }
            thumbnails.update(sources, presentation: presentation)
            for cloud in cloudThemes {
                let key = cloudKey(cloud)
                themes.append(.record(["id": .string(key), "title": .string(cloud.title), "image": .string(LoomThemeThumbnails.name(key)), "loading": .bool(!thumbnails.hasThumbnail(key)), "platform": .bool(cloud.file == nil)]))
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
            let currentCloud = theme.cloudTheme?.id
            var accents: [Value] = []
            for (i, accent) in accentList.enumerated() {
                let id = "a\(i)"
                if let cloud = accent.cloudTheme {
                    clouds[id] = cloud
                }
                accents.append(.record([
                    "id": .string(id),
                    "color": .string(hex(accent.accent.accent)),
                    "inner": .list(accentInner(accent.accent, bubbled: theme.bubbled)),
                    "selected": .bool(accent.accent.accent == current && accent.cloudTheme?.id == currentCloud),
                    "cloud": .bool(accent.cloudTheme != nil),
                    "label": .string(accent.cloudTheme?.title ?? "\(L.voiceOver.commonColor), \(localizedString(accent.accent.accent.accessibilityHueKey))"),
                ]))
            }
            holder.clouds = clouds
            let showsCurrent = !accentList.contains(where: { $0.accent.accent == current && $0.cloudTheme?.id == currentCloud })

            let peerKey = holder.myPeer.map { PeerEquatable(peer: $0) }
            if holder.previewKey == nil || holder.previewKey!.0 != presentation || holder.previewKey!.1 != peerKey {
                holder.previewRevision += 1
                holder.previewKey = (presentation, peerKey)
                preview.update(presentation: presentation)
            }

            let nameColor = generateSettingsMenuPeerColorsLabelIcon(peer: holder.myPeer, context: context, isDark: colors.isDark)
            let nameColorKey = images.store(nameColor)

            var dock: [Value] = []
            var dockHeight = 0
            #if BETA || STABLE || DEBUG
            let icons = snapshot.dockIcons.icons
            if !icons.isEmpty {
                var dockIcons: [String: TelegramApplicationIcons.Icon] = [:]
                for (i, icon) in icons.enumerated() {
                    let id = icon.file.fileName ?? "\(i)"
                    dockIcons[id] = icon
                    watchDock(id: id, icon: icon)
                    let selected = snapshot.dock.iconSelected == icon.file.fileName || (icon.file.fileName == TelegramApplicationIcons.Icon.defaultIconName && snapshot.dock.iconSelected == nil)
                    let locked = !context.isPremium && icon.isPremium
                    let loading = holder.dockLoading[id] ?? true
                    let name = (icon.file.fileName ?? "").components(separatedBy: ".").first?.replacingOccurrences(of: "_", with: " ") ?? ""
                    dock.append(.record([
                        "id": .string(id),
                        "image": .string(loading ? "" : images.dockName(id)),
                        "selected": .bool(selected && !locked),
                        "locked": .bool(locked),
                        "loading": .bool(loading),
                        "label": .string(name.isEmpty ? L.appearanceSettings.dockIcon : name),
                        "x": .int(20 + (i % 4) * 60),
                        "y": .int(20 + (i / 4) * 70),
                    ]))
                }
                holder.dockIcons = dockIcons
                dockHeight = 20 + Int(ceil(CGFloat(icons.count) / 4)) * 70 + 30 + 20
            }
            #endif

            let autoNight = snapshot.autoNight
            let fonts: [Value] = ThemeFontFamily.allCases.map { family in
                var item: [String: Value] = ["title": .string(fontTitle(family)), "id": .string(family.rawValue)]
                if family == settings.fontFamily {
                    item["icon"] = .string("menu_check_selected")
                }
                return .record(item)
            }

            return .record([
                "ready": .bool(true),
                "preview": .string("\(holder.previewRevision)"),
                "bubbled": .bool(presentation.bubbled),
                "backdrop": .string(hex(colors.chatBackground)),
                "previewBorder": .bool(previewBorder(presentation)),
                "themes": .list(themes),
                "selectedTheme": .string(selectedId),
                "themeInfo": .record(themeInfo),
                "accents": .list(accents),
                "currentAccent": .bool(showsCurrent),
                "currentAccentLabel": .string("\(L.voiceOver.commonColor), \(localizedString(current.accessibilityHueKey))"),
                "ring": .string(hex(theme.colors.background)),
                "dark": .bool(presentation.dark),
                "nameColor": .string(nameColorKey),
                "nameColorWidth": .int(Int(nameColor.backingSize.width)),
                "monochrome": .bool(colors.parent.isMonochrome),
                "monochromeContent": .bool(settings.contentFilter == .monochrome),
                "sizes": .list(fontSizes.map { .int(Int($0)) }),
                "sizeIndex": .int(fontSizes.firstIndex(of: Int32(presentation.fontSize)) ?? 0),
                "fonts": .list(fonts),
                "font": .string(fontTitle(settings.fontFamily)),
                "autoNight": .string(autoNight.systemBased ? "system" : autoNight.schedule != nil ? "scheduled" : "disabled"),
                "autoNightActive": .bool(autoNight.systemBased || autoNight.schedule != nil),
                "dock": .list(dock),
                "dockHeight": .int(dockHeight),
                "isSystem": .bool(theme.colors.parent == .system),
                "hasCloud": .bool(theme.cloudTheme != nil),
                "canReset": .bool(theme.cloudTheme != nil || theme.colors.accent != theme.colors.basicAccent),
            ])
        }

        func initialRecord() -> Value {
            let presentation = theme
            let colors = presentation.colors
            return .record([
                "ready": .bool(false),
                "preview": .string(""),
                "bubbled": .bool(presentation.bubbled),
                "backdrop": .string(hex(colors.chatBackground)),
                "previewBorder": .bool(previewBorder(presentation)),
                "themes": .list([]),
                "selectedTheme": .string(""),
                "themeInfo": .record([:]),
                "accents": .list([]),
                "currentAccent": .bool(false),
                "currentAccentLabel": .string(""),
                "ring": .string(""),
                "dark": .bool(presentation.dark),
                "nameColor": .string(""),
                "nameColorWidth": .int(0),
                "monochrome": .bool(colors.parent.isMonochrome),
                "monochromeContent": .bool(false),
                "sizes": .list(fontSizes.map { .int(Int($0)) }),
                "sizeIndex": .int(fontSizes.firstIndex(of: Int32(presentation.fontSize)) ?? 2),
                "fonts": .list([]),
                "font": .string(""),
                "autoNight": .string("disabled"),
                "autoNightActive": .bool(false),
                "dock": .list([]),
                "dockHeight": .int(0),
                "isSystem": .bool(colors.parent == .system),
                "hasCloud": .bool(presentation.cloudTheme != nil),
                "canReset": .bool(presentation.cloudTheme != nil || colors.accent != colors.basicAccent),
            ])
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
            holder.peer.set((getPeerView(peerId: context.peerId, postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { peer in
                holder.myPeer = peer as? TelegramUser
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
            guard let modal = ChatWallpaperModalController(context) else { return }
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

    func dockName(_ id: String) -> String {
        "appearance.dock:\(id)"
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
        let entries = Self.entries(context: context, bubbled: presentation.bubbled, sampleAuthor: sampleAuthor)
        preview?.update(entries: entries, presentation: presentation)
    }

    static func entries(context: any AccountContextProtocol, bubbled: Bool, sampleAuthor: Bool) -> [ChatHistoryEntry] {
        let fromUser1 = TelegramUser(id: PeerId(1), accessHash: nil, firstName: sampleAuthor ? L.appearanceSettings.chatPreviewUserName1 : context.myPeer?.displayTitle ?? "", lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: sampleAuthor ? nil : context.myPeer?.nameColor, backgroundEmojiId: sampleAuthor ? nil : context.myPeer?.backgroundEmojiId, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let fromUser2 = TelegramUser(id: PeerId(2), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName2, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let peers = SimpleDictionary<PeerId, Peer>([fromUser2.id: fromUser2, fromUser1.id: fromUser1])
        let firstMessage = Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 18 + 60 * 60 * 18, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser1, text: L.appearanceSettings.chatPreview1, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let secondMessage = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 20 + 60 * 60 * 18, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser2, text: L.appearanceSettings.chatPreview2, attributes: [ReplyMessageAttribute(messageId: firstMessage.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], media: [], peers: peers, associatedMessages: SimpleDictionary([firstMessage.id: firstMessage]), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let thirdMessage = Message(stableId: 2, stableVersion: 0, id: MessageId(peerId: fromUser1.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 60 * 22 + 60 * 60 * 18, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser1, text: L.appearanceSettings.chatPreview3, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return [firstMessage, secondMessage, thirdMessage].map { message in
            .MessageEntry(message, MessageIndex(message), true, bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
        }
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
