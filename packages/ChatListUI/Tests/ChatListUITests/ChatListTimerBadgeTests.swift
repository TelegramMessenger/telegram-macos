import AppKit
import XCTest
@testable import ChatListUI

final class ChatListTimerBadgeTests: XCTestCase {
    private func rgbaBytes(_ image: CGImage) throws -> [UInt8] {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try XCTUnwrap(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }

    private func fnv1a(_ bytes: [UInt8]) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in bytes {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    private func makeTestAvatar() throws -> CGImage {
        let width = 32
        let height = 32
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo))
        context.setFillColor(NSColor(srgbRed: 0.2, green: 0.55, blue: 0.9, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 32))
        context.setFillColor(NSColor(srgbRed: 0.9, green: 0.35, blue: 0.25, alpha: 1).cgColor)
        context.fill(CGRect(x: 16, y: 0, width: 16, height: 32))
        return try XCTUnwrap(context.makeImage())
    }

    func testInvalidSizesReturnNil() {
        XCTAssertNil(ChatListTimerBadge.render(content: .color(.white), size: .zero, text: "5m", scale: 2))
        XCTAssertNil(ChatListTimerBadge.render(content: .color(.white), size: CGSize(width: 0, height: 24), text: "5m", scale: 2))
        XCTAssertNil(ChatListTimerBadge.render(content: .color(.white), size: CGSize(width: 24, height: -1), text: "5m", scale: 2))
    }

    func testColorAndImageBadgesProduceCircularScaledOutputAndDeterminism() throws {
        let blue = try XCTUnwrap(ChatListTimerBadge.render(content: .color(NSColor(srgbRed: 0.15, green: 0.45, blue: 0.85, alpha: 1)), size: CGSize(width: 24, height: 24), text: "5m", scale: 2))
        let blueAgain = try XCTUnwrap(ChatListTimerBadge.render(content: .color(NSColor(srgbRed: 0.15, green: 0.45, blue: 0.85, alpha: 1)), size: CGSize(width: 24, height: 24), text: "5m", scale: 2))
        XCTAssertEqual(blue.width, 48)
        XCTAssertEqual(blue.height, 48)
        let blueBytes = try rgbaBytes(blue)
        XCTAssertEqual(blueBytes, try rgbaBytes(blueAgain))
        XCTAssertEqual(blueBytes[3], 0)
        XCTAssertGreaterThan(blueBytes[(24 * 48 + 24) * 4 + 3], 200)

        let longText = try XCTUnwrap(ChatListTimerBadge.render(content: .color(NSColor(srgbRed: 0.8, green: 0.2, blue: 0.3, alpha: 1)), size: CGSize(width: 24, height: 24), text: "999d", scale: 1))
        XCTAssertEqual(longText.width, 24)
        XCTAssertEqual(longText.height, 24)
        let longBytes = try rgbaBytes(longText)
        XCTAssertEqual(longBytes[3], 0)

        let avatar = try makeTestAvatar()
        let photo = try XCTUnwrap(ChatListTimerBadge.render(content: .image(avatar), size: CGSize(width: 30, height: 30), text: "1h", scale: 2))
        XCTAssertEqual(photo.width, 60)
        XCTAssertEqual(photo.height, 60)
        let photoBytes = try rgbaBytes(photo)
        XCTAssertNotEqual(fnv1a(blueBytes), fnv1a(photoBytes))
        print(String(format: "ChatListTimerBadgeDigests blue=%016llx long=%016llx photo=%016llx", fnv1a(blueBytes), fnv1a(longBytes), fnv1a(photoBytes)))
    }
}
