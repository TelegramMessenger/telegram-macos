import AVFoundation
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacCapturePermissionsTests: XCTestCase {
    private func answer(_ status: PlatformPermissionStatus, _ device: PlatformCaptureDevice, asked granted: Bool = false) -> (granted: Bool?, checked: [AVMediaType], asked: [AVMediaType]) {
        let lock = NSLock(), answered = expectation(description: "answered")
        var checked: [AVMediaType] = [], asked: [AVMediaType] = [], result: Bool?
        let permissions = MacCapturePermissions(authorization: { type in
            XCTAssertFalse(Thread.isMainThread)
            lock.withLock { checked.append(type) }
            return status
        }, askForAccess: { type, answer in
            lock.withLock { asked.append(type) }
            DispatchQueue.global().async { answer(granted) }
        })
        permissions.request(device) { granted in
            XCTAssertTrue(Thread.isMainThread)
            result = granted
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
        return lock.withLock { (result, checked, asked) }
    }

    func testOnlyAnUndecidedDeviceAsksThePerson() {
        for (device, type) in [(.audio, .audio), (.video, .video)] as [(PlatformCaptureDevice, AVMediaType)] {
            for (status, asked, expected, asks) in [(.granted, false, true, false), (.denied, true, false, false), (.undetermined, true, true, true), (.undetermined, false, false, true)] as [(PlatformPermissionStatus, Bool, Bool, Bool)] {
                let result = answer(status, device, asked: asked)
                XCTAssertEqual(result.granted, expected)
                XCTAssertEqual(result.checked, [type])
                XCTAssertEqual(result.asked, asks ? [type] : [])
            }
        }
    }

    func testEverySystemStatusIsMapped() throws {
        guard #available(macOS 10.14, *) else { throw XCTSkip("needs macOS 10.14") }
        XCTAssertEqual([AVAuthorizationStatus.authorized, .notDetermined, .denied, .restricted].map(MacCapturePermissions.status), [.granted, .undetermined, .denied, .denied])
        for (device, type) in [(.audio, .audio), (.video, .video)] as [(PlatformCaptureDevice, AVMediaType)] {
            XCTAssertEqual(MacCapturePermissions().status(of: device), MacCapturePermissions.status(AVCaptureDevice.authorizationStatus(for: type)))
        }
    }
}
