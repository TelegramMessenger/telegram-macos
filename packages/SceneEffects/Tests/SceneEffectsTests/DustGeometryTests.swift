import XCTest
import SceneSimulation
@testable import SceneEffects

final class DustGeometryTests: XCTestCase {
    func testDissolveHonorsBudgetBeyondSixteenPointBlocks() {
        var style = ThemeDissolveStyle()
        let normal = style.grid(for: CGSize(width: 1280, height: 720))
        XCTAssertEqual(normal.columns, 640)
        XCTAssertEqual(normal.rows, 360)
        style.maxBlocks = 9
        let tiny = style.grid(for: CGSize(width: 300, height: 300))
        XCTAssertEqual(tiny.block, 100)
        XCTAssertEqual(tiny.columns * tiny.rows, 9)
    }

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

    func testComputeAllocationIncludesLastThreadgroupButDrawsOnlyVisibleCells() throws {
        for width in [1, 31, 32, 33, 63, 64, 65] {
            let size = CGSize(width: CGFloat(width) + 0.75, height: 1)
            let allocation = try XCTUnwrap(DustAllocation(size: size, available: 96))
            XCTAssertEqual(allocation.count, width)
            XCTAssertEqual(allocation.bytes, ((width + 31) / 32) * 32 * 20)
            XCTAssertNil(DustAllocation(size: size, available: allocation.slots - 1))
        }
        XCTAssertNil(DustAllocation(size: CGSize(width: 4096, height: 4096), available: .max))
        XCTAssertNil(DustAllocation(size: CGSize(width: CGFloat.infinity, height: 1), available: .max))
    }

    func testClockHandlesPausesAndReducedMotionFade() {
        var clock = DustClock()
        XCTAssertEqual(clock.step(now: 1, fallback: 0.02), 0.02)
        XCTAssertEqual(clock.step(now: 1.01, fallback: 0.02), 0.01, accuracy: 1e-8)
        XCTAssertEqual(clock.step(now: 8, fallback: 0.02), 0.02)
        XCTAssertEqual(clock.step(now: 7, fallback: .nan), 0)
        XCTAssertEqual(DustClock.fade(elapsed: 0.1, particles: false), 0.5)
        XCTAssertEqual(DustClock.fade(elapsed: 0.39, particles: true), 0.5)
        XCTAssertEqual(DustClock.fade(elapsed: 0.78, particles: true), 0)
    }
}
