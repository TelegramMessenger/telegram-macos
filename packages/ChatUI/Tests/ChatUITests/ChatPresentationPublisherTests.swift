import XCTest
import Postbox
import TelegramCore
import SwiftSignalKit
@testable import ChatCore
@testable import ChatUI

final class ChatPresentationPublisherTests: XCTestCase {
    private func initial() -> ChatPresentationInterfaceState {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
        return ChatPresentationInterfaceState(chatLocation: .peer(peerId), chatMode: .history)
    }

    func testLatestNestedPublishIsFlushedSynchronouslyAfterTheOuterDelivery() {
        let first = initial()
        let publisher = ChatPresentationPublisher(initial: first)
        let second = first.withUpdatedIsEmojiSection(true)
        let third = second.withSelectionState()
        var seen: [ChatPresentationInterfaceState] = []
        let disposable = publisher.fullSignal.start(next: { update in
            seen.append(update.value)
            if update.value === second {
                publisher.publish(.init(value: first, animated: true))
                publisher.publish(.init(value: third, animated: false))
                XCTAssertEqual(seen.count, 2)
            } else if update.value === third {
                XCTAssertFalse(update.animated)
            }
        })
        publisher.publish(.init(value: second, animated: false))
        XCTAssertTrue(seen.count == 3 && seen[0] === first && seen[1] === second && seen[2] === third)
        disposable.dispose()
    }

    func testSlicesFireOnlyWhenTheirValueChanges() {
        let first = initial()
        let publisher = ChatPresentationPublisher(initial: first)
        var selections = 0
        var inputs = 0
        var locations = 0
        let a = publisher.selectionSignal.start(next: { _ in selections += 1 })
        let b = publisher.inputSignal.start(next: { _ in inputs += 1 })
        let c = publisher.locationSignal.start(next: { _ in locations += 1 })
        let emoji = first.withUpdatedIsEmojiSection(true)
        publisher.publish(.init(value: emoji, animated: false))
        XCTAssertEqual(selections, 1)
        XCTAssertEqual(inputs, 1)
        XCTAssertEqual(locations, 1)
        let selecting = emoji.withSelectionState()
        publisher.publish(.init(value: selecting, animated: true))
        XCTAssertEqual(selections, 2)
        XCTAssertEqual(inputs, 1)
        XCTAssertEqual(locations, 1)
        XCTAssertTrue(selecting.isSelecting)
        XCTAssertEqual(selecting.state, .selecting)
        a.dispose()
        b.dispose()
        c.dispose()
    }
}
