import ColorPalette
import Colors
import PlatformServices
import XCTest

final class SearchThemeTests: XCTestCase {
    func testPlatformIconsAndLivePlaceholder() throws {
        let search = try XCTUnwrap(PlatformImage(width: 4, height: 2, scale: 2, pixels: PlatformPixels(premultipliedRGBA: Data(count: 32))))
        let clear = PlatformImage.empty
        var label = "Search"
        let theme = SearchTheme(PlatformColor.white, search, clear, { label }, .black, .white)
        XCTAssertEqual(theme.searchImage, search)
        XCTAssertEqual(theme.clearImage, clear)
        XCTAssertEqual(theme.searchImage.size, CGSize(width: 2, height: 1))
        XCTAssertEqual(theme.placeholder(), "Search")
        label = "Find"
        XCTAssertEqual(theme.placeholder(), "Find")
    }
}
