import InAppSettings
import PlatformServices
import XCTest
@testable import CallsUI

final class PushToTalkWireTests: XCTestCase {
    func testEveryInputComesBackFromTheRules() {
        let held = PushToTalkValue(
            keyCodes: [.max],
            otherMouse: [-1],
            modifierFlags: [.init(keyCode: 56, flag: .max)],
            string: ""
        )
        var hold = PushToTalkHold()
        XCTAssertEqual(hold.apply(.keyDown(.max, isRepeat: false), binding: nil), .began)
        XCTAssertNil(hold.apply(.mouseDown(-1), binding: nil))
        XCTAssertNil(hold.apply(.modifierChanged(keyCode: 56, flags: .max, isPressed: true), binding: nil))
        XCTAssertEqual(hold.activeCount, 3)
        XCTAssertEqual(hold.apply(.interrupted, binding: nil), .ended(held, isCancelled: true))
        XCTAssertEqual(hold.activeCount, 0)

        XCTAssertNil(hold.apply(.keyDown(0, isRepeat: true), binding: nil))
        XCTAssertNil(hold.apply(.keyDown(0, isRepeat: false), binding: nil, acceptsPresses: false))
        XCTAssertEqual(hold.activeCount, 0)
        let releases: [(PlatformShortcutEvent, PlatformShortcutEvent)] = [
            (.keyDown(0, isRepeat: false), .keyUp(0)),
            (.mouseDown(3), .mouseUp(3)),
            (.modifierChanged(keyCode: 56, flags: 1, isPressed: true), .modifierChanged(keyCode: 56, flags: 0, isPressed: false))
        ]
        for (press, release) in releases {
            XCTAssertEqual(hold.apply(press, binding: nil), .began)
            guard case .ended(_, isCancelled: false) = hold.apply(release, binding: nil) else { return XCTFail() }
        }
        XCTAssertNil(hold.apply(.keyDown(1, isRepeat: false), binding: held))

        var coordinator = PushToTalkCoordinator()
        XCTAssertEqual(coordinator.apply(.began, from: 1), .began)
        XCTAssertTrue(coordinator.isActive)
        XCTAssertTrue(coordinator.shouldToggle(.ended(held, isCancelled: false), from: 1))
        XCTAssertFalse(coordinator.isActive)
    }
}
