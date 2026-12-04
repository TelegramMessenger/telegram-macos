import LoomCore
import LoomTelegram
@testable import WallpaperPickerFixture

func wallpaperpickerExamples() -> [ScreenExample] {
    let image = ImageRepresentation(resource: MediaResource(id: MediaId(id: 7)))
    let file = MediaFile(fileId: MediaId(id: 42))
    let settings = WallpaperSettings(colors: [0xff123456], intensity: 70, rotation: 45)
    let wallpapers: [Wallpaper] = [
        .none, .builtin, .gradient(nil, [0xff112233, 0xff445566], 45),
        .file("pattern", file, settings, true, nil), .file("photo", file, settings, false, nil),
        .image([image], settings), .custom(image, false), .emoticon("🌊"), .emoticon(""),
    ]
    let hues: [UInt32] = [0, 0xffffff, 0x888888, 0xff0000, 0xff8800, 0xffff00, 0x00ff00, 0x00ffff, 0x0000ff, 0x9900ff, 0xff0088]
    func gallery(_ name: String, _ wallpapers: [Wallpaper]) -> ScreenExample {
        ScreenExample(name: name, events: ["primary": [], "close": [], "imported": ["invalid"]]) { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.wallpaperPicker])
            libraries.implementSource("wallpaperPicker.items") { _, _, update in
                let items = wallpapers.enumerated().map { index, wallpaper in
                    WallpaperPickerLoomLibrary.Item(id: "tile-\(index)", wallpaper: wallpaper, cloudWallpaper: wallpaper,
                                                    selected: index == 0, isDark: false).value
                }
                update(.record(["ready": true, "items": .list(items), "phase": 0]))
                return {}
            }
            return libraries
        }
    }
    return [gallery("wallpaper kinds", wallpapers), gallery("color names", hues.map(Wallpaper.color))]
}
