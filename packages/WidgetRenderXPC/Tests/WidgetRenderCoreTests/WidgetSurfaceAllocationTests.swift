import XCTest
import WidgetRenderContract

final class WidgetSurfaceAllocationTests: XCTestCase {
    private final class Buffer<Tag>: WidgetSurfaceStorage {
        var width = 4096
        let height = 16384
        let bytesPerRow = 16384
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
}
