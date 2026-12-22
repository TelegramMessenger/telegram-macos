import XCTest
@testable import TelegramMedia

final class VideoTrimThumbnailRequestsTests: XCTestCase {
    private let square = CGSize(width: 100, height: 100)

    func testFramesCoverTheStripAndStayWithinTheRequestLimit() throws {
        var requests = VideoTrimThumbnailRequests()
        let landscape = try XCTUnwrap(requests.begin(stripWidth: 400, displaySize: CGSize(width: 1920, height: 1080)) { $0 })
        XCTAssertEqual(landscape.size, CGSize(width: 72, height: 40))
        XCTAssertEqual(landscape.count, 6)
        let portrait = CGSize(width: 10, height: 100)
        let exact = try XCTUnwrap(requests.begin(stripWidth: 1280, displaySize: portrait) { $0 })
        XCTAssertEqual(exact.size.width, 20)
        XCTAssertEqual(exact.count, 64)
        let wider = try XCTUnwrap(requests.begin(stripWidth: 1280.5, displaySize: portrait) { $0 })
        XCTAssertEqual(wider.size.width, 21)
        XCTAssertEqual(wider.count, 61)
    }

    func testRequestsReuseIdenticalPixelSizesButRespectCountAndScreenScale() throws {
        var requests = VideoTrimThumbnailRequests()
        let first = try XCTUnwrap(requests.begin(stripWidth: 400, displaySize: square) { $0 })
        XCTAssertNil(requests.begin(stripWidth: 399, displaySize: square) { $0 })
        let resized = try XCTUnwrap(requests.begin(stripWidth: 401, displaySize: square) { $0 })
        XCTAssertEqual(resized.count, first.count + 1)
        let scaled = try XCTUnwrap(requests.begin(stripWidth: 401, displaySize: square) {
            CGSize(width: $0.width * 2, height: $0.height * 2)
        })
        XCTAssertEqual(scaled.size, resized.size)
        XCTAssertEqual(scaled.count, resized.count)
        XCTAssertNil(requests.update(for: resized, imageCount: 1))
        XCTAssertEqual(requests.update(for: scaled, imageCount: 1), .replace)
    }

    func testEmptyLateAndCancelledBatchesDoNotStartAGeneration() throws {
        var requests = VideoTrimThumbnailRequests()
        let first = try XCTUnwrap(requests.begin(stripWidth: 400, displaySize: square) { $0 })
        XCTAssertNil(requests.update(for: first, imageCount: 0))
        XCTAssertEqual(requests.update(for: first, imageCount: 10), .replace)
        XCTAssertEqual(requests.update(for: first, imageCount: 10), .refresh)
        requests.cancel()
        XCTAssertNil(requests.update(for: first, imageCount: 10))
        let second = try XCTUnwrap(requests.begin(stripWidth: 400, displaySize: square) { $0 })
        XCTAssertNil(requests.update(for: first, imageCount: 10))
        XCTAssertEqual(requests.update(for: second, imageCount: 10), .replace)
    }

    func testInvalidSizesDoNotDisplaceAnActiveRequest() throws {
        var requests = VideoTrimThumbnailRequests()
        let current = try XCTUnwrap(requests.begin(stripWidth: 400, displaySize: square) { _ in CGSize(width: 4096, height: 4096) })
        for value in [CGFloat.nan, .infinity, -1, 0] {
            XCTAssertNil(requests.begin(stripWidth: value, displaySize: square) { $0 })
            XCTAssertNil(requests.begin(stripWidth: 400, displaySize: CGSize(width: value, height: 1)) { $0 })
            XCTAssertNil(requests.begin(stripWidth: 400, displaySize: CGSize(width: 1, height: value)) { $0 })
            XCTAssertNil(requests.begin(stripWidth: 400, displaySize: square) { _ in CGSize(width: value, height: 1) })
        }
        XCTAssertNil(requests.begin(stripWidth: 1, displaySize: square) { $0 })
        XCTAssertNil(requests.begin(stripWidth: 400, displaySize: square) { _ in CGSize(width: 4097, height: 100) })
        XCTAssertNil(requests.begin(stripWidth: 400, displaySize: square) { _ in CGSize(width: 100, height: 4097) })
        XCTAssertEqual(requests.update(for: current, imageCount: 10), .replace)
    }
}
