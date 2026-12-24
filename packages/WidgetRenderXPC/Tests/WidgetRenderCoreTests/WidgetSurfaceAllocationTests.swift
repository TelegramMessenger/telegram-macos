import XCTest
@_spi(WidgetRenderXPC) import WidgetRenderContract

final class WidgetSurfaceAllocationTests: XCTestCase {
    private final class Other: StageTestFrame {}

    func testAdmissionKeepsTheOriginalMetadata() throws {
        let surface = StageTestFrame(4096, 16384)
        let held = try XCTUnwrap(WidgetSurfaceAllocation(surface, received: true))
        surface.width = 0
        XCTAssertTrue(held.surface === surface)
        XCTAssertEqual(held.width, 4096)
        XCTAssertEqual(held.bytes, 256 << 20)
        XCTAssertEqual(surface.reads, 1)
        XCTAssertNil(WidgetSurfaceAllocation(surface, received: true))
        XCTAssertEqual(surface.changes, ["clear", "sRGB"])
    }

    func testOnlySinglePlaneBGRAIsAccepted() {
        let surface = StageTestFrame(4096, 16384)
        surface.planeCount = 1
        XCTAssertNil(WidgetSurfaceAllocation(surface))
        surface.planeCount = 0
        surface.bytesPerElement = 2
        XCTAssertNil(WidgetSurfaceAllocation(surface))
        surface.bytesPerElement = 4
        surface.pixelFormat = 0
        XCTAssertFalse(WidgetSurfaceAllocation.acceptable(surface))
    }

    func testDifferentStorageTypesShareTheLimitUntilReleased() throws {
        let surface = StageTestFrame(4096, 16384)
        var held = try [XCTUnwrap(WidgetSurfaceAllocation(surface)), XCTUnwrap(WidgetSurfaceAllocation(surface))]
        let other = Other(4096, 16384)
        XCTAssertTrue(WidgetSurfaceAllocation.acceptable(other))
        XCTAssertNil(WidgetSurfaceAllocation(other))
        XCTAssertTrue(other.changes.isEmpty)
        held.removeLast()
        XCTAssertNotNil(WidgetSurfaceAllocation(other))
        XCTAssertEqual(other.changes, ["sRGB"])
    }

    func testSnapshotRoundsUpAndRequiresTheEntireDocumentWithinOnePoint() throws {
        let surface = StageTestFrame(4096, 16384)
        surface.width = 300
        surface.height = 200
        surface.bytesPerRow = 1280
        let allocation = try XCTUnwrap(WidgetSurfaceAllocation(surface))
        func rows(_ height: Double, top: Double = 0) -> Int? {
            guard let geometry = WidgetFrameGeometry(width: 150, height: height, top: top, pixelWidth: 300, pixelHeight: 200) else { return nil }
            return WidgetSnapshotLayout(allocation, geometry: geometry)?.rows
        }
        XCTAssertEqual(rows(0.1), 1)
        XCTAssertEqual(rows(10.25), 21)
        XCTAssertEqual(rows(101), 200)
        XCTAssertNil(rows(101.0.nextUp))
        XCTAssertNil(rows(100, top: 0.25))
    }

    func testSnapshotLimitsIncludeRowPaddingAndUseAdmittedMetadata() throws {
        let buffer = StageTestFrame(4096, 16384)
        buffer.height = 2048
        buffer.width = 2048
        let frame = try XCTUnwrap(WidgetFrameGeometry(width: 2048, height: 2048, top: 0, pixelWidth: 2048, pixelHeight: 2048))
        buffer.bytesPerRow = 8192
        let exact = try XCTUnwrap(WidgetSurfaceAllocation(buffer))
        buffer.bytesPerRow += 1
        let padded = try XCTUnwrap(WidgetSurfaceAllocation(buffer))
        XCTAssertEqual(WidgetSnapshotLayout(exact, geometry: frame)?.byteCount, 16 << 20)
        XCTAssertNil(WidgetSnapshotLayout(padded, geometry: frame))
        buffer.width += 1
        buffer.bytesPerRow = buffer.width * 4
        let wide = try XCTUnwrap(WidgetSurfaceAllocation(buffer))
        let larger = try XCTUnwrap(WidgetFrameGeometry(width: 2049, height: 2048, top: 0, pixelWidth: 2049, pixelHeight: 2048))
        XCTAssertNil(WidgetSnapshotLayout(wide, geometry: larger))
        XCTAssertEqual(buffer.reads, 3)
    }
}
