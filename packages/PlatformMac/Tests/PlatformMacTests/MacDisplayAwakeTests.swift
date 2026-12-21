import IOKit.pwr_mgt
import XCTest
@testable import PlatformMac

final class MacDisplayAwakeTests: XCTestCase {
    private func assertions(named name: String) -> Int {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess,
              let byProcess = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return -1 }
        return (byProcess[NSNumber(value: getpid())] ?? []).filter { $0[kIOPMAssertionNameKey] as? String == name }.count
    }

    func testEachRequestHoldsOneAssertionUntilItIsReleasedOnce() throws {
        let application = MacApplication()
        let reason = "MacDisplayAwakeTests \(UUID().uuidString)"
        let video = try XCTUnwrap(application.keepDisplayAwake(reason: reason))
        var call = application.keepDisplayAwake(reason: reason)
        XCTAssertEqual(assertions(named: reason), 2)
        video.cancel()
        video.cancel()
        XCTAssertEqual(assertions(named: reason), 1)
        call = nil
        XCTAssertNil(call)
        XCTAssertEqual(assertions(named: reason), 0)
    }

    func testThePlayerReleasesItsAssertionWhenItIsDisposed() {
        XCTAssertTrue(Platform.current.application is MacApplication)
        let reason = "MacDisplayAwakeTests \(UUID().uuidString)"
        var player: PlatformDisplayAwake? = PlatformDisplayAwake(reason: reason)
        player?.hold(true)
        player?.hold(true)
        XCTAssertEqual(assertions(named: reason), 1)
        player?.hold(false)
        XCTAssertEqual(assertions(named: reason), 0)
        player?.hold(true)
        player = nil
        XCTAssertEqual(assertions(named: reason), 0)
    }
}
