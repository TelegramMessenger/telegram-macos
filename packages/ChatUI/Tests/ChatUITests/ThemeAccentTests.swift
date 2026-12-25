import XCTest
import Foundation
import ColorPalette
import ThemeSettings
import TelegramTheme
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import TelegramCore

final class ThemeAccentTests: XCTestCase {
    private let palettes = [nightAccentPalette, whitePalette, dayClassicPalette]

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        purgeImageCachesForMemoryPressure()
    }

    private func settings(_ palette: ColorPalette) -> ThemePaletteSettings {
        ThemePaletteSettings.defaultTheme.withUpdatedPalette(palette).installDefaultWallpaper()
    }

    func testAccentUpdatesRestorationAndExplicitMessageColors() {
        let custom = PlatformColor(rgb: 0xc4528f)
        let explicit = [PlatformColor(rgb: 0xffcc88), PlatformColor(rgb: 0xff99aa)]
        for palette in palettes {
            for accent in palette.accentList.dropFirst() {
                let updated = settings(palette).withUpdatedAccentColor(accent)
                XCTAssertEqual(updated.palette.accent.argb, accent.accent.argb)
                XCTAssertNotEqual(updated.palette.bubbleBackground_outgoing, palette.bubbleBackground_outgoing)
                if let messages = accent.messages {
                    XCTAssertEqual(updated.palette.bubbleBackground_outgoing, messages)
                } else if palette.parent != .dayClassic {
                    XCTAssertEqual(updated.palette.bubbleBackground_outgoing, [accent.accent])
                }
            }
            let empty = palette.withAccentColor(PaletteAccentColor(custom, []))
            XCTAssertEqual(palette.withAccentColor(PaletteAccentColor(custom)), empty)
            XCTAssertNotEqual(empty.bubbleBackground_outgoing, palette.bubbleBackground_outgoing)

            let changed = settings(palette).withUpdatedAccentColor(PaletteAccentColor(custom))
            for messages: [PlatformColor]? in [nil, []] {
                let restored = changed.withUpdatedAccentColor(PaletteAccentColor(palette.basicAccent, messages))
                XCTAssertEqual(restored.palette, palette)
                XCTAssertEqual(restored.installDefaultAccent().palette, palette)
            }

            let withExplicit = settings(palette).withUpdatedAccentColor(PaletteAccentColor(palette.basicAccent, explicit))
            XCTAssertEqual(withExplicit.palette.bubbleBackground_outgoing, explicit)
            XCTAssertEqual(withExplicit.installDefaultAccent().palette.bubbleBackground_outgoing, explicit)
            let presentation = updateTheme(with: withExplicit)
            XCTAssertEqual(presentation.colors.bubbleBackground_outgoing, explicit)
            XCTAssertEqual(presentation.withUpdatedBackgroundSize(CGSize(width: 80, height: 55)).colors.bubbleBackground_outgoing, explicit)
        }
    }

    func testBackgroundTintingWallpapersAndCache() {
        let accent = PaletteAccentColor(PlatformColor(rgb: 0xc4528f))
        let night = settings(nightAccentPalette).withUpdatedAccentColor(accent)
        XCTAssertNotEqual(night.palette.chatBackground, nightAccentPalette.chatBackground)
        XCTAssertNotEqual(night.palette.listBackground, nightAccentPalette.listBackground)
        for palette in [whitePalette, dayClassicPalette] {
            let updated = settings(palette).withUpdatedAccentColor(accent)
            XCTAssertEqual(updated.palette.chatBackground, palette.chatBackground)
            XCTAssertEqual(updated.wallpaper.wallpaper, palette.wallpaper.wallpaper)
        }

        let image = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: LocalFileMediaResource(fileId: 847261), progressiveSizes: [], immediateThumbnailData: nil)
        let wallpapers: [Wallpaper] = [.color(0x5588aa), .gradient(nil, [0x5588aa, 0xaa8855], 45), .image([image], settings: WallpaperSettings()), .custom(image, blurred: true)]
        for palette in palettes {
            for wallpaper in wallpapers {
                let updated = settings(palette).updateWallpaper { _ in ThemeWallpaper(wallpaper: wallpaper, associated: nil) }.saveDefaultWallpaper().withUpdatedAccentColor(accent)
                XCTAssertEqual(updated.wallpaper.wallpaper, wallpaper)
                XCTAssertEqual(updated.installDefaultWallpaper().wallpaper.wallpaper, wallpaper)
                XCTAssertEqual(updated.withUpdatedAccentColor(PaletteAccentColor(palette.basicAccent)).wallpaper.wallpaper, wallpaper)
            }
        }

        let size = CGSize(width: 100, height: 200)
        let red = nightAccentPalette.withAccentColor(PaletteAccentColor(PlatformColor(0xff0000)))
        let green = nightAccentPalette.withAccentColor(PaletteAccentColor(PlatformColor(0x00ff00)))
        cacheBackground(.none, palette: red, size: size, background: .color(color: red.listBackground.cgColor))
        XCTAssertNil(cachedBackground(.none, palette: green, size: size))
        cacheBackground(.none, palette: green, size: size, background: .color(color: green.listBackground.cgColor))
        XCTAssertEqual(cachedBackground(.none, palette: red, size: size), .color(color: red.listBackground.cgColor))
        XCTAssertEqual(cachedBackground(.none, palette: green, size: size), .color(color: green.listBackground.cgColor))

        cacheBackground(.none, palette: nightAccentPalette, size: size, background: .color(color: PlatformColor(0xff0000).cgColor), scaleFactor: 1)
        XCTAssertNil(cachedBackground(.none, palette: nightAccentPalette, size: size, scaleFactor: 2))
        XCTAssertNil(cachedBackground(.none, palette: nightAccentPalette, size: CGSize(width: 80, height: 55), scaleFactor: 1))
        XCTAssertEqual(cachedBackground(.none, palette: nightAccentPalette, size: CGSize(width: 50, height: 100), scaleFactor: 2), .color(color: PlatformColor(0xff0000).cgColor))

        let global = updateTheme(with: settings(nightAccentPalette).withUpdatedAccentColor(PaletteAccentColor(PlatformColor(0xff0000))))
        let chat = global.withUpdatedWallpaper(ThemeWallpaper(wallpaper: .color(0x5588aa), associated: nil))
        XCTAssertEqual(chat.backgroundMode, .color(color: PlatformColor(rgb: 0x5588aa).cgColor))
        XCTAssertEqual(chat.colors, global.colors)
        XCTAssertEqual(global.wallpaper.wallpaper, .none)
    }
}
