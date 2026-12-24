import XCTest
@testable import AssistantMotion

final class AIFloatingSlotTests: XCTestCase {
    func testAnotherAccountContextDropsTheAssistant() {
        let first = NSObject()
        let second = NSObject()
        var slot = AIFloatingSlot<NSObject>()
        slot.follow(first)
        let assistant = NSObject()
        slot.assistant = assistant
        slot.follow(first)
        XCTAssertTrue(slot.assistant === assistant)
        slot.follow(second)
        XCTAssertNil(slot.assistant)
    }
}
