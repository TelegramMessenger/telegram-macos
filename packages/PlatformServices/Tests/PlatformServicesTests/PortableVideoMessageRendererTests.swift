import Foundation
@testable import PlatformServices
import XCTest

final class PortableVideoMessageRendererTests: XCTestCase {
    private func frame(_ width: Int, _ height: Int, look: PlatformVideoFrame.Look = .init(), luma: (Int, Int) -> UInt8, chroma: (Int, Int) -> (UInt8, UInt8) = { _, _ in (128, 128) }) throws -> PlatformVideoFrame {
        let (columns, rows) = ((width + 1) / 2, (height + 1) / 2)
        let pairs = (0 ..< columns * rows).map { chroma($0 % columns, $0 / columns) }
        return try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: look, planes: (0 ..< width * height).map { luma($0 % width, $0 / width) } + pairs.map(\.0) + pairs.map(\.1)))
    }

    private func upright(_ frame: PlatformVideoFrame, _ column: Int, _ row: Int) -> UInt8 {
        let (x, y): (Int, Int) = switch frame.look.turn {
        case .none: (column, row)
        case .quarter: (row, frame.height - 1 - column)
        case .half: (frame.width - 1 - column, frame.height - 1 - row)
        case .threeQuarters: (frame.width - 1 - row, column)
        }
        return frame.planes[y * frame.width + x]
    }

    func testACameraMayTurnButNotChangeItsColors() throws {
        let camera = try frame(64, 48) { _, _ in 100 }, renderer = try XCTUnwrap(PortableVideoMessageRenderer(camera, side: 32, decoration: nil))
        XCTAssertNotNil(renderer.render(try frame(48, 64, look: .init(turn: .quarter)) { _, _ in 100 }, decorationFrame: 0))
        XCTAssertNil(renderer.render(try frame(64, 48, look: .init(matrix: .bt601)) { _, _ in 100 }, decorationFrame: 0))
        XCTAssertNil(renderer.render(try frame(64, 48, look: .init(isFullRange: true)) { _, _ in 100 }, decorationFrame: 0))
        XCTAssertNil(PortableVideoMessageRenderer(try frame(64, 8) { _, _ in 100 }, side: 32, decoration: nil))
    }

    func testAMirroredFrameShowsTheOtherSide() throws {
        for turn in [PlatformVideoFrame.Turn.none, .quarter, .half, .threeQuarters] {
            let camera = try frame(9, 6, look: .init(turn: turn), luma: { UInt8($0 * 10 + $1) }, chroma: { (UInt8($0), UInt8(100 + $1)) })
            let mirrored = try XCTUnwrap(camera.mirrored), size = camera.displaySize
            XCTAssertEqual(mirrored.displaySize, size)
            for row in 0 ..< Int(size.height) {
                for column in 0 ..< Int(size.width) { XCTAssertEqual(upright(mirrored, column, row), upright(camera, Int(size.width) - 1 - column, row)) }
            }
            XCTAssertEqual(mirrored.mirrored, camera)
            XCTAssertEqual(mirrored.planes[54 ..< 59], [4, 3, 2, 1, 0])
            XCTAssertEqual(mirrored.planes[69 ..< 74], [100, 100, 100, 100, 100])
        }
    }
}
