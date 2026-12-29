import XCTest
import TelegramCore
import ChatHistoryModel

final class ChatHistoryKeptMessagesTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(332))

    private func index(_ id: Int32) -> EngineMessage.Index {
        return EngineMessage.Index(id: EngineMessage.Id(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1000 + id)
    }

    private var shown: [EngineMessage.Index] {
        return (1 ... 12).map { self.index($0) }
    }

    private var shownIds: Set<EngineMessage.Id> {
        return Set(self.shown.map { $0.id })
    }

    private func input(_ content: ChatHistoryLocation, id: Int32 = 1, kept: Set<EngineMessage.Id> = []) -> ChatHistoryLocationInput {
        return ChatHistoryLocationInput(content: content, chatLocation: .peer(self.peerId), tag: nil, id: id, keptMessageIds: kept)
    }

    private func navigation(_ anchor: EngineMessage.Index, count: Int = 50) -> ChatHistoryLocation {
        return .Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: count, side: .upper)
    }

    func testHoleChangeNavigatesAroundTheVisibleMessageAndKeepsWhatTheChatShows() {
        let current = self.input(.Initial(count: 50, scrollPosition: nil))
        let next = current.afterHoleChange(visibleAnchor: self.index(8), shownMessages: self.shown, count: 50, id: 6)
        XCTAssertEqual(next.content, self.navigation(self.index(8)))
        XCTAssertEqual(next.keptMessageIds, self.shownIds)
        XCTAssertEqual(next.id, 6)
        XCTAssertEqual(next.chatLocation, .peer(self.peerId))
        XCTAssertNil(next.tag)
    }

    func testHoleChangeAfterAnOpenAtAPostKeepsWhatTheChatShows() {
        let current = self.input(.InitialSearch(location: .id(self.index(5).id, nil, nil), count: 50))
        let next = current.afterHoleChange(visibleAnchor: self.index(5), shownMessages: self.shown, count: 50, id: 6)
        XCTAssertEqual(next.content, self.navigation(self.index(5)))
        XCTAssertEqual(next.keptMessageIds, self.shownIds)
    }

    func testHoleChangeWithoutAVisibleMessageAnchorsAtTheFirstShownMessage() {
        let current = self.input(.Initial(count: 50, scrollPosition: nil))
        let next = current.afterHoleChange(visibleAnchor: nil, shownMessages: self.shown, count: 50, id: 6)
        XCTAssertEqual(next.content, self.navigation(self.index(1)))
        XCTAssertEqual(next.keptMessageIds, self.shownIds)
    }

    func testHoleChangeWithNothingShownRestartsTheCurrentLocation() {
        let kept: Set<EngineMessage.Id> = [self.index(3).id]
        let current = self.input(.Initial(count: 50, scrollPosition: nil), kept: kept)
        let next = current.afterHoleChange(visibleAnchor: nil, shownMessages: [], count: 50, id: 6)
        XCTAssertEqual(next.content, .Initial(count: 50, scrollPosition: nil))
        XCTAssertEqual(next.keptMessageIds, kept)
        XCTAssertEqual(next.id, 6)
        XCTAssertNotEqual(next, current)
    }

    func testKeptMessagesAreNotPartOfLocationEquality() {
        let lhs = self.input(self.navigation(self.index(8)), id: 6, kept: self.shownIds)
        let rhs = self.input(self.navigation(self.index(8)), id: 6)
        XCTAssertEqual(lhs, rhs)
    }

    func testScrollPositionEqualityIncludesTheKindAndPayload() {
        let first = index(7)
        let second = first.withUpdatedTimestamp(first.timestamp + 1)
        let positions: [ChatHistoryViewScrollPosition] = [
            .unread(index: first),
            .unread(index: second),
            .keepInPlace(messageId: first.id),
            .positionRestoration(index: first, relativeOffset: 1),
            .positionRestoration(index: first, relativeOffset: 2),
            .scroll(.none(liveUpdate: false)),
            .index(index: .message(first), position: .none(liveUpdate: false), directionHint: .Up, animated: false),
            .index(index: .message(first), position: .none(liveUpdate: false), directionHint: .Down, animated: false),
            .index(index: .message(first), position: .none(liveUpdate: false), directionHint: .Up, animated: true),
        ]
        for (index, lhs) in positions.enumerated() {
            for (otherIndex, rhs) in positions.enumerated() {
                XCTAssertEqual(lhs == rhs, index == otherIndex)
            }
        }
    }
}
