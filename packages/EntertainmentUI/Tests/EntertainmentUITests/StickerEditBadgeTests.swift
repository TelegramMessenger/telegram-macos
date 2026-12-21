import XCTest
import Cocoa
@testable import EntertainmentUI

final class StickerEditBadgeTests: XCTestCase {
    func testBadgeSampleSendsNormalizedColorChannelsToLoom() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = try XCTUnwrap(context.makeImage())
        guard case let .record(channels)? = stickerEditBadgeSample(image) else { return XCTFail() }
        XCTAssertEqual(try XCTUnwrap(channels["r"]?.asDouble), 1, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(channels["g"]?.asDouble), 0.5, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(channels["b"]?.asDouble), 0, accuracy: 0.005)
    }
}
