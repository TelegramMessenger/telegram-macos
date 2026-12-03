import AppKit
import XCTest
@testable import ChatUI

final class ChatLoomLayerSnapshotTests: XCTestCase {
    private func tree(maskRect: CGRect, flipped: Bool) -> CALayer {
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: 20, height: 10)
        root.contentsScale = 1
        let bubble = CALayer()
        bubble.frame = root.bounds
        bubble.contentsScale = 1
        bubble.backgroundColor = NSColor.blue.cgColor
        bubble.isGeometryFlipped = flipped
        let mask = CAShapeLayer()
        mask.frame = bubble.bounds
        mask.path = CGPath(rect: maskRect, transform: nil)
        mask.fillColor = NSColor.black.cgColor
        bubble.mask = mask
        root.addSublayer(bubble)
        return root
    }

    private func alpha(_ image: CGImage, x: Int, row: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - row), width: CGFloat(image.width), height: CGFloat(image.height)))
        return pixel[3]
    }

    func testAMaskedSublayerKeepsItsMaskInTheGhostSnapshot() throws {
        let root = tree(maskRect: CGRect(x: 0, y: 0, width: 10, height: 10), flipped: false)
        XCTAssertTrue(ChatLoomLayerSnapshot.containsMask(root))
        let image = try XCTUnwrap(ChatLoomLayerSnapshot.image(of: root))
        XCTAssertEqual(alpha(image, x: 4, row: 5), 255)
        XCTAssertEqual(alpha(image, x: 15, row: 5), 0)
    }

    func testAGeometryFlippedOwnerFlipsItsMaskInTheGhostSnapshot() throws {
        let plain = try XCTUnwrap(ChatLoomLayerSnapshot.image(of: tree(maskRect: CGRect(x: 0, y: 0, width: 20, height: 5), flipped: false)))
        XCTAssertEqual(alpha(plain, x: 10, row: 8), 255)
        XCTAssertEqual(alpha(plain, x: 10, row: 1), 0)
        let flipped = try XCTUnwrap(ChatLoomLayerSnapshot.image(of: tree(maskRect: CGRect(x: 0, y: 0, width: 20, height: 5), flipped: true)))
        XCTAssertEqual(alpha(flipped, x: 10, row: 1), 255)
        XCTAssertEqual(alpha(flipped, x: 10, row: 8), 0)
    }
}
