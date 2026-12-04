import AppKit

struct FixturePeer {
    let isUser: Bool
    let compactDisplayTitle: String
}

enum FixtureSource {
    case chat(FixturePeer, Wallpaper?)
    case custom
    case gallery
}

struct FixtureContext {
    let isPremium: Bool
}

struct FixturePresentation {
    struct Palette {
        let isDark = false
    }

    let colors = Palette()
    let chatServiceItemColor = NSColor.gray
}

struct PreviewFixture {
    let context: FixtureContext
    let source: FixtureSource
    let patterns: [Wallpaper]
    let loadedImage: CGImage? = nil
    let currentPresentation = FixturePresentation()
    let canShare = true

    func computeServiceColor(_ wallpaper: Wallpaper) -> NSColor { .gray }
}

extension Wallpaper {
    var settings: WallpaperSettings {
        if case let .file(_, _, settings, _, _) = self { return settings }
        return WallpaperSettings()
    }

    var isBlurred: Bool { false }

    func isSemanticallyEqual(to other: Wallpaper) -> Bool { self == other }
}
