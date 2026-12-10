import XCTest
import AppKit
import IOSurface
import CoreVideo
@testable import WidgetRenderXPC

final class SurfaceAdmissionTests: XCTestCase {
    private final class MetadataSurface: IOSurface, @unchecked Sendable {
        let row: Int
        let length: Int
        let rows: Int
        private var bytes: UnsafeMutableRawPointer?
        var allocationReads = 0
        init(row: Int = 128, length: Int = 4096, rows: Int = 32) { self.row = row; self.length = length; self.rows = rows; super.init() }
        required init?(coder: NSCoder) { nil }
        override var width: Int { 32 }
        override var height: Int { rows }
        override var baseAddress: UnsafeMutableRawPointer {
            if let bytes { return bytes }
            let made = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 16)
            made.initializeMemory(as: UInt8.self, repeating: 0, count: length)
            bytes = made
            return made
        }
        override func lock(options: IOSurfaceLockOptions, seed: UnsafeMutablePointer<UInt32>?) -> kern_return_t { KERN_SUCCESS }
        override func unlock(options: IOSurfaceLockOptions, seed: UnsafeMutablePointer<UInt32>?) -> kern_return_t { KERN_SUCCESS }
        deinit { bytes?.deallocate() }
        override var allocationSize: Int { allocationReads += 1; return length }
        override var bytesPerRow: Int { row }
        override var bytesPerElement: Int { 4 }
        override var pixelFormat: OSType { kCVPixelFormatType_32BGRA }
        override var planeCount: Int { 0 }
        override func removeAllAttachments() {}
        override func setAttachment(_ anObject: any Sendable, forKey key: String) {}
    }

    func testAggregateSurfaceBudgetIsReleasedWithItsLeases() throws {
        let surface = MetadataSurface(length: 1 << 20, rows: 8192)
        var leases: [WidgetSurfaceAllocation] = []
        for _ in 0 ..< 512 { leases.append(try XCTUnwrap(WidgetSurfaceAllocation(surface))) }
        XCTAssertNil(WidgetSurfaceAllocation(surface))
        leases.removeLast()
        XCTAssertNotNil(WidgetSurfaceAllocation(surface))
        leases.removeAll()
    }

    func testServiceValuesOnADeliveredSurfaceGiveWayToTheAppColorSpace() throws {
        _ = NSApplication.shared
        let listener = NSXPCListener.anonymous()
        listener.resume()
        defer { listener.invalidate() }
        let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: listener.endpoint), theme: "light", width: 32, selectsTextByDefault: false)
        defer { renderer.destroy() }
        let surface = try XCTUnwrap(IOSurface(properties: [.width: 32, .height: 16, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]))
        let hostile = Data(repeating: 0x41, count: 4096) as CFData
        IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile)
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
        IOSurfaceSetValue(surface, "IOSurfaceGammaLevel" as CFString, 4.0 as CFNumber)
        renderer.receiver.surface(0, surface: surface)
        XCTAssertNil(IOSurfaceCopyValue(surface, kIOSurfaceICCProfile))
        XCTAssertNil(IOSurfaceCopyValue(surface, "IOSurfaceGammaLevel" as CFString))
        let space = try XCTUnwrap(IOSurfaceCopyValue(surface, kIOSurfaceColorSpace))
        XCTAssertTrue(CFEqual(space, try XCTUnwrap(WidgetSurfaceColor.sRGB)))
        renderer.receiver.frame(1, slot: 0, width: 32, height: 16, top: 0, sizes: 0)
        let deadline = Date().addingTimeInterval(1)
        while renderer.framesShown == 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertEqual(renderer.framesShown, 1)
    }

    func testSnapshotBudgetIncludesPaddedRows() throws {
        _ = NSApplication.shared
        let listener = NSXPCListener.anonymous()
        listener.resume()
        defer { listener.invalidate() }
        let renderer = RemoteWidgetRenderer(connection: NSXPCConnection(listenerEndpoint: listener.endpoint), theme: "light", width: 32, selectsTextByDefault: false)
        defer { renderer.destroy() }
        let surface = MetadataSurface(row: 4096, length: 64 << 20, rows: 16384)
        renderer.receiver.surface(0, surface: surface)
        renderer.receiver.frame(1, slot: 0, width: 32, height: 16384, top: 0, sizes: 0)
        let deadline = Date().addingTimeInterval(1)
        while renderer.framesShown == 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertEqual(renderer.framesShown, 1)
        XCTAssertNil(renderer.snapshot())
    }

    func testSurfaceMetadataIsSnapshottedBeforeAdmission() throws {
        let surface = MetadataSurface()
        let allocation = try XCTUnwrap(WidgetSurfaceAllocation(surface))
        XCTAssertTrue(allocation.surface === surface)
        XCTAssertEqual(surface.allocationReads, 1)
        XCTAssertFalse(RemoteWidgetRenderer.acceptable(MetadataSurface(row: 65536, length: 2 << 20)))
        XCTAssertFalse(RemoteWidgetRenderer.acceptable(MetadataSurface(length: 1 << 20)))
    }

    func testPixelConversionRejectsUnrepresentableAndExcessiveGeometry() {
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: .infinity, height: 100, scale: 2))
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: 1e300, height: 100, scale: 2))
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: 300, height: .nan, scale: 2))
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: 300, height: 100, scale: 1e300))
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: 300, height: 100, scale: 0))
        XCTAssertEqual(WidgetSurfaceLayout.pixelSize(width: 300.5, height: 200.5, scale: 2)?.width, 601)
        XCTAssertEqual(WidgetSurfaceLayout.pixelSize(width: 300.5, height: 200.5, scale: 2)?.height, 401)
    }

    func testCheckedGeometryAndPaddingLimits() {
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: Int.max, height: Int.max, stride: Int.max, allocation: Int.max))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 16, height: 16, stride: 65536, allocation: 1 << 20))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 16, height: 16, stride: 64, allocation: 1 << 20))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 16385, height: 1, stride: 65540, allocation: 65540))
        XCTAssertTrue(WidgetSurfaceLayout.acceptable(width: 301, height: 201, stride: 1280, allocation: 258048))
        XCTAssertTrue(WidgetSurfaceLayout.acceptable(width: 4096, height: 16384))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: Int.max, height: 2))
    }

    func testDisproportionateStrideAndAllocationAreRejected() throws {
        guard let surface = IOSurface(properties: [
            .width: 16,
            .height: 16,
            .bytesPerElement: 4,
            .pixelFormat: kCVPixelFormatType_32BGRA,
            .bytesPerRow: 65536,
            .allocSize: 1 << 20,
        ]) else { throw XCTSkip("IOSurface allocation is unavailable in this session") }
        XCTAssertFalse(RemoteWidgetRenderer.acceptable(surface))
    }

    func testNormalAlignedSurfaceIsAccepted() throws {
        guard let surface = IOSurface(properties: [
            .width: 301,
            .height: 201,
            .bytesPerElement: 4,
            .pixelFormat: kCVPixelFormatType_32BGRA,
        ]) else { throw XCTSkip("IOSurface allocation is unavailable in this session") }
        XCTAssertTrue(RemoteWidgetRenderer.acceptable(surface))
    }
}
