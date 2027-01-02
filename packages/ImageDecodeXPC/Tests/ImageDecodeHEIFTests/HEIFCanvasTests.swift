import Foundation
import ImageDecodeHEIF
import XCTest

final class HEIFCanvasTests: XCTestCase {
    private func sample(_ name: String) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Samples/" + name)))
    }

    private func planes(_ tile: HEIFTile) -> HEIFPlanes? {
        let half = (tile.width + 1) / 2, lines = (tile.height + 1) / 2
        return HEIFPlanes(width: tile.width, height: tile.height, chromaWidth: half, chromaHeight: lines, luma: [UInt8](repeating: 200, count: tile.width * tile.height),
                          blue: [UInt8](repeating: 128, count: half * lines), red: [UInt8](repeating: 128, count: half * lines), matrix: 6, isFullRange: true)
    }

    func testBridgePassesFactsPlanesAndCancellation() throws {
        let picture = try XCTUnwrap(HEIFPicture(try sample("p3-turned.heic")))
        XCTAssertEqual([picture.width, picture.height, picture.orientation], [96, 64, 6])
        let drawn = try XCTUnwrap(picture.premultipliedBGRA(width: 12, height: 8, isTurned: false, isCancelled: { false }, decode: planes))
        XCTAssertEqual(drawn.count, 12 * 8 * 4)
        XCTAssertNil(picture.premultipliedBGRA(width: 12, height: 8, isTurned: false, isCancelled: { true }, decode: planes))
        XCTAssertNil(HEIFPlanes(width: 4, height: 4, chromaWidth: 3, chromaHeight: 2, luma: [UInt8](repeating: 0, count: 16), blue: [0], red: [0], matrix: 6, isFullRange: true))
        XCTAssertNil(HEIFPlanes(width: 4, height: 4, chromaWidth: 0, chromaHeight: 0, luma: [0], blue: [], red: [], matrix: 6, isFullRange: true))
    }
}
