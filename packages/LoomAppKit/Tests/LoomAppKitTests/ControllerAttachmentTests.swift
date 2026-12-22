import LoomAppKit
import XCTest

final class ControllerAttachmentTests: XCTestCase {
    private final class Item {
        var onRelease: (() -> Void)?
        deinit { onRelease?() }
    }

    private enum First: LoomControllerAttachmentKey { typealias Value = Item }
    private enum Second: LoomControllerAttachmentKey { typealias Value = Item }

    func testReplacingAnItemAllowsItsCleanupToReadTheSameController() {
        let controller = LoomController()
        let replacement = Item(), other = Item()
        var released = false
        controller[attachment: First.self] = Item()
        controller[attachment: Second.self] = other
        controller[attachment: First.self]?.onRelease = { [weak controller] in
            released = true
            XCTAssertTrue(controller?[attachment: First.self] === replacement)
            XCTAssertTrue(controller?[attachment: Second.self] === other)
        }
        controller[attachment: First.self] = replacement
        XCTAssertTrue(released)
        controller[attachment: First.self] = nil
        XCTAssertNil(controller[attachment: First.self])
        XCTAssertTrue(controller[attachment: Second.self] === other)
    }
}
