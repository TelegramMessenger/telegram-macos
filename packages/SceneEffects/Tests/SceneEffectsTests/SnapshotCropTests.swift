import XCTest
import SceneSimulation

final class SnapshotCropTests: XCTestCase {
    func testContentTolerance() {
        for delta in -3...3 {
            let crop = SnapshotCrop.resolve(pixels: CGSize(width: 800 + delta, height: 600 - delta),
                content: CGSize(width: 400, height: 300), windowHeight: 322, scale: 2)
            XCTAssertEqual(crop, abs(delta) <= 2 ? .unchanged : nil)
        }
    }

    func testTitleBarAndInvalidDimensions() {
        let size = CGSize(width: 400, height: 300)
        let full = CGSize(width: 800, height: 644)
        XCTAssertEqual(SnapshotCrop.resolve(pixels: full, content: size, windowHeight: 322, scale: 2),
                       .region(CGRect(x: 0, y: 44, width: 800, height: 600)))
        XCTAssertNil(SnapshotCrop.resolve(pixels: full, content: size, windowHeight: 330, scale: 2))
        XCTAssertNil(SnapshotCrop.resolve(pixels: full, content: .zero, windowHeight: 322, scale: 2))
        XCTAssertNil(SnapshotCrop.resolve(pixels: full, content: size, windowHeight: 322, scale: .nan))
    }
}
