import XCTest
import SceneSimulation
@testable import SceneEffectsCore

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

    func testBatchAdmissionAndExpiry() {
        var batch = DustBatch<Int>()
        let full = CGRect(x: 0, y: 0, width: 2048, height: 2048)
        XCTAssertFalse(batch.add(frame: full, reduced: true) { XCTFail(); return 1 })
        XCTAssertFalse(batch.add(frame: full, reduced: false) { nil })
        XCTAssertTrue(batch.add(frame: full, reduced: false) { 1 })
        XCTAssertFalse(batch.add(frame: full, reduced: false) { XCTFail(); return 2 })
        XCTAssertFalse(batch.advance(now: 0, fallback: 0.1, speed: 1, reduced: false))
        XCTAssertEqual(batch.items[0].phase, 0.45, accuracy: 0.00001)
        XCTAssertEqual(batch.takeStep(), 0.2)
        XCTAssertEqual(batch.takeStep(), 0)
        XCTAssertTrue(batch.advance(now: 0.1, fallback: 0, speed: 30, reduced: false))
        XCTAssertTrue(batch.add(frame: full, reduced: false) { 2 })
        XCTAssertTrue(batch.advance(now: 0.2, fallback: 0, speed: 1, reduced: true))
        XCTAssertFalse(batch.advance(now: 0.3, fallback: 0, speed: 1, reduced: true))
    }

    func testItemLimitAndIndependentAges() {
        var batch = DustBatch<Int>()
        let pixel = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertTrue(batch.add(frame: pixel, reduced: false) { 0 })
        XCTAssertFalse(batch.advance(now: 0, fallback: 0.1, speed: 25, reduced: false))
        for i in 1..<128 { XCTAssertTrue(batch.add(frame: pixel, reduced: false) { i }) }
        XCTAssertFalse(batch.add(frame: pixel, reduced: false) { XCTFail(); return 128 })
        XCTAssertFalse(batch.advance(now: 0.1, fallback: 0, speed: 2, reduced: false))
        XCTAssertEqual(batch.items.map { $0.resource }, Array(1..<128))
        XCTAssertTrue(batch.add(frame: pixel, reduced: false) { 128 })
        XCTAssertTrue(batch.advance(now: 0.2, fallback: 0, speed: .nan, reduced: false))
    }

    func testSurfaceLimitsAndFlippedPlacement() throws {
        let surface = try XCTUnwrap(DustSurface(CGSize(width: 100, height: 200)))
        XCTAssertEqual(surface.width, 300)
        XCTAssertEqual(surface.height, 600)
        let frame = CGRect(x: 25, y: 50, width: 50, height: 50)
        let target = CGRect(x: 2, y: 4, width: 8, height: 16)
        XCTAssertEqual(surface.rect(for: frame, in: target), SIMD4(4, 12, 4, 4))
        let thin = try XCTUnwrap(DustSurface(CGSize(width: 0.1, height: 65536)))
        XCTAssertEqual(thin.width, 1)
        XCTAssertEqual(thin.height, 16384)
        XCTAssertNil(DustSurface(CGSize(width: CGFloat.infinity, height: 1)))
        XCTAssertNil(DustSurface(.zero))
    }
}
