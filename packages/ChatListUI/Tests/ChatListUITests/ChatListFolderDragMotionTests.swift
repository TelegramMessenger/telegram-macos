import Foundation
import XCTest
@testable import ChatListUI

final class DragMotionTests: XCTestCase {
    func testAcceptedDragFinishesOnceAfterTheResultArrives() {
        var completion = ChatListFolderDragCompletion()
        completion.accept()
        completion.end()
        XCTAssertNil(completion.finish())
        completion.complete(added: true)
        XCTAssertEqual(completion.finish(), true)
        XCTAssertNil(completion.finish())
    }
}
