import LoomAppKit
import XCTest
@testable import StoryCreation

final class StoryExportDrawingTests: XCTestCase {
    func testLinkChipDrawsOnlyInsideItsArea() throws {
        let link = StoryCreationLink(url: "https://telegram.org", title: "Telegram")
        let bytes = try XCTUnwrap(link.overlay(size: CGSize(width: 1080, height: 1920))?.pixels.map { [UInt8]($0.premultipliedRGBA) })
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * 1080 + x) * 4 + 3] }
        XCTAssertEqual(alpha(540, 960), 0)
        XCTAssertEqual(alpha(40, 1497), 0)
        XCTAssertGreaterThan(alpha(540, 1440), 0)
        XCTAssertGreaterThan(alpha(540, 1555), 0)
    }

    func testExportedPictureOverlayKeepsItsSize() throws {
        let link = StoryCreationLink(url: "https://telegram.org", title: String(repeating: "telegram.org/blog/", count: 12))
        let image = try XCTUnwrap(link.overlay(size: CGSize(width: 720, height: 1280)))
        XCTAssertEqual([image.width, image.height], [720, 1280])
    }
}
