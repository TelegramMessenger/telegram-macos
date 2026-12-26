import ColorPalette
import LoomUI
import TelegramTheme
import ThemeSettings
import XCTest

final class ThemedImagesTests: XCTestCase {
    override func setUp() {
        let artwork = LoomImage(size: CGSize(width: 1, height: 1))
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in artwork }, liteMode: { .standart }))
        show(dayClassicPalette)
    }

    private func show(_ palette: ColorPalette, bubbled: Bool = false) {
        telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: bubbled, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), animated: false)
    }

    func testAPictureIsDrawnAgainInTheColorsOfEachNewThemeUntilItIsCancelled() {
        let images = ThemedImages()
        var first: [ColorPalette] = [], second: [ColorPalette] = []
        let one = images.keep { first.append(theme.colors) }, two = images.keep { second.append(theme.colors) }
        XCTAssertEqual(first, [dayClassicPalette])
        show(nightAccentPalette)
        XCTAssertEqual(first, [dayClassicPalette, nightAccentPalette])
        show(nightAccentPalette, bubbled: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(first, [dayClassicPalette, nightAccentPalette])
        one.cancel()
        show(whitePalette)
        XCTAssertEqual(first, [dayClassicPalette, nightAccentPalette])
        XCTAssertEqual(second, [dayClassicPalette, nightAccentPalette, whitePalette])
        two.cancel()
    }

    func testAPictureCancelledByTheOneBeforeItIsNotDrawn() {
        let images = ThemedImages()
        var draws = 0, other: LoomImageRequest?
        let one = images.keep { other?.cancel() }
        other = images.keep { draws += 1 }
        show(nightAccentPalette)
        XCTAssertEqual(draws, 1)
        one.cancel()
    }
}
