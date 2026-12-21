import TelegramCore
import Postbox
import SwiftSignalKit
import ThemeSettings
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import TelegramMedia
import LoomCore
import LoomUI
import LoomTelegram
import LoomTelegramAPI

public final class AppearanceAssets {
    private var visibleDockIcons: Set<String>?

    private var defaults: [String: InstallThemeSource] = [:]

    func configuration(section: String? = nil) -> LoomScreenConfiguration {
        if section == "defaults" {
            thumbnails.thumbSource = .widget
            return LoomScreenConfiguration(images: thumbnails, configure: { [self] controller in
                _ = (controller as? LoomScreenController)?.hostObject("theme.assets") { self }
            })
        }
        if section == "dock" {
            visibleDockIcons = []
            return LoomScreenConfiguration(images: thumbnails, configure: { [self] controller in
                guard let screen = controller as? LoomScreenController else { return }
                _ = screen.hostObject("theme.assets") { self }
                screen.onPublish = { [weak self] value in
                    guard let self, let names = value.asList else { return }
                    self.visibleDockIcons = Set(names.map(\.text))
                    self.send?()
                }
            })
        }
        let libraries = settingsConfirmations(context.window)
        if theme.colors.parent.isMonochrome { MonochromeThemeIntroStore.markTried() }
        return LoomScreenConfiguration(libraries: libraries, media: preview.media, mediaMeasure: preview.measure, images: thumbnails, configure: { [self] controller in
            guard let screen = controller as? LoomScreenController else { return }
            _ = screen.hostObject("theme.assets") { self }
            screen.onPublish = { [weak self, weak screen] value in
                if let requests = value.asList { self?.prepareAccents(requests) }
                if value == "theme_wallpaper" { self?.openChatBackground(value.text, view: screen?.loomView) }
            }
        })
    }

    public static func observe(_ call: LoomCall, data: Signal<(ThemePaletteSettings, AutoNightThemePreferences, TelegramApplicationIcons, DockSettings), NoError>, emit: @escaping (Value) -> Void) -> () -> Void {
        let assets: AppearanceAssets? = call.ownerScreen?.hostObject("theme.assets")
        return assets?.subscribe(data, emit: emit) ?? {}
    }

    public static func perform(_ call: LoomCall, command: LoomThemeCommand) {
        guard let assets: AppearanceAssets = call.ownerScreen?.hostObject("theme.assets") else { return call.reply() }
        switch command {
        case let .pick(id, confirmed): assets.pickTheme(id, confirmed: confirmed, call: call)
        case let .accent(id): assets.selectAccent(id, call: call)
        case let .edit(id):
            guard let cloud = assets.clouds[id] else { return call.reply() }
            openEditTheme(context: assets.context, theme: cloud, call: call)
        case let .remove(id):
            if let cloud = assets.clouds[id] { assets.removeTheme(cloud) }
        case let .dark(confirmed): assets.toggleDark(confirmed, call: call)
        case let .dockIcon(id): assets.selectDockIcon(id)
        case .reset: assets.resetTheme()
        }
    }

    private static func argb(_ value: UInt32) -> Value { .int(Int(value)) }

    private static func background(_ presentation: TelegramPresentationTheme) -> Value {
        switch presentation.backgroundMode {
        case .background: return .record(["kind": "background"])
        case .tiled: return .record(["kind": "tiled"])
        case .gradient: return .record(["kind": "gradient"])
        case .plain: return .record(["kind": "plain"])
        case let .color(color): return .record(["kind": "color", "color": argb(color.argb), "palette": argb(presentation.colors.background.argb)])
        }
    }

    private static func state(_ presentation: TelegramPresentationTheme, active: TelegramPresentationTheme, fields: [String: Value]) -> Value {
        var fields = fields
        let colors = presentation.colors
        fields["bubbled"] = .bool(presentation.bubbled)
        fields["backdrop"] = argb(colors.chatBackground.argb)
        fields["background"] = background(presentation)
        fields["dark"] = .bool(presentation.dark)
        fields["parent"] = .string(colors.parent.rawValue)
        fields["fontSize"] = .double(Double(presentation.fontSize))
        fields["activeParent"] = .string(active.colors.parent.rawValue)
        fields["activeCloud"] = active.cloudTheme.map { .string(LoomThemeThumbnails.cloudKey($0)) } ?? .null
        fields["customAccent"] = .bool(active.colors.accent != active.colors.basicAccent)
        fields["skins"] = .bool(TelegramSkins.isAvailable)
        return .record(fields)
    }

    private struct CloudAccent: Equatable {
        let theme: TelegramTheme
        let settings: TelegramThemeSettings
    }

    private struct Snapshot {
        let settings: ThemePaletteSettings
        let cloudThemes: [TelegramTheme]
        let autoNight: AutoNightThemePreferences
        let appearance: Appearance
        let dockIcons: TelegramApplicationIcons
        let dock: DockSettings
    }

    private let context: any AccountContextProtocol
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    let dock: LoomDockIcons
    let thumbnails: LoomThemeThumbnails
    let preview: AppearancePreviewRows

    private let update = MetaDisposable()
    private let applyCloud = MetaDisposable()
    private let peer = MetaDisposable()
    private let nameColors = MetaDisposable()
    private let accentData = MetaDisposable()
    private var snapshot: Snapshot?
    private var myPeer: TelegramUser?
    private var preparedAccents: [CloudAccent] = []
    private var accentRevision = 0
    private var cachedAccents: [Int64: InstallCloudThemeCachedData] = [:]
    private var clouds: [String: TelegramTheme] = [:]
    private var dockIcons: [String: TelegramApplicationIcons.Icon] = [:]
    private var building = false
    private var previewRevision = 0
    private var previewKey: (TelegramPresentationTheme, PeerEquatable?)?
    private var send: (() -> Void)?

    init(context: any AccountContextProtocol) {
        self.context = context
        self.accountManager = context.sharedContext.accountManager
        let dock = LoomDockIcons()
        let fallback = (context as? LoomUIContextProviding)?.loomImages
        self.dock = dock
        self.thumbnails = LoomThemeThumbnails(context: context, presentation: theme, fallback: LoomChainedImageSource(.prefix("appearance."), fallback: fallback, fallbackOptions: .always, forwardsInlineMedia: false, localTransforms: { name in
            name.hasPrefix(LoomDockIcons.prefix) || fallback?.appliesTransforms(name) == true
        }) { name, _, scale, _, update in dock.load(name, scale: scale, update: update) })
        self.preview = AppearancePreviewRows(context: context)
    }

    deinit { [update, applyCloud, peer, nameColors, accentData].forEach { $0.dispose() } }

    func updateTheme(_ f: @escaping (ThemePaletteSettings) -> ThemePaletteSettings) {
        update.set(updateThemeInteractivetly(accountManager: accountManager, f: f).start())
    }

    func apply(_ source: InstallThemeSource, call: LoomCall) {
        switch source {
        case let .local(palette):
            let skins = TelegramSkins.shared
            if let id = skins.selected?.manifest.id, skins.variants.contains(where: { $0 === palette }) {
                updateTheme { $0.applyingSkin(id, dark: palette.isDark) }
            } else {
                updateTheme { $0.selectingLocalPalette(palette) }
            }
            call.reply()
        case let .cloud(cloud, cached):
            if let cached {
                update.set(updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                    let associated = AssociatedWallpaper(cloud: cached.cloudWallpaper, wallpaper: cached.wallpaper)
                    return settings.selectingCloudTheme(cloud, palette: cached.palette, wallpaper: associated)
                        .updateWallpaper { _ in ThemeWallpaper(wallpaper: cached.wallpaper, associated: associated) }
                        .saveDefaultWallpaper().withSavedAssociatedTheme()
                }).start(completed: { [weak self] in
                    guard let self else { return }
                    self.applyCloud.set((AppActions.perform(.settingsDownloadAndApplyCloudTheme, self.context, (cloud, cached.palette, true)) ?? .complete()).start())
                }))
                call.reply()
            } else if cloud.file != nil {
                call.complete(AppActions.perform(.settingsDownloadAndApplyCloudTheme, context, (cloud, nil, true)) ?? .complete())
            } else {
                openEditTheme(context: context, theme: cloud, call: call)
            }
        }
    }

    private func reportThemeMode(_ source: InstallThemeSource, systemBased: Bool) {
        let targetIsDark: Bool? = switch source {
        case let .local(palette): palette.isDark
        case let .cloud(_, cached): cached?.palette.isDark
        }
        if let targetIsDark, systemBased || targetIsDark != theme.colors.isDark {
            sendThemeModeChange(dark: targetIsDark)
        }
    }

    func pickTheme(_ id: String, confirmed: Bool, call: LoomCall) {
        if let source = defaults[id] { return apply(source, call: call) }
        guard let source = TelegramSkins.shared.variants.first(where: { $0.name == id }).map(InstallThemeSource.local) ?? thumbnails.installSource(id) else { return call.reply() }
        if case let .local(palette) = source, palette.parent.isMonochrome {
            MonochromeThemeIntroStore.markTried()
        }
        let night = autoNightSettings(accountManager: accountManager) |> take(1) |> deliverOnMainQueue
        _ = night.start(next: { [weak self] settings in
            guard let self else { return }
            let autoNight = settings.systemBased || settings.schedule != nil
            if autoNight && !confirmed { return call.reply(.string("confirm")) }
            self.reportThemeMode(source, systemBased: settings.systemBased)
            if autoNight {
                let disable = updateAutoNightSettingsInteractively(accountManager: self.accountManager) {
                    $0.withUpdatedSystemBased(false).withUpdatedSchedule(nil)
                } |> deliverOnMainQueue
                _ = disable.start(next: { self.apply(source, call: call) })
            } else {
                self.apply(source, call: call)
            }
        })
    }

    func toggleDark(_ confirmed: Bool, call: LoomCall) {
        if confirmed {
            applyDarkModeToggle(context: context, disableAutoNight: true)
        } else {
            requestDarkModeToggle(context: context) { call.send("confirmDark", []) }
        }
    }

    func prepareAccents(_ requests: [Value]) {
        let sources: [CloudAccent] = requests.compactMap { request in
            guard case let .record(fields) = request, let id = fields["id"]?.asString,
                  let cloud = clouds[id], let settings = cloud.settings,
                  let index = fields["index"]?.asInt, settings.indices.contains(index) else { return nil }
            return CloudAccent(theme: cloud, settings: settings[index])
        }
        guard sources != preparedAccents else { return }
        preparedAccents = sources
        let disposables = DisposableSet()
        accentData.set(disposables)
        cachedAccents = [:]
        for source in sources {
            let palette = source.settings.palette
            let signal = themeInstallation(context: context, parent: palette, source: .local(palette, source.theme))
                |> deliverOnMainQueue
            disposables.add(signal.start(next: { [weak self] result in
                if case let .cloud(_, cached) = result.1 { self?.cachedAccents[source.theme.id] = cached }
            }))
        }
    }

    func selectAccent(_ id: String, call: LoomCall) {
        if id == "custom" {
            let update: (PaletteAccentColor) -> Void = { [weak self] accent in self?.updateTheme { $0.withUpdatedAccentColor(accent) } }
            LoomScreens.present("settings.accent_color", context: context, native: ["update": update])
            return call.reply()
        }
        if let cloud = clouds[id], cloud.settings != nil {
            apply(.cloud(cloud, cachedAccents[cloud.id]), call: call)
            return
        }
        guard let colors = snapshot?.appearance.presentation.colors.accentList, id.hasPrefix("local:"),
              let index = Int(id.dropFirst("local:".count)), colors.indices.contains(index) else { return call.reply() }
        updateTheme { $0.withUpdatedAccentColor(colors[index]) }
        call.reply()
    }

    func openChatBackground(_ id: String, view: LoomView?) {
        guard let modal = LoomScreens.modal("wallpaper.picker", context: context) else { return }
        LoomScreens.present(modal, for: context.window, source: view.map { .element(id, in: $0) } ?? .automatic)
    }

    func removeTheme(_ cloudTheme: TelegramTheme) {
        update.set(SettingsAgentAppearance.removeCloudTheme(context: context, cloud: cloudTheme).start())
    }

    func selectDockIcon(_ id: String) {
        guard let icon = dockIcons[id] else { return }
        _ = updateDockSettings(accountManager: accountManager, { $0.withUpdatedIcon(icon.file.fileName) }).startStandalone()
    }

    func resetTheme() {
        _ = updateThemeInteractivetly(accountManager: accountManager, f: { settings in
            let isDark = settings.defaultIsDark
            let builtin: TelegramBuiltinTheme = isDark ? .nightAccent : .dayClassic
            let accent = isDark ? nightAccentPalette.accent : dayClassicPalette.accent
            return settings.updatingDefaultTheme(DefaultTheme(local: builtin, cloud: nil), isDark: isDark)
                .saveDefaultAccent(color: PaletteAccentColor(accent))
                .installDefaultAccent().withUpdatedCloudTheme(nil)
                .updateWallpaper { _ in ThemeWallpaper(wallpaper: settings.palette.wallpaper.wallpaper, associated: nil) }
                .installDefaultWallpaper()
        }).start()
    }

    private static func defaultSource(_ settings: ThemePaletteSettings, dark: Bool) -> InstallThemeSource {
        let defaults = settings.withUpdatedToDefault(dark: dark)
        let source = dark ? defaults.defaultDark : defaults.defaultDay
        let palette = source.local.palette
        guard let cloud = source.cloud?.cloud else { return .local(palette) }
        return .cloud(cloud, .init(palette: palette, wallpaper: defaults.wallpaper.paletteWallpaper.wallpaper, cloudWallpaper: defaults.wallpaper.associated?.cloud))
    }

    private func dockRecords(_ icons: TelegramApplicationIcons) -> [Value] {
        dockIcons.removeAll(keepingCapacity: true)
        return icons.icons.enumerated().map { i, icon in
            let id = LoomDockIcons.id(icon, index: i)
            dockIcons[id] = icon
            if visibleDockIcons?.contains(id) ?? true {
                context.engine.watchDockIcon(icon, id: id, in: dock)
            }
            return ["fileName": icon.file.fileName.map(Value.string) ?? .null, "local": .bool(dock.isLocal(id))]
        }
    }

    private func subscribe(_ data: Signal<(ThemePaletteSettings, AutoNightThemePreferences, TelegramApplicationIcons, DockSettings), NoError>, emit: @escaping (Value) -> Void) -> () -> Void {
        if thumbnails.thumbSource == .widget {
            let signal = combineLatest(queue: .mainQueue(), data, appearanceSignal)
            let disposable = signal.start(next: { [weak self] preferences, appearance in
                guard let self else { return }
                let (settings, night, _, _) = preferences
                let presentation = appearance.presentation
                self.defaults = ["light": Self.defaultSource(settings, dark: false), "dark": Self.defaultSource(settings, dark: true)]
                let source: ThemeSource
                switch self.defaults[presentation.colors.isDark ? "dark" : "light"] {
                case let .local(palette): source = .local(palette, nil)
                case let .cloud(cloud, _): source = .cloud(cloud)
                case nil: return
                }
                self.thumbnails.update([("current", source)], presentation: presentation)
                self.thumbnails.onLoad = { [weak self] _ in
                    let palette = self?.thumbnails.installSource("current")?.thumbnailPalette
                    emit(["systemBased": .bool(night.systemBased), "isDark": .bool(presentation.colors.isDark), "bubbled": .bool(presentation.bubbled),
                          "previewPalette": palette.map(themeThumbnailPalette) ?? .null, "monochrome": .bool(presentation.colors.parent.isMonochrome)])
                }
                self.thumbnails.onLoad?("current")
            })
            return { [weak self] in
                disposable.dispose()
                self?.thumbnails.onLoad = nil
            }
        }
        if visibleDockIcons == nil { emit(Self.state(theme, active: theme, fields: ["ready": false, "nameColors": .null])) }
        send = { [weak self] in
            guard let self, let snapshot = self.snapshot else { return }
            self.building = true
            let value = self.record(snapshot)
            self.building = false
            emit(value)
        }
        thumbnails.onLoad = { [weak self] _ in self?.send?() }
        dock.onChange = { [weak self] in
            guard let self, !self.building else { return }
            self.send?()
        }
        if visibleDockIcons != nil {
            let disposable = (data |> deliverOnMainQueue).start(next: { [weak self] _, _, icons, settings in
                guard let self else { return }
                self.send = { [weak self] in
                    guard let self else { return }
                    self.building = true
                    let records = self.dockRecords(icons)
                    self.building = false
                    emit(["ready": true, "dock": .list(records), "dockSelection": settings.iconSelected.map(Value.string) ?? .null, "premium": .bool(self.context.isPremium)])
                }
                self.send?()
            })
            return { [weak self] in
                disposable.dispose()
                self?.dock.onChange = nil
                self?.dock.stopWatching()
                self?.send = nil
            }
        }
        let peerSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
        peer.set((peerSignal |> deliverOnMainQueue).start(next: { [weak self] peer in
            self?.myPeer = peer?._asPeer() as? TelegramUser
            self?.send?()
        }))
        nameColors.set(combineLatest(queue: .mainQueue(), context.engine.accountData.observeAvailableColorOptions(scope: .profile), context.engine.accountData.observeAvailableColorOptions(scope: .replies)).start(next: { [weak self] _ in
            self?.send?()
        }))
        let cloudThemesSignal = AppActions.perform(.settingsCloudThemes, context) ?? .single(CloudThemesCachedData(themes: []))
        let signal = combineLatest(queue: .mainQueue(), data, cloudThemesSignal, appearanceSignal)
        let disposable = signal.start(next: { [weak self] preferences, cloud, appearance in
            let (settings, autoNight, icons, dock) = preferences
            guard let self else { return }
            if appearance.presentation.colors.parent.isMonochrome || (autoNight.theme.cloud == nil && autoNight.theme.local.isMonochrome) {
                MonochromeThemeIntroStore.markTried()
            }
            self.snapshot = Snapshot(settings: settings, cloudThemes: cloud.themes, autoNight: autoNight, appearance: appearance, dockIcons: icons, dock: dock)
            self.accentRevision &+= 1
            self.send?()
        })
        return { [weak self] in
            disposable.dispose()
            self?.peer.set(nil)
            self?.nameColors.set(nil)
            self?.thumbnails.onLoad = nil
            self?.dock.onChange = nil
            self?.send = nil
        }
    }

    private func record(_ snapshot: Snapshot) -> Value {
        let presentation = snapshot.appearance.presentation
        let colors = presentation.colors
        let settings = snapshot.settings
        let currentTheme = presentation.cloudTheme
        var cloudThemes = snapshot.cloudThemes
        if let currentTheme, !snapshot.cloudThemes.contains(where: { $0.id == currentTheme.id }) {
            cloudThemes.append(currentTheme)
        }

        let basePalettes: [(ColorPalette, Bool)] = [
            (dayClassicPalette, true), (whitePalette, true), (nightAccentPalette, true),
            (systemPalette, false), (monochromePalette, false), (monochromeDarkPalette, false),
        ]
        var clouds: [String: TelegramTheme] = [:]
        var sources: [(key: String, source: ThemeSource)] = []
        var localThemes: [String: Value] = [:]
        for (palette, supportsCloud) in basePalettes {
            let cloud = supportsCloud ? settings.associated.first(where: { $0.local == palette.parent })?.cloud?.cloud : nil
            var local = palette
            if let accent = settings.accents.first(where: { $0.name == palette.parent }), accent.color.accent != palette.basicAccent {
                local = local.withAccentColor(accent.color)
            }
            let key = local.name
            sources.append((key, .local(local, cloud)))
            if let cloud { clouds[key] = cloud }
            localThemes[key] = .record(["id": .string(key), "parent": .string(local.parent.rawValue), "creator": cloud.map { .bool($0.isCreator) } ?? .null])
        }
        for cloud in cloudThemes {
            let key = LoomThemeThumbnails.cloudKey(cloud)
            if cloud.settings == nil { sources.append((key, .cloud(cloud))) }
            clouds[key] = cloud
        }
        thumbnails.update(sources, presentation: presentation)
        self.clouds = clouds

        let peerKey = myPeer.map { PeerEquatable(peer: $0) }
        if previewKey == nil || previewKey!.0 != presentation || previewKey!.1 != peerKey {
            previewRevision += 1
            previewKey = (presentation, peerKey)
            preview.update(presentation: presentation)
        }
        let nameColors = settingsPeerColorFacts(peer: myPeer, context: context, isDark: colors.isDark)

        #if BETA || STABLE || DEBUG
        let dock = dockRecords(snapshot.dockIcons)
        #else
        let dock: [Value] = []
        #endif

        func cloudRecord(_ cloud: TelegramTheme) -> Value {
            let key = LoomThemeThumbnails.cloudKey(cloud)
            return .record([
                "id": .string(key), "title": .string(cloud.title), "creator": .bool(cloud.isCreator),
                "hasSettings": cloud.settings == nil ? .null : .bool(true), "hasFile": .bool(cloud.file != nil),
                "cached": cloud.settings == nil ? .bool(thumbnails.hasThumbnail(key)) : .null,
                "installed": cloud.settings == nil ? .bool(thumbnails.installSource(key) != nil) : .null,
            ])
        }

        func cloudSettings(_ cloud: TelegramTheme) -> Value? {
            guard let settings = cloud.settings else { return nil }
            return .record([
                "id": .string(LoomThemeThumbnails.cloudKey(cloud)), "title": .string(cloud.title),
                "settings": .list(settings.map { setting in
                    .record(["base": .int(Int(setting.baseTheme.rawValue)), "color": Self.argb(setting.accent.accent.argb), "messages": .list((setting.accent.messages ?? []).map { Self.argb($0.argb) })])
                }),
            ])
        }

        let current = theme.colors.accent
        return Self.state(presentation, active: theme, fields: [
            "ready": .bool(true),
            "preview": .int(previewRevision),
            "linkPrefix": .string(context.meUrlPrefix),
            "slugs": (try? LoomValueEncoder.encode(clouds.mapValues(\.slug))) ?? .null,
            "activeSlug": theme.cloudTheme.map { .string($0.slug) } ?? .null,
            "localThemes": .record(localThemes),
            "thumbnailPalettes": thumbnails.palettes(sources),
            "cloudThemes": .list(snapshot.cloudThemes.map(cloudRecord)),
            "cloudSettings": .list(snapshot.cloudThemes.compactMap(cloudSettings)),
            "presentationTheme": currentTheme.map(cloudRecord) ?? .null,
            "presentationSettings": currentTheme.flatMap(cloudSettings) ?? .null,
            "triedMonochrome": .bool(MonochromeThemeIntroStore.tried),
            "paletteName": .string(colors.name),
            "accentRevision": .int(accentRevision),
            "paletteAccents": .list(colors.accentList.map { .record(["color": Self.argb($0.accent.argb), "messages": .list(($0.messages ?? []).map { Self.argb($0.argb) })]) }),
            "accentBubbles": .bool(theme.bubbled),
            "currentAccent": Self.argb(current.argb),
            "nameColors": nameColors,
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
}
