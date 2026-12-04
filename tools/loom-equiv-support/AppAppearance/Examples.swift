import AppKit
import LoomCore
import LoomTelegram
@testable import AppAppearanceFixture

func appAppearanceExamples() -> [ScreenExample] {
    let blue = PaletteAccentColor(accent: .blue, messages: nil)
    let red = PaletteAccentColor(accent: .red, messages: [.red])
    let gradient = PaletteAccentColor(accent: .orange, messages: [.orange, .green, .blue])
    let cloud = TelegramTheme(id: 7, title: FixtureDomain.strings[2], isCreator: true, file: true)
    let platform = TelegramTheme(id: 8, title: FixtureDomain.strings[3])
    let accent = TelegramTheme(id: 9, title: "", settings: [red])
    let other = TelegramTheme(id: 10, title: "Unavailable settings", settings: [])
    let icons: [String?] = [nil, "Default.icns", "Premium_Moon.alt.icns", ".hidden", FixtureDomain.strings[3] + ".icns", "Waiting.icns"]
    let modes: [BackgroundMode] = [.background, .color(.white), .plain, .tiled, .gradient, .color(.black)]
    let palettes = [dayClassicPalette, whitePalette, nightAccentPalette, systemPalette, monochromePalette, monochromeDarkPalette]
    let names = ["empty", "one", "many", "system", "monochrome", "missing-current-cloud"]
    var examples = [ScreenExample(name: "document-default", makeLibrary: { _ in
        let library = LoomLibraries([LoomTelegramLibraries.appearance])
        library.implementSource("appearance.state") { _, _, _ in {} }
        return library
    })]
    for (i, family) in ThemeFontFamily.allCases.enumerated() {
        var colors = palettes[i]
        colors.accentList = i == 0 ? [] : i == 1 ? [blue] : [blue, red, gradient]
        colors.accent = i == 2 ? .red : i == 3 ? .green : .blue
        var presentation = TelegramPresentationTheme(colors: colors)
        presentation.cloudTheme = [nil, nil, accent, nil, platform, cloud][i]
        presentation.bubbled = i >= 2
        presentation.fontSize = [8, 11, 14.9, 18, 20, 15][i]
        presentation.backgroundMode = modes[i]
        var settings = ThemePaletteSettings()
        settings.fontFamily = family
        settings.contentFilter = i == 4 ? .monochrome : i == 5 ? ContentFilter(saturation: 0, tint: 0) : .none
        settings.associated = [(.day, .init(cloud: platform))]
        settings.accents = [(.nightAccent, red)]
        let clouds = i == 0 ? [] : i == 1 ? [cloud] : i == 2 ? [platform, accent, cloud, other] : [platform, other]
        let files = i == 0 ? [] : i == 1 ? ["Default.icns"] : icons
        let dock = TelegramApplicationIcons(icons: files.map(TelegramApplicationIcons.Icon.init))
        let snapshot = AppAppearanceLoomLibrary.Snapshot(settings: settings, cloudThemes: clouds,
            autoNight: AutoNightThemePreferences(systemBased: i == 2 || i == 3, schedule: i == 1 || i == 2 ? true : nil),
            appearance: Appearance(presentation: presentation), dockIcons: dock,
            dock: DockSettings(iconSelected: i == 2 || i == 4 ? "Premium_Moon.alt.icns" : nil))
        for initial in i == 0 || i == 4 ? [true, false] : [false] {
            let events: [String: [Value]] = [
                "rightButton": [], "menu": [i == 2 ? "c7" : "theme_font_family"],
                "select": ["theme_text_size", .int(i == 0 ? 20 : i)], "pickFont": [.string(family.rawValue)],
                "toggle": ["theme_chat_mode"], "open": ["theme_wallpaper"], "confirmDark": [], "darkConfirmed": [],
                "themeMenu": ["remove"], "removeConfirmed": [], "moreMenu": ["share"],
            ]
            examples.append(ScreenExample(name: (initial ? "loading-" : "") + names[i], events: events,
                nestedTapContainers: ["theme_accent_list", "dock_icon"]) { _ in
                MonochromeThemeIntroStore.tried = i >= 3
                let holder = Holder()
                for id in ["0", "Default.icns", "Premium_Moon.alt.icns", ".hidden", FixtureDomain.strings[3] + ".icns"] {
                    holder.dockLoading[id] = false
                }
                let value = AppAppearanceLoomLibrary.sample(snapshot, initial: initial, context: FixtureContext(isPremium: i == 4), holder: holder)
                let library = LoomLibraries([LoomTelegramLibraries.appearance])
                library.implementSource("appearance.state") { _, _, update in update(value); return {} }
                return library
            })
        }
    }
    let almostBlue = NSColor(deviceRed: 0.001, green: 0, blue: 1, alpha: 1)
    var colors = dayClassicPalette
    colors.accentList = [PaletteAccentColor(accent: almostBlue, messages: [.green])]
    var active = TelegramPresentationTheme(colors: colors)
    active.colors.accent = NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)
    active.colors.basicAccent = almostBlue
    active.bubbled = true
    var presentation = TelegramPresentationTheme(colors: colors)
    presentation.cloudTheme = TelegramTheme(id: Int64.max, title: "Active", file: true)
    let changedCloud = TelegramTheme(id: Int64.max, title: "Changed", settings: [red])
    for changed in [false, true] {
        let snapshot = AppAppearanceLoomLibrary.Snapshot(settings: ThemePaletteSettings(), cloudThemes: changed ? [changedCloud] : [],
            autoNight: AutoNightThemePreferences(), appearance: Appearance(presentation: changed ? presentation : active),
            dockIcons: TelegramApplicationIcons(), dock: DockSettings())
        examples.append(ScreenExample(name: changed ? "changed-cloud-kind" : "subpixel-accent", events: ["rightButton": []], nestedTapContainers: ["theme_accent_list"]) { _ in
            MonochromeThemeIntroStore.tried = false
            let value = AppAppearanceLoomLibrary.sample(snapshot, initial: false, context: FixtureContext(), holder: Holder(), active: active)
            let library = LoomLibraries([LoomTelegramLibraries.appearance])
            library.implementSource("appearance.state") { _, _, update in update(value); return {} }
            return library
        })
    }
    let themeLibrary: [TelegramTheme] = (0..<128).map { (index: Int) in
        TelegramTheme(id: Int64(index), title: "Saved theme " + String(index), isCreator: index % 3 == 0,
                      file: true, settings: index % 8 == 0 ? [red] : nil)
    }
    var largeLibraryTheme = TelegramPresentationTheme(colors: whitePalette)
    largeLibraryTheme.cloudTheme = themeLibrary.last
    let largeSnapshot = AppAppearanceLoomLibrary.Snapshot(settings: ThemePaletteSettings(), cloudThemes: themeLibrary,
        autoNight: AutoNightThemePreferences(), appearance: Appearance(presentation: largeLibraryTheme),
        dockIcons: TelegramApplicationIcons(), dock: DockSettings())
    examples.append(ScreenExample(name: "large-theme-library", events: ["menu": ["c1"]]) { _ in
        MonochromeThemeIntroStore.tried = true
        let value = AppAppearanceLoomLibrary.sample(largeSnapshot, initial: false, context: FixtureContext(), holder: Holder())
        let library = LoomLibraries([LoomTelegramLibraries.appearance])
        library.implementSource("appearance.state") { _, _, update in update(value); return {} }
        return library
    })
    return examples
}
