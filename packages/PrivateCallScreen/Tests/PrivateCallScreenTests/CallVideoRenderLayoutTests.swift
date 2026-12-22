import XCTest
@testable import CallVideoLayer

final class CallVideoRenderLayoutTests: XCTestCase {
    func testFrameReuseAndInvalidation() {
        let source = CGSize(width: 1920, height: 1080)
        let bounds = CGSize(width: 640, height: 360)
        let layout = CallVideoRenderLayout(resolution: source, bounds: bounds, scale: 2) { $0 }
        XCTAssertEqual(layout.video, CGSize(width: 1280, height: 720))
        XCTAssertEqual(layout.blur, CGSize(width: 256, height: 144))
        XCTAssertTrue(layout.coversBounds)
        XCTAssertTrue(layout.matches(resolution: source, bounds: bounds, scale: 2))
        XCTAssertFalse(layout.matches(resolution: source, bounds: bounds, scale: 1))
        XCTAssertFalse(layout.matches(resolution: source, bounds: source, scale: 2))
        XCTAssertFalse(layout.matches(resolution: CGSize(width: 1080, height: 1920), bounds: bounds, scale: 2))
    }

    func testPortraitWithSideBars() {
        let source = CGSize(width: 360, height: 640)
        let layout = CallVideoRenderLayout(resolution: source, bounds: CGSize(width: 640, height: 640), scale: 2) { _ in source }
        XCTAssertEqual(layout.video, source)
        XCTAssertEqual(layout.blur, CGSize(width: 144, height: 256))
        XCTAssertFalse(layout.coversBounds)
    }

    func testBeforeFirstResize() {
        let source = CGSize(width: 160, height: 90)
        let layout = CallVideoRenderLayout(resolution: source, bounds: .zero, scale: 1) { bounds in
            XCTAssertEqual(bounds, CGSize(width: 300, height: 300))
            return CGSize(width: 300, height: 168)
        }
        XCTAssertEqual(layout.video, source)
        XCTAssertEqual(layout.blur, source)
        XCTAssertFalse(layout.coversBounds)
    }
}
