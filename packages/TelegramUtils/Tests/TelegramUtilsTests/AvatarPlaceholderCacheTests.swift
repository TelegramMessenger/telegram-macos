import Colors; import Cocoa; import XCTest
@testable import TelegramUtils

final class AvatarPlaceholderCacheTests: XCTestCase {
    func testPlaceholderCacheDistinguishesThemeColorShapeAndScale() {
        let size = NSMakeSize(40, 40), light = PlatformColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1.0), dark = PlatformColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1.0)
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
        let srcCtx = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        srcCtx.setFillColor(PlatformColor.white.cgColor); srcCtx.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        let src = try XCTUnwrap(srcCtx.makeImage())
        for side: CGFloat in [36, 42, 50, 51] { for scale: CGFloat in [1.0, 1.1, 1.25, 2.0, 2.2, 2.5] {
            let img = try XCTUnwrap(renderClippedAvatarPhoto(src, size: CGSize(width: side, height: side), scale: scale, corner: side / 2, bubble: false, blur: 0))
            let data = try XCTUnwrap(img.dataProvider?.data as Data?), bpr = img.bytesPerRow, w = img.width, h = img.height
            XCTAssertEqual(data[(h / 2) * bpr + (w / 2) * 4 + 3], 255, "center \(side)@\(scale)")
            for (x, y) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1), (w - 1, 2), (2, h - 1)] { XCTAssertEqual(data[y * bpr + x * 4 + 3], 0, "edge (\(x),\(y)) \(side)@\(scale)") }
        } }
    }
}
