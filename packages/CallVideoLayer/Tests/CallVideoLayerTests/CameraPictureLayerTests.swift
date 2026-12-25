import CallVideoLayer
import LoomCore
import LoomUI
import PlatformServices
import XCTest

final class CameraPictureLayerTests: XCTestCase {
    private let layer = CameraPictureLayer()

    private func frame(_ y: UInt8, _ u: UInt8 = 128, _ v: UInt8 = 128) throws -> PlatformVideoFrame {
        try XCTUnwrap(PlatformVideoFrame(width: 4, height: 2, planes: [UInt8](repeating: y, count: 8) + [u, u, v, v]))
    }

    private func waitForMain() {
        let turned = expectation(description: "main queue")
        DispatchQueue.main.async { turned.fulfill() }
        wait(for: [turned], timeout: 5)
    }

    func testOnlyTheNewestPictureIsShownUntilTheCameraStops() throws {
        var changes = 0
        layer.didChangeContents = { changes += 1 }
        layer.show(try frame(235))
        layer.show(try frame(81, 90, 240))
        XCTAssertNil(layer.contents)
        waitForMain()
        let picture = try XCTUnwrap(layer.contents as? LoomPixelImage)
        XCTAssertEqual([picture.width, picture.height, changes], [4, 2, 1])
        XCTAssertEqual(Array(picture.pixels[0 ..< 4]), [0, 24, 255, 255])
        layer.clear()
        waitForMain()
        XCTAssertNil(layer.contents)
        layer.show(try frame(235))
        layer.clear()
        waitForMain()
        XCTAssertNil(layer.contents)
        layer.show(try frame(235))
        waitForMain()
        XCTAssertNotNil(layer.contents)
    }

    func testThePictureFillsOrFitsAndIsCutAtTheEdges() {
        for (fills, gravity) in [(true, LoomLayerGravity.resizeAspectFill), (false, .resizeAspect)] {
            layer.setAspectFill(fills)
            XCTAssertEqual(layer.contentsGravity, gravity)
            XCTAssertTrue(layer.masksToBounds)
        }
    }
}
