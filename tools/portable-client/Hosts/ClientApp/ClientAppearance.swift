import CLoomHost
import ColorPalette
import Colors
import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import ThemeSettings

final class ClientAppearance {
    private static let local: [ColorPalette] = [dayClassicPalette, whitePalette, nightAccentPalette, systemPalette, monochromePalette, monochromeDarkPalette]
    private static let nightly: [ColorPalette] = [nightAccentPalette, systemPalette, monochromeDarkPalette]

    private(set) var shown: ThemePaletteSettings
    private(set) var night: AutoNightThemePreferences
    private var saved: ThemePaletteSettings
    private var forced: Bool?
    private var revision = 0
    private var colors: URL?
    private let manager: AccountManager<TelegramAccountManagerTypes>
    private let source: URL
    private let cache: URL
    private var clock: ClientTimer?
    private var gallery: [String: Wallpaper] = [:]
    let catalog = ValuePromise<Value>(ignoreRepeated: true)
    let schedule = ValuePromise<Value>(ignoreRepeated: true)
    let nightThemes = ValuePromise<Value>(ignoreRepeated: true)
    var changed: (() -> Void)?
    var staysDark = false { didSet { if staysDark != oldValue { refresh() } } }
    var isInRoom = false { didSet { if isInRoom != oldValue { refresh() } } }

    var isDark: Bool { shown.palette.isDark }

    init(manager: AccountManager<TelegramAccountManagerTypes>, assets: URL, root: URL, forced: Bool?) {
        (self.manager, self.forced) = (manager, forced)
        source = assets.appendingPathComponent("theme/themes.json")
        cache = root.appendingPathComponent("theme-cache", isDirectory: true)
        let keys = [ApplicationSharedPreferencesKeys.themeSettings, ApplicationSharedPreferencesKeys.autoNight]
        let ready = DispatchSemaphore(value: 0), stored = Atomic<(ThemePaletteSettings?, AutoNightThemePreferences?)>(value: (nil, nil))
        let reading = (manager.sharedData(keys: Set(keys)) |> take(1)).start(next: { data in
            _ = stored.swap((data.entries[keys[0]]?.get(ThemePaletteSettings.self), data.entries[keys[1]]?.get(AutoNightThemePreferences.self)))
            ready.signal()
        })
        if ready.wait(timeout: .now() + 5) == .timedOut { Log.warn("the theme settings did not load") }
        reading.dispose()
        let (theme, automatic) = stored.with { $0 }
        saved = theme ?? ThemePaletteSettings.defaultTheme.withUpdatedBubbled(true)
        night = automatic ?? .defaultSettings
        shown = saved
        refresh()
    }

    static func resolve(_ settings: ThemePaletteSettings, night: AutoNightThemePreferences, systemDark: Bool, hour: Int32, forced: Bool? = nil) -> ThemePaletteSettings {
        let dark: Bool
        if let forced {
            return settings.selecting(forced ? nightAccentPalette : whitePalette)
        } else if case let .timeSensitive(from, to)? = night.schedule {
            dark = from <= to ? hour >= from && hour < to : hour >= from || hour < to
        } else if night.systemBased {
            dark = systemDark
        } else {
            return settings
        }
        let next = settings.withUpdatedToDefault(dark: dark)
        guard dark else { return next }
        return next.withUpdatedPalette(night.theme.local.palette).withUpdatedCloudTheme(nil).installDefaultWallpaper().installDefaultAccent()
    }

    func refresh() {
        let hour = Int32(Calendar.current.component(.hour, from: Date()))
        shown = Self.resolve(saved, night: night, systemDark: Platform.current.application.effectiveAppearance == .dark, hour: hour, forced: staysDark || isInRoom ? true : forced)
        if night.schedule == nil {
            clock = nil
        } else if clock == nil {
            clock = ClientTimer(60, repeats: true) { [weak self] in self?.refresh() }
        }
        revision += 1
        paint()
        publish()
        changed?()
        loom_host_redraw()
    }

    func update(_ change: (ThemePaletteSettings) -> ThemePaletteSettings) {
        let wasMonochrome = shown.defaultDark.local.isMonochrome
        saved = change(shown)
        if saved.defaultDark.local.isMonochrome != wasMonochrome {
            night = night.withUpdatedTheme(DefaultTheme(local: wasMonochrome ? .nightAccent : .monochromeDark, cloud: nil))
        }
        store()
        refresh()
    }

    private func updateNight(_ change: (AutoNightThemePreferences) -> AutoNightThemePreferences) {
        forced = nil
        night = change(night)
        store()
        refresh()
    }

    private func store() {
        let theme = PreferencesEntry(saved), automatic = PreferencesEntry(night)
        let _ = manager.transaction { transaction in
            transaction.updateSharedData(ApplicationSharedPreferencesKeys.themeSettings) { _ in theme }
            transaction.updateSharedData(ApplicationSharedPreferencesKeys.autoNight) { _ in automatic }
        }.start()
    }

    private var isAutomatic: Bool { forced == nil && (night.systemBased || night.schedule != nil) }

    private func stopAutomatic() {
        forced = nil
        night = night.withUpdatedSystemBased(false).withUpdatedSchedule(nil)
    }

    func pick(_ id: String, confirmed: Bool) -> Bool {
        guard let palette = Self.local.first(where: { $0.name == id }) else { return true }
        if isAutomatic, !confirmed { return false }
        stopAutomatic()
        update { $0.selecting(palette) }
        return true
    }

    func toggleDark(confirmed: Bool) -> Bool {
        if isAutomatic, !confirmed { return false }
        let dark = !isDark
        stopAutomatic()
        update { $0.withUpdatedToDefault(dark: dark).withUpdatedDefaultIsDark(dark) }
        return true
    }

    func accent(_ id: String) {
        let list = shown.palette.accentList
        guard id.hasPrefix("local:"), let index = Int(id.dropFirst(6)), list.indices.contains(index) else { return }
        update { $0.withUpdatedAccentColor(list[index]) }
    }

    func accent(_ color: PlatformColor) { update { $0.withUpdatedAccentColor(PaletteAccentColor(color)) } }

    func reset() { update { $0.resettingToDefaults() } }

    func setNightMode(_ mode: String) {
        guard mode == "system" || mode == "disabled" else { return }
        updateNight { $0.withUpdatedSchedule(nil).withUpdatedSystemBased(mode == "system") }
    }

    func setNightHours(from start: Int?, to end: Int?) {
        updateNight { night in
            var (from, to): (Int32, Int32) = (22, 9)
            if case let .timeSensitive(oldFrom, oldTo)? = night.schedule { (from, to) = (oldFrom, oldTo) }
            return night.withUpdatedSystemBased(false).withUpdatedSchedule(.timeSensitive(from: start.map(Int32.init) ?? from, to: end.map(Int32.init) ?? to))
        }
    }

    func setNightTheme(_ id: String) {
        guard let palette = Self.nightly.first(where: { $0.name == id }) else { return }
        updateNight { $0.withUpdatedTheme(DefaultTheme(local: palette.parent, cloud: nil)) }
    }

    private func paint() {
        let name = isDark ? "Night" : "Day"
        if shown.palette == whitePalette || shown.palette == nightAccentPalette {
            colors = nil
        } else {
            do {
                colors = try write(shown.palette, name)
            } catch {
                Log.warn("the theme was not written: \(error)")
                colors = nil
            }
        }
        Screen.theme = name
        Screen.colors = colors ?? source
        switch shown.fontFamily {
        case .monospaced: Palette.typeface = Palette.monospaced
        case .rounded: Palette.typeface = Palette.rounded
        case .serif: Palette.typeface = Palette.serif
        default: Palette.typeface = Palette.system
        }
        ClientBackdrop.current = backdrop
    }

    private func write(_ palette: ColorPalette, _ name: String) throws -> URL {
        let tokens = ClientAppearanceColors.colors(palette)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in tokens.sorted(by: { $0.key < $1.key }).flatMap({ [$0.key, $0.value] }).joined(separator: "|").utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        let file = cache.appendingPathComponent("\(name)-\(String(hash, radix: 16)).json")
        guard !FileManager.default.fileExists(atPath: file.path) else { return file }
        let shipped = try JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any]
        guard var entry = shipped?[name] as? [String: Any] else { throw Failure("no theme \(name) in \(source.path)") }
        entry["colors"] = tokens
        entry["isDark"] = palette.isDark
        try? FileManager.default.removeItem(at: cache)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: [name: entry], options: [.sortedKeys]).write(to: file, options: .atomic)
        return file
    }

    private var backdrop: ClientBackdrop {
        let palette = shown.palette
        guard shown.bubbled else { return ClientBackdrop([palette.background.argb]) }
        switch shown.wallpaper.wallpaper {
        case .builtin where !palette.isDark: return ClientBackdrop(ClientBackdrop.classic)
        case let .color(color): return ClientBackdrop([color])
        case let .gradient(_, colors, rotation) where !colors.isEmpty: return ClientBackdrop(colors, rotation: Int(rotation ?? 0))
        default: return ClientBackdrop([palette.chatBackground.argb])
        }
    }

    func thumbnail(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard name.hasPrefix("theme:"), let palette = Self.local.first(where: { $0.name == name.dropFirst(6) }).map(painted) else { return false }
        let isClassic = shown.bubbled && palette.wallpaper == .builtin && !palette.isDark
        (isClassic ? ClientBackdrop(ClientBackdrop.classic) : ClientBackdrop([palette.chatBackground.argb])).draw(canvas, rect)
        return true
    }

    private func painted(_ palette: ColorPalette) -> ColorPalette {
        guard let accent = shown.accents.first(where: { $0.name == palette.parent && $0.cloud == nil }), accent.color.accent != palette.basicAccent else { return palette }
        return palette.withAccentColor(accent.color)
    }

    private func publish() {
        func argb(_ color: PlatformColor) -> Value { .int(Int(color.argb)) }
        let palette = shown.palette
        var local: [String: Value] = [:], thumbnails: [String: Value] = [:]
        for base in Self.local {
            let own = painted(base)
            local[own.name] = ["id": .string(own.name), "parent": .string(own.parent.rawValue), "creator": .null]
            thumbnails[own.name] = ClientAppearanceColors.thumbnail(own)
        }
        let background: Value
        if let color = backdrop.colors.first, backdrop.colors.count == 1 {
            background = ["kind": "color", "color": .int(Int(color | 0xff00_0000)), "palette": argb(palette.background)]
        } else {
            background = ["kind": "gradient"]
        }
        let families = [ThemeFontFamily.system, .rounded, .serif, .monospaced]
        catalog.set([
            "ready": true, "dark": .bool(isDark), "bubbled": .bool(shown.bubbled), "backdrop": argb(palette.chatBackground), "background": background,
            "parent": .string(palette.parent.rawValue), "activeParent": .string(palette.parent.rawValue), "activeCloud": .null, "activeSlug": .null, "slugs": [:],
            "fontSize": .double(Double(shown.fontSize)), "customAccent": .bool(palette.accent != palette.basicAccent), "skins": false, "preview": .int(revision),
            "linkPrefix": "https://t.me/", "localThemes": .record(LoomRecord(local)), "thumbnailPalettes": .record(LoomRecord(thumbnails)),
            "cloudThemes": [], "cloudSettings": [], "presentationTheme": .null, "presentationSettings": .null, "triedMonochrome": true,
            "paletteName": .string(palette.name), "accentRevision": .int(revision),
            "paletteAccents": .list(palette.accentList.map { ["color": argb($0.accent), "messages": .list(($0.messages ?? []).map(argb))] }),
            "accentBubbles": .bool(shown.bubbled), "currentAccent": argb(palette.accent),
            "saturation": .double(shown.contentFilter.saturation), "tint": shown.contentFilter.tint.map { .int(Int($0)) } ?? .null,
            "families": .list(families.map { .string($0.rawValue) }), "fontFamily": .string(shown.fontFamily.rawValue),
            "systemBased": .bool(night.systemBased), "scheduled": .bool(night.schedule != nil), "dock": [], "dockSelection": .null, "premium": false,
        ])
        var hours = Value.null
        if case let .timeSensitive(from, to)? = night.schedule { hours = ["kind": "hours", "from": .int(Int(from)), "to": .int(Int(to))] }
        schedule.set(["ready": true, "schedule": hours, "system": .bool(night.systemBased), "sun": .null])
        let nightly = Self.nightly.map(painted)
        nightThemes.set([
            "local": .list(nightly.map { ["id": .string($0.name), "parent": .string($0.parent.rawValue), "image": .string("theme:" + $0.name)] }), "cloud": [],
            "localParent": .string(night.theme.local.rawValue), "cloudSelection": .null,
            "thumbnailPalettes": .record(LoomRecord(Dictionary(nightly.map { ($0.name, ClientAppearanceColors.thumbnail($0)) }) { $1 })), "bubbled": .bool(shown.bubbled),
        ])
    }

    func read(_ fields: LoomReadRequest.Fields, _ account: Account, _ engine: TelegramEngine) -> Signal<Value, NoError>? {
        switch fields {
        case .themeCatalog:
            return combineLatest(catalog.get(), account.postbox.peerView(id: account.peerId)) |> map { catalog, view in
                guard case let .record(fields) = catalog else { return catalog }
                let peer = view.peers[view.peerId], name: Value = peer?.nameColor == nil ? .null : ["main": .string(ClientBubble.color(peer)), "secondary": .null, "tertiary": .null]
                return .record(fields.merging(["nameColors": ["name": name, "profile": .null, "isGroup": false]]))
            }
        case .nightSchedule: return schedule.get()
        case .nightThemes: return nightThemes.get()
        case .wallpaperGallery: return combineLatest(queue: .mainQueue(), .single([]) |> then(engine.themes.wallpapers()), catalog.get()) |> map { [weak self] cloud, _ in self?.gallery(cloud) ?? .null }
        default: return nil
        }
    }

    func perform(_ fields: LoomActionRequest.Fields, _ call: LoomCall) -> Bool {
        switch fields {
        case let .toggleDark(confirmed): if !toggleDark(confirmed: confirmed) { call.send("confirmDark", []) }
        case let .themeBubbles(on): update { $0.withUpdatedBubbled(on) }
        case let .themeFontSize(size): update { $0.withUpdatedFontSize(CGFloat(size)) }
        case let .themeFontFamily(id): if let family = ThemeFontFamily(rawValue: id) { update { $0.withUpdatedFontFamily(family) } }
        case let .themeMonochrome(on): update { $0.withUpdatedContentFilter(on ? .monochrome : .none) }
        case .resetTheme: reset()
        case let .setNightTheme(id): setNightTheme(id)
        case let .setNightMode(mode): setNightMode(mode)
        case let .setNightHours(from, to): setNightHours(from: from, to: to)
        default: return false
        }
        return true
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        switch fields {
        case let .pickTheme(id, confirmed): call.reply(.string(pick(id, confirmed: confirmed) ? "applied" : "confirm"))
        case let .selectAccent(id):
            accent(id)
            call.reply(.null)
        default: return false
        }
        return true
    }

    func gallery(_ cloud: [TelegramWallpaper]) -> Value {
        let selected = shown.wallpaper.wallpaper, palette = shown.palette
        let primary: Wallpaper
        if case .gradient = selected {
            primary = selected
        } else {
            primary = .color((palette.accent == palette.basicAccent ? palette.accent.lighter(amount: 0.3) : palette.basicAccent).argb)
        }
        var items: [(id: String, wallpaper: Wallpaper, isCloud: Bool)] = [("default", .none, false), ("accent", primary, false)]
        if !items.contains(where: { $0.wallpaper.isSemanticallyEqual(to: selected) }) { items.append(("selection", selected, cloud.contains { Wallpaper($0).isSemanticallyEqual(to: selected) })) }
        for (index, wallpaper) in cloud.map({ Wallpaper($0) }).enumerated() where !wallpaper.isSemanticallyEqual(to: selected) {
            switch wallpaper {
            case .builtin, .color, .gradient: items.append(("cloud-\(index)", wallpaper, true))
            default: break
            }
        }
        gallery = Dictionary(items.map { ($0.id, $0.wallpaper) }) { $1 }
        return ["ready": true, "phase": 0, "items": .list(items.map { item in
            var kind = "default", colors: [UInt32] = [], rotation: Int32 = 0
            switch item.wallpaper {
            case .builtin: kind = "builtin"
            case let .color(color): (kind, colors) = ("color", [color])
            case let .gradient(_, shades, turn): (kind, colors, rotation) = ("gradient", shades, turn ?? 0)
            default: break
            }
            return ["id": .string(item.id), "kind": .string(kind), "cloud": .bool(item.isCloud), "selected": .bool(item.wallpaper.isSemanticallyEqual(to: selected)),
                    "colors": .list(colors.map { .int(Int($0)) }), "rotation": .int(Int(rotation)), "thumb": ""]
        })]
    }

    func choose(wallpaper id: String) {
        guard let value = gallery[id] else { return }
        update { $0.updateWallpaper { $0.withUpdatedWallpaper(value).withUpdatedAssociated(nil) }.saveDefaultWallpaper() }
    }
}

private extension ThemePaletteSettings {
    private func withDefault(_ theme: DefaultTheme, dark: Bool) -> ThemePaletteSettings { dark ? withUpdatedDefaultDark(theme) : withUpdatedDefaultDay(theme) }

    func selecting(_ palette: ColorPalette) -> ThemePaletteSettings {
        withUpdatedPalette(palette).withUpdatedCloudTheme(nil).withDefault(DefaultTheme(local: palette.parent, cloud: nil), dark: palette.isDark)
            .installDefaultWallpaper().installDefaultAccent().withUpdatedDefaultIsDark(palette.isDark).withSavedAssociatedTheme()
    }

    func resettingToDefaults() -> ThemePaletteSettings {
        let builtin: TelegramBuiltinTheme = defaultIsDark ? .nightAccent : .dayClassic
        let accent = defaultIsDark ? nightAccentPalette.accent : dayClassicPalette.accent
        let base = palette.parent.palette.isDark == palette.isDark ? palette.parent.palette : builtin.palette
        return withUpdatedPalette(base, selecting: false).withDefault(DefaultTheme(local: builtin, cloud: nil), dark: defaultIsDark)
            .saveDefaultAccent(color: PaletteAccentColor(accent)).installDefaultAccent().withUpdatedCloudTheme(nil).installDefaultWallpaper()
    }
}
