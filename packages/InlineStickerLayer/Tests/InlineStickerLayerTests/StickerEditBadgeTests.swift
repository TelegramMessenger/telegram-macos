import Foundation
import PlatformServices
import XCTest
@testable import InlineStickerLayer

final class StickerEditBadgeTests: XCTestCase {
    func testBadgeSampleSendsNormalizedColorChannelsToLoom() throws {
        try checkSample(side: 16, expected: ["r": 1, "g": 0.5, "b": 0]) { _, _ in [255, 128, 0, 255] }
    }

    func testBadgeSampleBlendsOnlyTheBadgeAreaOverWhite() throws {
        try checkSample(side: 29, expected: ["r": 191.0 / 255, "g": 159.0 / 255, "b": 127.0 / 255]) { x, y in
            (8 ..< 24).contains(x) && (5 ..< 21).contains(y) ? [64, 32, 0, 128] : [0, 0, 0, 255]
        }
    }

    private func checkSample(side: Int, expected: [String: Double], pixel: (Int, Int) -> [UInt8]) throws {
        var bytes = Data()
        for y in 0 ..< side {
            for x in 0 ..< side { bytes.append(contentsOf: pixel(x, y)) }
        }
        let image = try XCTUnwrap(PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: bytes)))
        guard case let .record(channels)? = stickerEditBadgeSample(image) else { return XCTFail() }
        for (name, value) in expected {
            XCTAssertEqual(try XCTUnwrap(channels[name]?.asDouble), value, accuracy: 0.005, name)
        }
    }
}
