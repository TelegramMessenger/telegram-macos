import Colors; import Foundation
#if canImport(PlatformMac)
import PlatformMac
#endif
import PlatformServices
import TelegramTheme
import LoomUI
import XCTest

final class AvatarBackdropTests: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = ThemeInkBackend(drawsLabels: true)
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif

    func testPeerGradientAndTwoInitialsAtBothScales() throws {
        let size = CGSize(width: 235, height: 241)
        let colors = (top: PlatformColor(0xff0000), bottom: PlatformColor(0x0000ff))
        for scale: CGFloat in [1, 2] {
            func backdrop(_ letters: [String]) throws -> PlatformImage {
                PlatformImage(try XCTUnwrap(avatarBackdropImage(size: size, letters: letters, colors: colors, scale: scale)))
            }
            let plain = try backdrop([])
            XCTAssertEqual(plain.width, Int(size.width * scale))
            XCTAssertEqual(plain.height, Int(size.height * scale))
            let rgba = try XCTUnwrap(plain.pixels?.premultipliedRGBA)
            XCTAssertGreaterThan(CGFloat(try XCTUnwrap(rgba.dropFirst(plain.width * 4).first)) / 255, 0.95)
            XCTAssertGreaterThan(CGFloat(try XCTUnwrap(rgba.suffix(plain.width * 4).dropFirst(2).first)) / 255, 0.95)
            let initials = try XCTUnwrap(backdrop(["T", "M"]).pixels)
            XCTAssertNotEqual(initials.premultipliedRGBA, rgba)
            XCTAssertEqual(initials, try backdrop(["T", "M", "X"]).pixels)
        }
    }
}
