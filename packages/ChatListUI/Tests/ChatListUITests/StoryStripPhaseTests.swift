import AppKit
import StoryStripInput
import XCTest
@testable import ChatListUI

final class StoryStripPhaseTests: XCTestCase {
    func testEveryNativePhaseKeepsItsMeaning() {
        let expected: [(NSEvent.Phase, StoryStripPhase)] = [
            ([], .none), (.mayBegin, .mayBegin), (.began, .began), (.changed, .changed),
            (.stationary, .stationary), (.ended, .ended), (.cancelled, .cancelled), ([.began, .changed], .other),
        ]
        for (native, phase) in expected {
            XCTAssertEqual(StoryStripPhase(native), phase, "\(native.rawValue)")
        }
    }
}
