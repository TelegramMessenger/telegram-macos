import LoomUI
import XCTest
@testable import TelegramTheme

final class PlatformImageDefaultTests: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = ThemeInkBackend()
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif

    func testTheDefaultConversionKeepsTheIconPixels() throws {
        let icon = try XCTUnwrap(TelegramVectorIcons.image(named: "Icon_SearchField"))
        let image = TelegramThemeHooks.platformImage(icon)
        let pixels = try XCTUnwrap(image.pixels).premultipliedRGBA
        XCTAssertGreaterThan(image.width, 1)
        XCTAssertEqual(pixels.count, image.width * image.height * 4)
        XCTAssertTrue(pixels.contains { $0 != 0 })
    }
}
