import MapKit
@testable import PlatformMac
import XCTest

final class MacMapSnapshotsTests: XCTestCase {
    func testProviderUsesNativeSnapshotsThroughTheServiceProtocol() {
        let services = MacPlatform.makePlatformServices()
        XCTAssertTrue(services.mapSnapshots is MacMapSnapshots)
    }

    func testSnapshotOptionsPreserveLocationPreviewStyle() throws {
        let size = CGSize(width: 641, height: 264)
        let request = try XCTUnwrap(PlatformMapSnapshotRequest(latitude: 25.2, longitude: 55.27, span: 0.003, size: size))
        let options = MacMapSnapshots.options(for: request)
        XCTAssertEqual(options.region.center.latitude, request.latitude, accuracy: 1e-8)
        XCTAssertEqual(options.region.center.longitude, request.longitude, accuracy: 1e-8)
        XCTAssertEqual(options.region.span.latitudeDelta, request.span, accuracy: 1e-8)
        XCTAssertEqual(options.region.span.longitudeDelta, request.span, accuracy: 1e-8)
        XCTAssertEqual(options.size, size)
        XCTAssertEqual(options.mapType, .standard)
        XCTAssertFalse(options.showsPointsOfInterest)
        XCTAssertTrue(options.showsBuildings)
    }

    func testSnapshotEncodesJPEG() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: NSSize(width: 8, height: 8))
        let jpeg = try XCTUnwrap(MacMapSnapshots.jpegData(image))
        XCTAssertGreaterThan(jpeg.count, 2)
        XCTAssertEqual(Array(jpeg.prefix(2)), [0xFF, 0xD8])
    }
}
