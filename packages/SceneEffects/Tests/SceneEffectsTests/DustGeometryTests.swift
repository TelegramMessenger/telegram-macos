import XCTest
import SceneSimulation
@testable import SceneEffects

final class DustGeometryTests: XCTestCase {
    func testFractionalCellsCoverPanelAndRespectLimit() throws {
        let grid = try XCTUnwrap(DustGrid(size: CGSize(width: 101, height: 50), block: 1.25, limit: 5000))
        XCTAssertEqual(grid.resolution, SIMD2<UInt32>(81, 40))
        let large = try XCTUnwrap(DustGrid(size: CGSize(width: 16384, height: 8192), block: 1, limit: 480_000))
        XCTAssertLessThanOrEqual(large.count, 480_000)
        XCTAssertGreaterThanOrEqual(CGFloat(large.columns) * large.block, 16384)
        XCTAssertGreaterThanOrEqual(CGFloat(large.rows) * large.block, 8192)
        XCTAssertNil(DustGrid(size: .zero, block: 1, limit: 10))
        XCTAssertNil(DustGrid(size: CGSize(width: 2, height: 1), block: .nan, limit: 10))
    }

    func testReducedMotionFade() {
        XCTAssertEqual(DustClock.fade(elapsed: 0.1, particles: false), 0.5)
        XCTAssertEqual(DustClock.fade(elapsed: 0.39, particles: true), 0.5)
        XCTAssertEqual(DustClock.fade(elapsed: 0.78, particles: true), 0)
    }
}
