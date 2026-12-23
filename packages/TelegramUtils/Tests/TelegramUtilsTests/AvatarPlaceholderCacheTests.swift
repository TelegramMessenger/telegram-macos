import Foundation
import LoomUI
import PlatformServices
import XCTest
@testable import TelegramUtils

final class AvatarPlaceholderCacheTests: XCTestCase {
    func testPlaceholderCacheDistinguishesThemeColorShapeAndScale() {
        let size = CGSize(width: 40, height: 40), light = PlatformColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1.0), dark = PlatformColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1.0)
        let lightCircle = cachedAvatarPlaceholder(displayDimensions: size, foregroundColor: light, cornerRadius: -1, bubble: false, scale: 2.0)
        let darkCircle = cachedAvatarPlaceholder(displayDimensions: size, foregroundColor: dark, cornerRadius: -1, bubble: false, scale: 2.0)
        let darkForum = cachedAvatarPlaceholder(displayDimensions: size, foregroundColor: dark, cornerRadius: 10, bubble: false, scale: 2.0)
        let darkBubble = cachedAvatarPlaceholder(displayDimensions: size, foregroundColor: dark, cornerRadius: -1, bubble: true, scale: 2.0)
        let darkCircle1x = cachedAvatarPlaceholder(displayDimensions: size, foregroundColor: dark, cornerRadius: -1, bubble: false, scale: 1.0)
        XCTAssertTrue(lightCircle !== darkCircle && darkCircle !== darkForum && darkCircle !== darkBubble && darkCircle !== darkCircle1x)
        XCTAssertTrue(darkCircle.width == 80 && darkCircle.height == 80 && darkCircle1x.width == 40 && darkCircle1x.height == 40)
        XCTAssertTrue(darkCircle === cachedAvatarPlaceholder(displayDimensions: size, foregroundColor: dark, cornerRadius: -1, bubble: false, scale: 2.0))
    }

    func testClippedAvatarPhotoHasNoRightOrBottomEdgeArtifactsAcrossSizesAndScales() throws {
        let white = [UInt8](repeating: 255, count: 128 * 128 * 4)
        let source = try XCTUnwrap(LoomBitmap.image(white, width: 128, height: 128, bytesPerRow: 128 * 4, space: LoomRasterSpace.sRGB))
        for side: CGFloat in [36, 42, 50, 51] {
            let size = CGSize(width: side, height: side)
            for scale: CGFloat in [1.0, 1.1, 1.25, 2.0, 2.2, 2.5] {
                let image = try XCTUnwrap(renderClippedAvatarPhoto(source, size: size, scale: scale, corner: side / 2, bubble: false, blur: 0))
                let pixels = try XCTUnwrap(LoomImage(image, size: size).pixels)
                let w = pixels.width, h = pixels.height
                func alpha(_ x: Int, _ y: Int) -> UInt8? { pixels.premultipliedRGBA.dropFirst((y * w + x) * 4 + 3).first }
                XCTAssertEqual(alpha(w / 2, h / 2), 255, "center \(side)@\(scale)")
                for (x, y) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1), (w - 1, 2), (2, h - 1)] {
                    XCTAssertEqual(alpha(x, y), 0, "edge (\(x),\(y)) \(side)@\(scale)")
                }
            }
        }
    }
}
