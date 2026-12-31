import Foundation
import PhotoEditing
import XCTest

final class PhotoCutTests: XCTestCase {
    private let turns: [PhotoCut.Turn?] = [nil, .right, .down, .left]

    private func channels(_ first: UInt8) -> [UInt8] { [first, first + 50, first + 100, first + 150] }

    private func picture(_ width: Int, _ height: Int) -> [UInt8] {
        (0 ..< UInt8(width * height)).flatMap(channels)
    }

    private func drawn(_ cut: PhotoCut, _ source: [UInt8], _ width: Int, _ height: Int) -> [UInt8]? {
        guard let back = cut.transform.inverted() else { return nil }
        var pixels: [UInt8] = []
        for row in 0 ..< cut.rows {
            for column in 0 ..< cut.columns {
                let point = back.transform(CGPoint(x: cut.frame.minX + CGFloat(column) + 0.5, y: cut.frame.maxY - CGFloat(row) - 0.5))
                guard let x = Int(exactly: point.x - 0.5), let y = Int(exactly: CGFloat(height) - 0.5 - point.y), (0 ..< width).contains(x), (0 ..< height).contains(y) else { return nil }
                pixels += source[(y * width + x) * 4 ..< (y * width + x + 1) * 4]
            }
        }
        return pixels
    }

    private func expected(_ source: [UInt8], _ width: Int, _ height: Int, _ turn: PhotoCut.Turn?, _ isMirrored: Bool, _ part: CGRect) -> [UInt8] {
        var pixels: [UInt8] = []
        for row in Int(part.minY) ..< Int(part.maxY) {
            for shown in Int(part.minX) ..< Int(part.maxX) {
                let column = isMirrored ? (turn == .right || turn == .left ? height : width) - 1 - shown : shown
                let (x, y) = switch turn { case nil: (column, row); case .right?: (width - 1 - row, column); case .down?: (width - 1 - column, height - 1 - row); case .left?: (row, height - 1 - column) }
                pixels += source[(y * width + x) * 4 ..< (y * width + x + 1) * 4]
            }
        }
        return pixels
    }

    private func shown(_ turn: PhotoCut.Turn?, _ isMirrored: Bool, _ crop: CGRect? = nil) -> [UInt8]? {
        guard let cut = PhotoCut(width: 3, height: 2, turn: turn, isMirrored: isMirrored, crop: crop), let part = drawn(cut, picture(3, 2), 3, 2) else { return nil }
        XCTAssertEqual(part.count, cut.columns * cut.rows * 4)
        let first = stride(from: 0, to: part.count, by: 4).map { part[$0] }
        XCTAssertEqual(part, first.flatMap(channels))
        return first + [UInt8(cut.columns)]
    }

    func testEveryTurnKeepsThePixels() {
        XCTAssertEqual(shown(nil, false), [0, 1, 2, 3, 4, 5, 3])
        XCTAssertEqual(shown(nil, true), [2, 1, 0, 5, 4, 3, 3])
        XCTAssertEqual(shown(.right, false), [2, 5, 1, 4, 0, 3, 2])
        XCTAssertEqual(shown(.right, true), [5, 2, 4, 1, 3, 0, 2])
        XCTAssertEqual(shown(.down, false), [5, 4, 3, 2, 1, 0, 3])
        XCTAssertEqual(shown(.down, true), [3, 4, 5, 0, 1, 2, 3])
        XCTAssertEqual(shown(.left, false), [3, 0, 4, 1, 5, 2, 2])
        XCTAssertEqual(shown(.left, true), [0, 3, 1, 4, 2, 5, 2])
    }

    func testTheCropIsAPartOfTheTurnedPicture() {
        XCTAssertEqual(shown(nil, false, CGRect(x: 1, y: 0, width: 2, height: 2)), [1, 2, 4, 5, 2])
        XCTAssertEqual(shown(.right, false, CGRect(x: 0, y: 1, width: 2, height: 2)), [1, 4, 0, 3, 2])
        XCTAssertEqual(shown(.left, true, CGRect(x: 1, y: 2, width: 1, height: 1)), [5, 1])
        XCTAssertEqual(shown(nil, false, CGRect(x: 1.2, y: 0.4, width: 0.6, height: 0.2)), [1, 1])
        XCTAssertEqual(shown(nil, false, CGRect(x: 0.5, y: 0, width: 1, height: 1)), [0, 1, 2])
    }

    func testACropOutsideThePictureIsRefused() {
        let infinity = CGFloat.infinity
        for crop in [CGRect(x: 2, y: 0, width: 2, height: 2), CGRect(x: 0, y: 1, width: 1, height: 2), CGRect(x: -1, y: 0, width: 2, height: 2),
                     CGRect(x: 0, y: -0.1, width: 1, height: 1), CGRect(x: 0, y: 0, width: 0, height: 1), CGRect(x: 0, y: 0, width: 3.1, height: 1),
                     .zero, .null, CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1), CGRect(x: 0, y: 0, width: CGFloat.nan, height: 1),
                     CGRect(x: 0, y: 0, width: infinity, height: 1), CGRect(x: 1e300, y: 0, width: 1, height: 1)] {
            for turn in turns { XCTAssertNil(PhotoCut(width: 2, height: 2, turn: turn, crop: crop), "\(crop)") }
        }
        XCTAssertNil(PhotoCut(width: 3, height: 2, turn: .right, crop: CGRect(x: 0, y: 0, width: 3, height: 2)))
        XCTAssertNotNil(PhotoCut(width: 3, height: 2, turn: .right, crop: CGRect(x: 0, y: 0, width: 2, height: 3)))
    }

    func testAPictureWithoutPixelsOrWithTheWrongSizeIsRefused() {
        for (width, height) in [(0, 1), (1, 0), (-1, -1), (Int.max, 1), (Int.max / 4, 2)] { XCTAssertNil(PhotoCut(width: width, height: height)) }
    }

    func testDrawingWithTheTransformShowsTheSamePixels() throws {
        let width = 5, height = 3, source = picture(width, height)
        for turn in turns {
            for isMirrored in [false, true] {
                let isTurned = turn == .right || turn == .left, full = isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
                for crop in [nil, CGRect(x: 1, y: 2, width: 2, height: 1), CGRect(x: 0, y: 1, width: full.width, height: 2)] {
                    let name = "\(String(describing: turn)) \(isMirrored) \(String(describing: crop))", part = crop ?? CGRect(origin: .zero, size: full)
                    let cut = try XCTUnwrap(PhotoCut(width: width, height: height, turn: turn, isMirrored: isMirrored, crop: crop), name)
                    XCTAssertEqual(cut.fullSize, full, name)
                    XCTAssertEqual(cut.frame, CGRect(x: part.minX, y: full.height - part.maxY, width: part.width, height: part.height), name)
                    XCTAssertEqual(cut.frame.size, CGSize(width: cut.columns, height: cut.rows), name)
                    XCTAssertEqual(drawn(cut, source, width, height), expected(source, width, height, turn, isMirrored, part), name)
                }
            }
        }
    }

    func testTheSelectionIsScaledToThePictureAndStaysInside() {
        let shown = CGSize(width: 300, height: 200), size = CGSize(width: 600, height: 800)
        XCTAssertEqual(PhotoCut.crop(CGRect(x: 30, y: 20, width: 150, height: 100), from: shown, to: size), CGRect(x: 60, y: 80, width: 300, height: 400))
        XCTAssertEqual(PhotoCut.crop(CGRect(x: -30, y: 150, width: 100, height: 100), from: shown, to: size), CGRect(x: 0, y: 600, width: 140, height: 200))
        for selection in [CGRect.zero, .null, .infinite, CGRect(x: 300, y: 0, width: 10, height: 10), CGRect(x: 0, y: 0, width: CGFloat.nan, height: 1)] {
            XCTAssertNil(PhotoCut.crop(selection, from: shown, to: size), "\(selection)")
        }
        XCTAssertNil(PhotoCut.crop(CGRect(x: 0, y: 0, width: 1, height: 1), from: .zero, to: size))
        XCTAssertNil(PhotoCut.crop(CGRect(x: 0, y: 0, width: 1, height: 1), from: shown, to: .zero))
        XCTAssertNil(PhotoCut.crop(CGRect(x: 0, y: 0, width: 1, height: 1), from: CGSize(width: 1e-300, height: 1), to: CGSize(width: 1e300, height: 1)))
    }
}
