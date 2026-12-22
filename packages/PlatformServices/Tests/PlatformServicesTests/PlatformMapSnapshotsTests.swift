import PlatformServices
import XCTest

final class PlatformMapSnapshotsTests: XCTestCase {
    private func request(_ latitude: Double = 0, _ longitude: Double = 0, span: Double = 0.003,
                         width: CGFloat = 641, height: CGFloat = 264) -> PlatformMapSnapshotRequest? {
        PlatformMapSnapshotRequest(latitude: latitude, longitude: longitude, span: span, size: CGSize(width: width, height: height))
    }

    func testHeadlessSnapshotsReportUnavailableOnce() throws {
        let services = Platform.headless(windows: HeadlessWindows())
        var calls = 0
        let observation = services.mapSnapshots.jpeg(try XCTUnwrap(request())) { bytes in
            calls += 1
            XCTAssertNil(bytes)
        }
        observation.cancel()
        observation.cancel()
        XCTAssertEqual(calls, 1)
    }

    func testInvalidCoordinatesSpanAndBitmapSizeAreRejected() {
        XCTAssertNotNil(request(-45, 180))
        XCTAssertNil(request(.nan))
        XCTAssertNil(request(91))
        XCTAssertNil(request(0, -.infinity))
        XCTAssertNil(request(0, -181))
        XCTAssertNil(request(span: 0))
        XCTAssertNil(request(span: .infinity))
        XCTAssertNil(request(width: -1))
        XCTAssertNil(request(height: .nan))
        XCTAssertNil(request(width: 8193))
        XCTAssertNil(request(width: 4096, height: 4097))
    }
}
