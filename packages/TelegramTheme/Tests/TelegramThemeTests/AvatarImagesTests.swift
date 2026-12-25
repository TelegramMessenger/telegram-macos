import Colors; import Foundation
import LoomCore; import LoomGeometry; import LoomUI
import XCTest
@testable import TelegramTheme

final class AvatarImagesTests: XCTestCase {
    private let colors = (top: PlatformColor(0xff0000).cgColor, bottom: PlatformColor(0x0000ff).cgColor)

    private func avatar(_ side: CGFloat = 60, icon: CGFloat = 0, bubble: Bool = false, radius: CGFloat? = nil, scale: CGFloat = 1) throws -> (CGFloat, CGFloat) -> [UInt8] {
        var mark = LoomPictureDrawing(size: CGSize(width: 4, height: 4), space: deviceColorSpace)
        mark.fill(mark.bounds, PlatformColor(0x00ff00).cgColor.copy(alpha: icon > 0 ? 1 : 0))
        let type = EmptyAvatartType.icon(colors: colors, icon: try XCTUnwrap(mark.image()), iconSize: CGSize(width: max(1, icon), height: max(1, icon)), cornerRadius: radius)
        let image = try XCTUnwrap(emptyAvatarImage(CGSize(width: side, height: side), type: type, bubble: bubble, scale: scale))
        XCTAssertEqual([image.width, image.height], [Int(side * scale), Int(side * scale)])
        var drawing = LoomPictureDrawing(size: image.pixelSize, space: deviceColorSpace), bytes: [UInt8] = [], row = 0
        drawing.draw(image, in: drawing.bounds, quality: .none, blend: .copy)
        _ = drawing.image { pixels, _, _, bytesPerRow in (bytes, row) = (pixels, bytesPerRow) }
        return { x, y in Array(bytes[Int(y * scale) * row + Int(x * scale) * 4 ..< Int(y * scale) * row + Int(x * scale) * 4 + 4]) }
    }

    func testAnAvatarRunsFromTheTopColorToTheBottomColor() throws {
        for scale: CGFloat in [1, 2] {
            let pixel = try avatar(scale: scale)
            XCTAssertGreaterThan(pixel(30, 1)[2], 240)
            XCTAssertEqual(pixel(30, 50), [255, 0, 0, 255])
            XCTAssertEqual(pixel(0, 0), [0, 0, 0, 0])
            XCTAssertEqual(pixel(59, 59), [0, 0, 0, 0])
        }
    }

    func testARadiusOpensOnlyTheCorners() throws {
        let pixel = try avatar(radius: 20)
        XCTAssertEqual(pixel(0, 0)[3], 0)
        XCTAssertEqual(pixel(8, 8)[3], 255)
        XCTAssertEqual(try avatar()(7, 7)[3], 0)
    }

    func testABubbleHasItsTailAtTheBottomLeft() throws {
        let pixel = try avatar(bubble: true)
        XCTAssertEqual(pixel(5, 57)[3], 255)
        XCTAssertEqual([pixel(5, 2)[3], pixel(55, 2)[3], pixel(55, 57)[3]], [0, 0, 0])
    }

    func testAnIconStandsInTheMiddle() throws {
        let pixel = try avatar(icon: 20)
        XCTAssertEqual(pixel(30, 30), [0, 255, 0, 255])
        XCTAssertEqual([pixel(19, 30)[1], pixel(41, 30)[1], pixel(30, 19)[1], pixel(30, 41)[1]], [0, 0, 0, 0])
    }
}
