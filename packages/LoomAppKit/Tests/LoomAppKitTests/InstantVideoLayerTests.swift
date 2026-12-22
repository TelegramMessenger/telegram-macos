import XCTest
@testable import LoomAppKit

final class InstantVideoLayerTests: XCTestCase {
    func testInstantVideoLayerDeclaresPlaysMedia() {
        let layer = LoomInstantVideoLayer(path: "/nonexistent/video.mp4")
        XCTAssertTrue(layer.playsMedia)
        layer.setPlayable(false)
        XCTAssertFalse(layer.isPlayingRequested)
    }
}
