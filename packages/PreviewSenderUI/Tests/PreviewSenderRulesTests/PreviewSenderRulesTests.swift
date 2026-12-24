import Foundation
import PreviewSenderRules
import XCTest

final class PreviewSenderRulesTests: XCTestCase {
    func testAttachmentEditsStateMachineAndInvalidation() throws {
        let edits = PreviewSenderAttachmentEdits()
        let urlA = URL(fileURLWithPath: "/tmp/a.jpg")
        let urlB = URL(fileURLWithPath: "/tmp/b.jpg")
        edits.update([urlA, urlB])
        let key = edits.key(urlA)
        let first = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        XCTAssertTrue(first.isActive)
        XCTAssertFalse(first.startRendering())
        XCTAssertFalse(first.isActive)
        XCTAssertFalse(first.commit())
        let second = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        XCTAssertTrue(second.commit())
        XCTAssertFalse(second.commit())
        XCTAssertTrue(second.startRendering())
        XCTAssertTrue(second.retryEditing())
        XCTAssertTrue(second.apply())
        XCTAssertFalse(second.apply())
        XCTAssertFalse(second.isActive)
        let discarded = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        discarded.discard()
        XCTAssertFalse(discarded.isActive)
        XCTAssertFalse(discarded.apply())
        let third = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        let fourth = try XCTUnwrap(edits.begin(for: urlB, urls: [urlA, urlB]))
        XCTAssertFalse(third.isActive)
        XCTAssertFalse(third.cancel())
        XCTAssertTrue(fourth.cancel())
        XCTAssertFalse(fourth.cancel())
        XCTAssertEqual(key, edits.key(urlA))
        let removed = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        edits.update([urlB])
        XCTAssertFalse(removed.isActive)
        XCTAssertFalse(removed.apply())
        edits.update([urlB, urlA])
        XCTAssertNotEqual(key, edits.key(urlA))
        edits.close()
        XCTAssertNil(edits.begin(for: urlB, urls: [urlB]))
    }

    func testPendingActionsCaptureInvalidateAndClose() {
        let actions = PreviewSenderPendingActions()
        let first = actions.capture()
        XCTAssertTrue(first())
        XCTAssertFalse(first())

        let tokenA = actions.captureToken()
        XCTAssertTrue(tokenA.isCurrent)
        let tokenB = actions.captureToken()
        XCTAssertFalse(tokenA.isCurrent)
        XCTAssertFalse(tokenA.take())
        XCTAssertTrue(tokenB.isCurrent)

        actions.invalidate()
        XCTAssertFalse(tokenB.isCurrent)
        XCTAssertFalse(tokenB.take())

        let tokenC = actions.captureToken()
        actions.close()
        XCTAssertTrue(actions.isClosed)
        XCTAssertFalse(tokenC.isCurrent)
        XCTAssertFalse(tokenC.take())
    }
}
