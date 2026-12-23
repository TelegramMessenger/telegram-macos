import XCTest
@testable import WalletUI

final class StickerOutlineTests: XCTestCase {
    private func outline(_ side: Int, alpha: (Int, Int) -> UInt8) -> [CGPoint]? {
        var bytes = Data([0])
        for y in 0..<side {
            for x in 0..<side { bytes.append(contentsOf: [0, 0, 0, alpha(x, y)]) }
        }
        return StickerOutline.trace(bytes.dropFirst(), side: side)
    }

    func testTopLeftOriginAndTranslucentEdges() throws {
        let path = try XCTUnwrap(outline(8) { x, y in (2..<6).contains(x) && y < 2 ? 80 : 12 })
        XCTAssertEqual(path.count, 4)
        XCTAssertEqual(path.map(\.x).min(), 0.25)
        XCTAssertEqual(path.map(\.x).max(), 0.75)
        XCTAssertEqual(path.map(\.y).min(), 0)
        XCTAssertEqual(path.map(\.y).max(), 0.25)
    }

    func testOuterBoundsWinOverHolesAndSeparateIslands() throws {
        let path = try XCTUnwrap(outline(16) { x, y in
            if x < 7 && y < 7 { return 255 }
            return x >= 8 && (x == 8 || x == 15 || y == 0 || y == 15) ? 255 : 0
        })
        XCTAssertEqual(path.map(\.x).min(), 0.5)
        XCTAssertEqual(path.map(\.x).max(), 1)
        XCTAssertEqual(path.map(\.y).max(), 1)
    }

    func testDiagonalContactDoesNotJoinComponents() throws {
        let path = try XCTUnwrap(outline(8) { x, y in
            (x < 3 && y < 3) || (x >= 3 && y >= 3) ? 255 : 0
        })
        XCTAssertEqual(path.count, 4)
        XCTAssertEqual(path.map(\.x).min(), 0.375)
        XCTAssertEqual(path.map(\.y).min(), 0.375)
    }

    func testKeepsConcavityAndSimplifiesDiagonalSteps() throws {
        let path = try XCTUnwrap(outline(256) { x, y in x <= y && (x < 64 || y >= 192) ? 255 : 0 })
        XCTAssertTrue(path.contains(CGPoint(x: 0.25, y: 0.75)))
        XCTAssertLessThan(path.count, 16)
        XCTAssertTrue(path.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
    }

    func testMalformedAndEmptyMasks() {
        XCTAssertNil(StickerOutline.trace(Data(), side: Int.max))
        XCTAssertNil(StickerOutline.trace(Data(count: 15), side: 2))
        XCTAssertNil(outline(8) { _, _ in 0 })
        XCTAssertEqual(outline(1) { _, _ in 255 }?.count, 4)
    }
}
