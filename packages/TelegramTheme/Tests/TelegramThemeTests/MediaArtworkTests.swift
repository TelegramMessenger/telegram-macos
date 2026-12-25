import Colors; import Foundation
#if canImport(PlatformMac)
import PlatformMac
#endif
import PlatformServices
import TelegramTheme
import LoomUI
import XCTest

final class MediaArtworkTests: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = ThemeInkBackend()
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif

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
        let canvas = PlatformImage(try XCTUnwrap(TelegramThemeInk.collectible.bitmap(source, state: ["side": .int(320), "inset": .double(0.12)])))
        let rgba = try XCTUnwrap(canvas.pixels?.premultipliedRGBA)
        XCTAssertEqual(canvas.size, CGSize(width: 320, height: 320))
        func alpha(_ x: Int, _ y: Int) -> UInt8? { rgba.dropFirst((y * canvas.width + x) * 4 + 3).first }
        XCTAssertEqual(alpha(160, 160), 255)
        XCTAssertEqual(alpha(30, 160), 0)
        XCTAssertEqual(alpha(160, 75), 0)
    }
}
