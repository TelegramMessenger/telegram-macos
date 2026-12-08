import XCTest
import Postbox
import TelegramCore
@testable import ChatUI

final class ChatDragSelectionTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    private func ids(_ values: ClosedRange<Int32>) -> Set<MessageId> {
        Set(values.map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) })
    }

    private func ids(_ values: [Int32]) -> Set<MessageId> {
        Set(values.map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) })
    }

    func testReversingDragDeselectsMessagesThatLeaveTheRange() {
        let afterDraggingToFive = ids(1...5)
        let backAtThree = chatDragSelectionRestoringOutsideRange(afterDraggingToFive, beforeDrag: [], inDragRange: ids(1...3))
        XCTAssertEqual(backAtThree, ids(1...3))
    }

    func testMessagesSelectedBeforeDragKeepTheirSelection() {
        let beforeDrag = ids(1...3)
        let afterDraggingToSix = beforeDrag.union(ids(5...6))
        let backAtFive = chatDragSelectionRestoringOutsideRange(afterDraggingToSix, beforeDrag: beforeDrag, inDragRange: ids([5]))
        XCTAssertEqual(backAtFive, ids([1, 2, 3, 5]))
    }

    func testReversingDeselectingDragRestoresMessagesThatLeaveTheRange() {
        let beforeDrag = ids([5, 10])
        let afterDraggingFromTenToThree = Set<MessageId>()
        let backAtSeven = chatDragSelectionRestoringOutsideRange(afterDraggingFromTenToThree, beforeDrag: beforeDrag, inDragRange: ids(7...10))
        XCTAssertEqual(backAtSeven, ids([5]))
    }

    func testSelectionInsideTheRangeIsKept() {
        let current = ids([2, 4])
        let restored = chatDragSelectionRestoringOutsideRange(current, beforeDrag: ids([4, 8]), inDragRange: ids(2...4))
        XCTAssertEqual(restored, ids([2, 4, 8]))
    }
}
