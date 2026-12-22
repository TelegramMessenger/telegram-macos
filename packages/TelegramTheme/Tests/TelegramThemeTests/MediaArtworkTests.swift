import Colors; import AppKit
import TelegramTheme
import XCTest

final class MediaArtworkTests: XCTestCase {
    func testTwoPassPreviewAndFittedFrame() throws {
        let source = try XCTUnwrap(avatarBackdropImage(size: CGSize(width: 226, height: 127), letters: [], colors: (PlatformColor(0xff0000), PlatformColor(0x0000ff)), scale: 1))
        let preview = TelegramThemeInk.preview
        let tiny = try XCTUnwrap(preview.bitmap(source, state: ["width": .int(source.width), "height": .int(source.height), "coarse": .bool(true)]))
        XCTAssertEqual(tiny.width, 10)
        XCTAssertEqual(tiny.height, 6)
        let result = try XCTUnwrap(preview.bitmap(tiny, state: ["width": .int(tiny.width), "height": .int(tiny.height)]))
        XCTAssertEqual(result.width, 48)
        XCTAssertEqual(result.height, 29)
        XCTAssertEqual(preview.dimensions(state: ["width": .int(127), "height": .int(226)]), CGSize(width: 27, height: 48))
        let canvas = try XCTUnwrap(TelegramThemeInk.collectible.bitmap(source, state: ["side": .int(320), "inset": .double(0.12)]))
        let bitmap = NSBitmapImageRep(cgImage: canvas)
        XCTAssertEqual(bitmap.pixelsWide, 320)
        XCTAssertEqual(bitmap.pixelsHigh, 320)
        XCTAssertEqual(bitmap.colorAt(x: 160, y: 160)?.alphaComponent, 1)
        XCTAssertEqual(bitmap.colorAt(x: 30, y: 160)?.alphaComponent, 0)
        XCTAssertEqual(bitmap.colorAt(x: 160, y: 75)?.alphaComponent, 0)
    }
}
