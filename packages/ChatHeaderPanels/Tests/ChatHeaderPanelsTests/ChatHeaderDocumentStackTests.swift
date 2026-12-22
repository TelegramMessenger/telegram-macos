import Foundation
import LoomCore
import XCTest
@testable import ChatHeaderPanels

final class ChatHeaderDocumentStackTests: XCTestCase {
    func testStackUsesSignedFrameHeight() {
        let slots = [ChatHeaderDocumentSlot(key: "a", kind: "main", height: 40)]
        let motion = ChatHeaderLoomMotion(duration: 0.25, curve: "spring")
        let origin = NSPoint(x: 8, y: 2)
        func stack(_ height: CGFloat) -> ChatHeaderDocumentStack {
            let frame = NSRect(x: 12, y: 4, width: 320, height: height)
            return ChatHeaderDocumentStack(slots, frame: frame, relativeTo: origin, motion: motion, animated: true)
        }
        let empty = ChatHeaderDocumentStack(animated: true)
        XCTAssertEqual(stack(-1), empty)
        XCTAssertEqual(stack(0), empty)
        let visible = stack(40)
        XCTAssertEqual(visible.frame, NSRect(x: 4, y: 2, width: 320, height: 40))
        XCTAssertEqual(visible.slots, slots)
        XCTAssertEqual(visible.motion, motion)
    }

    func testStackRecordKeepsSlotOrderTagsAndFractionalHeights() {
        let slots = [
            ChatHeaderDocumentSlot(key: "b", kind: "search", tags: "query", height: 32.5),
            ChatHeaderDocumentSlot(key: "a", kind: "main", height: 24),
        ]
        let stack = ChatHeaderDocumentStack(slots, frame: CGRect(x: 0, y: 0, width: 320, height: 56.5), animated: false)
        guard case let .record(record) = stack.record else { return XCTFail() }
        XCTAssertEqual(record["slots"], .list([
            .record(["key": .string("b"), "kind": .string("search"), "tags": .string("query"), "h": .double(32.5)]),
            .record(["key": .string("a"), "kind": .string("main"), "tags": .string(""), "h": .double(24)]),
        ]))
    }
}
