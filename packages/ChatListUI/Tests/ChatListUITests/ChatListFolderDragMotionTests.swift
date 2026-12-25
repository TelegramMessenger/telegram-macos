import Foundation
import XCTest
@testable import ChatListUI

final class DragMotionTests: XCTestCase {
    func testAcceptedMotionEquationsAndCompletionOrdering() {
        let from = CGRect(x: 600, y: 400, width: 66, height: 66)
        let to = CGRect(x: 10, y: 40, width: 12, height: 12)
        let avatar = ChatListFolderDragMotion(frame: from, alpha: 1)
        let middle = avatar.value(to: to, progress: 0.5, phase: .landing, reducedMotion: false, settling: false)
        XCTAssertGreaterThan(middle.frame.width, to.width)
        XCTAssertLessThan(middle.frame.width, from.width)
        XCTAssertNotEqual(middle.transform.m12, 0)
        XCTAssertEqual(avatar.value(to: to, progress: 1, phase: .landing, reducedMotion: false, settling: false).alpha, 0)
        let reduced = avatar.value(to: to, progress: 0.5, phase: .landing, reducedMotion: true, settling: false)
        XCTAssertEqual(reduced.frame, from)
        var completion = ChatListFolderDragCompletion()
        completion.accept()
        completion.end()
        XCTAssertNil(completion.finish())
        completion.complete(added: true)
        XCTAssertEqual(completion.finish(), true)
        XCTAssertNil(completion.finish())
    }
}
