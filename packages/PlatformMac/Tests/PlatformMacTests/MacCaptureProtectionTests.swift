import AVFoundation
import PlatformMac
import XCTest

final class MacCaptureProtectionTests: XCTestCase {
    func testProtectedMaskResizesAndLeavesOtherMasksAlone() throws {
        guard #available(macOS 10.15, *) else { return }
        let service = MacPlatform().captureProtection
        let layer = CALayer()
        let target = PlatformCaptureTarget.layer(layer, width: 12, height: 24)
        XCTAssertTrue(service.setProtected(true, for: target))
        let mask = try XCTUnwrap(layer.mask as? AVSampleBufferDisplayLayer)
        XCTAssertTrue(mask.preventsCapture)
        let frame = CGRect(x: 0, y: 0, width: 12, height: 24)
        XCTAssertEqual(mask.frame, frame)
        XCTAssertTrue(service.setProtected(true, for: .layer(layer, width: 0, height: 0)))
        XCTAssertTrue(layer.mask === mask)
        XCTAssertEqual(mask.frame, .zero)
        XCTAssertTrue(service.setProtected(false, for: .layer(layer, width: .nan, height: .infinity)))
        XCTAssertNil(layer.mask)
        let foreign = CALayer()
        layer.mask = foreign
        XCTAssertFalse(service.setProtected(true, for: target))
        XCTAssertTrue(service.setProtected(false, for: .layer(layer, width: -.infinity, height: -1)))
        XCTAssertTrue(layer.mask === foreign)
    }
}
