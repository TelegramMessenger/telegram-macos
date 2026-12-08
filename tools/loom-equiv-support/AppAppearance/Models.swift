import AppKit
import Localization
import LoomCore

struct PaletteAccentColor {
    var accent: NSColor
    var messages: [NSColor]?
}

struct ColorPalette {
    let parent: TelegramBuiltinTheme
    var name: String { parent.rawValue }
    var isDark = false
    var accentList: [PaletteAccentColor] = []
    var basicAccent = NSColor.blue
    var accent = NSColor.blue
    var background = NSColor.white
    var chatBackground = NSColor.white
}

let dayClassicPalette = ColorPalette(parent: .dayClassic)
let whitePalette = ColorPalette(parent: .day)
let systemPalette = ColorPalette(parent: .system)
let nightAccentPalette = ColorPalette(parent: .nightAccent, isDark: true)
let monochromePalette = ColorPalette(parent: .monochrome)
let monochromeDarkPalette = ColorPalette(parent: .monochromeDark, isDark: true)

struct TelegramTheme {
    let id: Int64
    var title: String
    var isCreator = false
    var file: Bool?
    var settings: [PaletteAccentColor]?

    func effectiveSettings(for colors: ColorPalette) -> (accent: PaletteAccentColor, palette: ColorPalette)? {
        settings?.first.map { ($0, colors) }
    }
}

struct LocalPaletteWithReference {
    var palette: ColorPalette
    let cloud: TelegramTheme?

    func withAccentColor(_ color: PaletteAccentColor) -> Self {
        var result = self
        result.palette.accent = color.accent
        return result
    }
}

struct AppearanceAccentColor {
    var accent: PaletteAccentColor
    var cloudTheme: TelegramTheme?
}

enum ThemeSource {
    case local(ColorPalette, TelegramTheme?)
    case cloud(TelegramTheme)
}

enum BackgroundMode {
    case plain, color(NSColor), background, tiled, gradient
}

struct TelegramPresentationTheme {
    var colors = dayClassicPalette
    var cloudTheme: TelegramTheme?
    var bubbled = false
    var fontSize: CGFloat = 13
    var backgroundMode = BackgroundMode.plain
    var dark: Bool { colors.isDark }
}

struct Appearance {
    var presentation: TelegramPresentationTheme
}

struct ThemePaletteSettings {
    struct Cloud {
        let cloud: TelegramTheme
    }

    var associated: [(local: TelegramBuiltinTheme, cloud: Cloud?)] = []
    var accents: [(name: TelegramBuiltinTheme, color: PaletteAccentColor)] = []
    var fontFamily = ThemeFontFamily.system
    var contentFilter = ContentFilter.none
}

struct ContentFilter: Equatable {
    var saturation: Double = 1
    var tint: UInt32?
    static let none = ContentFilter()
    static let monochrome = ContentFilter(saturation: 0)
}

struct AutoNightThemePreferences {
    var systemBased = false
    var schedule: Bool?
}

struct TelegramApplicationIcons {
    struct Icon {
        struct File {
            let fileName: String?
        }

        let file: File

        init(_ name: String?) {
            file = File(fileName: name)
        }
    }

    var icons: [Icon] = []
}

struct DockSettings {
    var iconSelected: String?
}

struct FixtureContext {
    var isPremium = false
}

enum MonochromeThemeIntroStore {
    static var tried = false
}

final class Holder {
    var monochromeFirst: Bool?
    var accents: [AppearanceAccentColor] = []
    var clouds: [String: TelegramTheme] = [:]
    var dockIcons: [String: TelegramApplicationIcons.Icon] = [:]
    var dockLoading: [String: Bool] = [:]
    var previewRevision = 1
    var myPeer: String?
}

struct FixtureImages {
    func store(_ image: FixtureImage) -> String { "appearance.nameColor:1" }
    func dockName(_ id: String) -> String { "appearance.dock:" + id }
}

struct FixtureImage {
    let backingSize = CGSize(width: 44, height: 24)
}

func generateSettingsMenuPeerColorsLabelIcon(peer: String?, context: FixtureContext, isDark: Bool) -> FixtureImage {
    FixtureImage()
}

struct LoomThemeThumbnails {
    static func name(_ key: String) -> String { "theme:" + key }
    func update(_ sources: [(key: String, source: ThemeSource)], presentation: TelegramPresentationTheme) {}
    func hasThumbnail(_ key: String) -> Bool { key == "c7" }
}

func localizedString(_ key: String) -> String { _NSLocalizedString(key) }
