import Colors; import Foundation
import ColorPalette
import TelegramCore
@testable import TelegramTheme
import ThemeSettings
import XCTest

final class WallpaperValueTests: XCTestCase {
    func testCachedWallpaperSettingsKeepTheirKeyComponents() {
        for (colors, suffix) in [([], ""), ([12], ""), ([12, 34], "ctop12cbottom34"), ([12, 34, 56], "")] as [([UInt32], String)] {
            XCTAssertEqual(WallpaperSettings(blur: true, colors: colors, rotation: -25).stringValue, suffix + "rotation-25blur")
            XCTAssertEqual(WallpaperSettings(colors: colors).stringValue, suffix)
        }
    }

    func testImageWallpaperUsesTheLargestPreviewAndConvertsTheLastRepresentation() throws {
        func representation(_ id: Int64, _ width: Int32) -> TelegramMediaImageRepresentation {
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: width), resource: LocalFileMediaResource(fileId: id),
                progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        }
        let largest = representation(20, 300)
        let last = representation(80, 45)
        let settings = WallpaperSettings(blur: true, rotation: 60)
        let wallpaper = Wallpaper.image([largest, last], settings: settings)
        XCTAssertEqual(wallpaper.dimensions, CGSize(width: 300, height: 300))
        guard case let .file(file)? = wallpaper.cloudWallpaper else { return XCTFail("Expected a cloud wallpaper file") }
        XCTAssertEqual(file.id, 80)
        XCTAssertEqual(file.file.resource.id, last.resource.id)
        XCTAssertEqual(file.file.dimensions, last.dimensions)
        XCTAssertEqual(file.settings, settings)
        XCTAssertEqual(file.file.mimeType, "image/jpeg")
        XCTAssertFalse(file.isPattern)
        XCTAssertTrue(file.isCreator)
        XCTAssertEqual(file.accessHash, 0)
    }

    func testPreviewableModesKeepTheirSolidColorsAndGradientStops() {
        let wallpaper = Wallpaper.gradient(nil, [0x7700aaff, 0x22330066], -90)
        guard case let .gradient(colors, rotation) = generateBackgroundMode(wallpaper, palette: darkPalette, emoticonThemes: []) else {
            return XCTFail("Expected a gradient")
        }
        XCTAssertEqual(colors.map { PlatformColor($0).argb }, [0xff00aaff, 0xff330066])
        XCTAssertEqual(rotation, -90)
        XCTAssertFalse(backgroundExists(.image([], settings: WallpaperSettings()), palette: darkPalette))
        XCTAssertTrue(backgroundExists(wallpaper, palette: darkPalette))
    }

    func testColorsWithoutAnAlphaByteAreOpaque() {
        XCTAssertEqual(opaqueColors([0x7fa381, 0x22330066]).map { PlatformColor($0).argb }, [0xff7fa381, 0xff330066])
    }
}
