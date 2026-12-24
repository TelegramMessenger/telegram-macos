import XCTest
@_spi(WidgetRenderXPC) import WidgetRenderContract

final class WidgetSurfaceAllocationTests: XCTestCase {
    private final class Buffer<Tag>: WidgetSurfaceStorage {
        var width = 4096
        var height = 16384
        var bytesPerRow = 16384
        var pixelFormat = WidgetSurfaceLayout.bgraPixelFormat
        var bytesPerElement = 4
        var planeCount = 0
        var reads = 0
        var changes: [String] = []
        func removeAllAttachments() { changes.append("clear") }
        func setWidgetSRGB() { changes.append("sRGB") }
        var allocationSize: Int {
            reads += 1
            return bytesPerRow * height
        }
    }

    func testAdmissionKeepsTheOriginalMetadata() throws {
        let surface = Buffer<Int>()
        let held = try XCTUnwrap(RetainedWidgetSurface(surface, received: true))
        surface.width = 0
        XCTAssertTrue(held.surface === surface)
        XCTAssertEqual(held.width, 4096)
        XCTAssertEqual(held.bytes, 256 << 20)
        XCTAssertEqual(surface.reads, 1)
        XCTAssertNil(RetainedWidgetSurface(surface, received: true))
        XCTAssertEqual(surface.changes, ["clear", "sRGB"])
    }

    func testOnlySinglePlaneBGRAIsAccepted() {
        let surface = Buffer<Int>()
        surface.planeCount = 1
        XCTAssertNil(RetainedWidgetSurface(surface))
        surface.planeCount = 0
        surface.bytesPerElement = 2
        XCTAssertNil(RetainedWidgetSurface(surface))
        surface.bytesPerElement = 4
        surface.pixelFormat = 0
        XCTAssertFalse(RetainedWidgetSurface.acceptable(surface))
    }

    func testDifferentStorageTypesShareTheLimitUntilReleased() throws {
        let surface = Buffer<Int>()
        var held = try [XCTUnwrap(RetainedWidgetSurface(surface)), XCTUnwrap(RetainedWidgetSurface(surface))]
        let other = Buffer<Float>()
        XCTAssertTrue(RetainedWidgetSurface.acceptable(other))
        XCTAssertNil(RetainedWidgetSurface(other))
        XCTAssertTrue(other.changes.isEmpty)
        held.removeLast()
        XCTAssertNotNil(RetainedWidgetSurface(other))
        XCTAssertEqual(other.changes, ["sRGB"])
    }

    func testSnapshotRoundsUpAndRequiresTheEntireDocumentWithinOnePoint() throws {
        let surface = Buffer<Int>()
        surface.width = 300
        surface.height = 200
        surface.bytesPerRow = 1280
        let allocation = try XCTUnwrap(RetainedWidgetSurface(surface))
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
        let buffer = Buffer<Int>()
        buffer.height = 2048
        buffer.width = 2048
        let frame = try XCTUnwrap(WidgetFrameGeometry(width: 2048, height: 2048, top: 0, pixelWidth: 2048, pixelHeight: 2048))
        buffer.bytesPerRow = 8192
        let exact = try XCTUnwrap(RetainedWidgetSurface(buffer))
        buffer.bytesPerRow += 1
        let padded = try XCTUnwrap(RetainedWidgetSurface(buffer))
        XCTAssertEqual(WidgetSnapshotLayout(exact, geometry: frame)?.byteCount, 16 << 20)
        XCTAssertNil(WidgetSnapshotLayout(padded, geometry: frame))
        buffer.width += 1
        buffer.bytesPerRow = buffer.width * 4
        let wide = try XCTUnwrap(RetainedWidgetSurface(buffer))
        let larger = try XCTUnwrap(WidgetFrameGeometry(width: 2049, height: 2048, top: 0, pixelWidth: 2049, pixelHeight: 2048))
        XCTAssertNil(WidgetSnapshotLayout(wide, geometry: larger))
        XCTAssertEqual(buffer.reads, 3)
    }
}
