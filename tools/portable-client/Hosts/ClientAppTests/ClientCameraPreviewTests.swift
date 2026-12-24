@testable import ClientApp
import Foundation
import PlatformServices
import XCTest

final class ClientCameraPreviewTests: XCTestCase {
    private let place = CGRect(x: 10, y: 20, width: 320, height: 220)

    func testOnlyTheSelectedCameraCanDraw() throws {
        let first = try XCTUnwrap(HeadlessCameraSession(width: 4, height: 2))
        let second = try XCTUnwrap(HeadlessCameraSession(width: 3, height: 5, look: .init(turn: .quarter)))
        var requests: [String] = []
        let preview = ClientCameraPreview { id in
            requests.append(id)
            return id == "front" ? first : second
        }
        XCTAssertFalse(preview.draw("camera:front", Canvas(), place))
        XCTAssertTrue(requests.isEmpty)
        preview.show("front")
        first.tick(timestampNanoseconds: 1)
        preview.show("front")
        XCTAssertTrue(preview.draw("camera:front", Canvas(), place))
        preview.show("back")
        first.tick(timestampNanoseconds: 2)
        XCTAssertFalse(preview.draw("camera:front", Canvas(), place))
        XCTAssertFalse(preview.draw("camera:back", Canvas(), place))
        second.tick(timestampNanoseconds: 1)
        XCTAssertTrue(preview.draw("camera:back", Canvas(), place))
        preview.show(nil)
        second.tick(timestampNanoseconds: 2)
        XCTAssertFalse(preview.draw("camera:back", Canvas(), place))
        XCTAssertEqual(requests, ["front", "back"])
    }

    func testPermissionRefusalIsReportedOnce() throws {
        let camera = try XCTUnwrap(HeadlessCameraSession(width: 4, height: 2, permissions: HeadlessCapturePermissions(statuses: [.video: .denied])))
        let preview = ClientCameraPreview { _ in camera }
        let failed = expectation(description: "denied")
        preview.failed = { reason in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(reason, .permissionDenied)
            failed.fulfill()
        }
        preview.show("front")
        wait(for: [failed], timeout: 2)
        preview.show("front")
        camera.tick(timestampNanoseconds: 1)
        XCTAssertFalse(preview.draw("camera:front", Canvas(), place))
    }

    func testDeviceRemovalClearsAFrameAndCannotEndAReplacement() throws {
        let camera = try XCTUnwrap(HeadlessCameraSession(width: 4, height: 2))
        let preview = ClientCameraPreview { _ in camera }
        var failures: [PlatformCameraFailure] = []
        preview.failed = { failures.append($0) }
        preview.show("first")
        camera.tick(timestampNanoseconds: 1)
        XCTAssertTrue(preview.draw("camera:first", Canvas(), place))
        camera.removeDevice()
        XCTAssertFalse(preview.draw("camera:first", Canvas(), place))
        preview.show("second")
        camera.tick(timestampNanoseconds: 2)
        let delivered = expectation(description: "replacement still draws")
        DispatchQueue.main.async {
            XCTAssertTrue(failures.isEmpty)
            XCTAssertTrue(preview.draw("camera:second", Canvas(), self.place))
            camera.removeDevice()
            DispatchQueue.main.async {
                XCTAssertEqual(failures, [.deviceRemoved])
                XCTAssertFalse(preview.draw("camera:second", Canvas(), self.place))
                delivered.fulfill()
            }
        }
        wait(for: [delivered], timeout: 2)
    }
}
