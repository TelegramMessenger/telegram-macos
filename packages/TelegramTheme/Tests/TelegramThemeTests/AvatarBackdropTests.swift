import Colors; import AppKit
import TelegramTheme
import XCTest

final class AvatarBackdropTests: XCTestCase {
    func testPeerGradientAndTwoInitialsAtBothScales() throws {
        let size = CGSize(width: 235, height: 241)
        let colors = (top: PlatformColor(0xff0000), bottom: PlatformColor(0x0000ff))
        for scale: CGFloat in [1, 2] {
            func backdrop(_ letters: [String]) throws -> CGImage {
                try XCTUnwrap(avatarBackdropImage(size: size, letters: letters, colors: colors, scale: scale))
            }
            let plain = try backdrop([])
            XCTAssertEqual(plain.width, Int(size.width * scale))
            XCTAssertEqual(plain.height, Int(size.height * scale))
            let bitmap = NSBitmapImageRep(cgImage: plain)
            XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 0, y: 1)).redComponent, 0.95)
            XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 0, y: plain.height - 1)).blueComponent, 0.95)
            let initials = try backdrop(["T", "M"])
            func pixels(_ image: CGImage) throws -> Data {
                try XCTUnwrap(image.dataProvider?.data) as Data
            }
            XCTAssertNotEqual(try pixels(initials), try pixels(plain))
            XCTAssertEqual(try pixels(initials), try pixels(backdrop(["T", "M", "X"])))
        }
    }
}
