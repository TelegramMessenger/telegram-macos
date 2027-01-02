import Foundation
import PhotoEditing
import XCTest

final class PhotoCutTests: XCTestCase {
    func testCutBridgeReturnsTheFoundationGeometry() throws {
        let wide = CGSize(width: 3, height: 2), tall = CGSize(width: 2, height: 3)
        // Unlike the pixel oracles in rust/photo-editing, check the Swift turn and mirror flags and every field of the C answer.
        let cases: [(PhotoCut.Turn?, CGSize, [CGFloat], [CGFloat])] = [
            (nil, wide, [1, 0, 0, 1, 0, 0], [-1, 0, 0, 1, 3, 0]),
            (.right, tall, [0, 1, -1, 0, 2, 0], [0, 1, 1, 0, 0, 0]),
            (.down, wide, [-1, 0, 0, -1, 3, 2], [1, 0, 0, -1, 0, 2]),
            (.left, tall, [0, -1, 1, 0, 0, 3], [0, -1, -1, 0, 2, 3]),
        ]
        let selection = CGRect(x: 1.2, y: 0.1, width: 0.5, height: 1.1)
        for (turn, full, straight, mirrored) in cases {
            for isMirrored in [false, true] {
                for crop in [nil, selection] as [CGRect?] {
                    let name = "\(String(describing: turn)) \(isMirrored) \(String(describing: crop))"
                    let cut = try XCTUnwrap(PhotoCut(width: 3, height: 2, turn: turn, isMirrored: isMirrored, crop: crop), name)
                    let frame = crop == nil ? CGRect(origin: .zero, size: full) : CGRect(x: 1, y: full.height - 2, width: 1, height: 2)
                    XCTAssertEqual(cut.fullSize, full, name)
                    XCTAssertEqual(cut.frame, frame, name)
                    XCTAssertEqual([cut.columns, cut.rows], [Int(frame.width), Int(frame.height)], name)
                    let t = cut.transform
                    XCTAssertEqual([t.m11, t.m12, t.m21, t.m22, t.tX, t.tY], isMirrored ? mirrored : straight, name)
                }
            }
        }
        XCTAssertNil(PhotoCut(width: -1, height: 2))
        XCTAssertNil(PhotoCut(width: Int.max, height: 1))
        XCTAssertNil(PhotoCut(width: 3, height: 2, turn: .right, crop: CGRect(x: 0, y: 0, width: 3, height: 2)))
        XCTAssertNil(PhotoCut(width: 2, height: 2, crop: .null))
        XCTAssertNil(PhotoCut(width: 2, height: 2, crop: CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)))
    }

    func testCropBridgeReturnsTheScaledSelection() {
        let shown = CGSize(width: 300, height: 200), size = CGSize(width: 600, height: 800)
        XCTAssertEqual(PhotoCut.crop(CGRect(x: 30, y: 20, width: 150, height: 100), from: shown, to: size), CGRect(x: 60, y: 80, width: 300, height: 400))
        XCTAssertEqual(PhotoCut.crop(CGRect(x: -30, y: 150, width: 100, height: 100), from: shown, to: size), CGRect(x: 0, y: 600, width: 140, height: 200))
        XCTAssertNil(PhotoCut.crop(.infinite, from: shown, to: size))
        XCTAssertNil(PhotoCut.crop(CGRect(x: 0, y: 0, width: 1, height: 1), from: .zero, to: size))
    }
}
