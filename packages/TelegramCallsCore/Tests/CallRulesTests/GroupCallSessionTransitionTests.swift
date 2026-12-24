import XCTest
@testable import CallRules

final class GroupCallSessionTransitionTests: XCTestCase {
    func testSessionTransitionMatrix() {
        let cases: [(GroupCallSessionPhase, GroupCallSessionPhase, Bool, Bool, GroupCallSessionTransition.PostTransition)] = [
            (.requesting, .requesting, false, false, .none),
            (.requesting, .active(scheduled: false), true, false, .none),
            (.requesting, .active(scheduled: true), false, false, .scheduledActive),
            (.requesting, .established, false, false, .established),
            (.active(scheduled: false), .requesting, false, true, .none),
            (.active(scheduled: false), .active(scheduled: false), false, false, .none),
            (.active(scheduled: false), .active(scheduled: true), false, false, .scheduledActive),
            (.active(scheduled: false), .established, false, false, .established),
            (.active(scheduled: true), .requesting, false, true, .none),
            (.active(scheduled: true), .active(scheduled: false), true, false, .none),
            (.active(scheduled: true), .active(scheduled: true), false, false, .scheduledActive),
            (.active(scheduled: true), .established, false, false, .established),
            (.established, .requesting, false, true, .none),
            (.established, .active(scheduled: false), true, false, .none),
            (.established, .active(scheduled: true), false, false, .none),
            (.established, .established, false, false, .none),
        ]
        for (previous, next, wantsJoin, resetsConnecting, post) in cases {
            let transition = GroupCallSessionTransition(previous: previous, next: next)
            XCTAssertEqual(transition.wantsJoin, wantsJoin, "\(previous) -> \(next)")
            XCTAssertEqual(transition.resetsConnectingState, resetsConnecting, "\(previous) -> \(next)")
            XCTAssertEqual(transition.postTransition, post, "\(previous) -> \(next)")
        }
    }
}
