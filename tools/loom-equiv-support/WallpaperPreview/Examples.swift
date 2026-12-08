import LoomCore
import LoomTelegram
@testable import WallpaperPreviewFixture

func wallpaperpreviewExamples() -> [ScreenExample] {
    let colors: [UInt32] = [0xff123456, 0xffabcdef]
    let settings = WallpaperSettings(colors: colors, intensity: 75, rotation: 45)
    let pattern = Wallpaper.file("pattern", MediaFile(fileId: MediaId(id: 30)), settings, true, nil)
    let other = Wallpaper.file("other", MediaFile(fileId: MediaId(id: 40)), settings, true, nil)
    let patterns: [Wallpaper] = [pattern, .none, other]
    func example(_ name: String, source: FixtureSource, wallpaper: Wallpaper, drawer: Bool = false,
                 premium: Bool = false, both: Bool = false) -> ScreenExample {
        ScreenExample(name: name, state: ["mode": .string(drawer ? "pattern" : "normal")]) { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.wallpaperPreview])
            libraries.implementSource("wallpaperPreview.state") { _, _, update in
                let fixture = PreviewFixture(context: FixtureContext(isPremium: premium), source: source, patterns: patterns)
                update(fixture.record(PreviewState(wallpaper: wallpaper, selectedColor: 0, forBoth: both, intensity: 75,
                                                   patternRevision: 0, fetching: false, fetchProgress: 0,
                                                   imageRevision: 0, themeRevision: 0)))
                return {}
            }
            return libraries
        }
    }
    func peer(_ name: String, isUser: Bool = true) -> FixtureSource {
        .chat(FixturePeer(isUser: isUser, compactDisplayTitle: name), nil)
    }
    return [
        example("gallery", source: .gallery, wallpaper: .builtin),
        example("custom", source: .custom, wallpaper: .color(colors[0]), drawer: true),
        example("group", source: peer("Group", isUser: false), wallpaper: pattern),
        example("user", source: peer("Ada"), wallpaper: pattern, drawer: true, both: true),
        example("empty name", source: peer(""), wallpaper: .image([], settings)),
        example("premium", source: peer("A & B 100%"), wallpaper: .gradient(nil, colors, 45), premium: true, both: true),
    ]
}
