import XCTest
import Postbox
import TelegramCore
import ChatHistoryModel

final class ChatHistoryKeptMessagesTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(332))
    private let otherPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(333))

    private func index(_ id: Int32) -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1000 + id)
    }

    private var shown: [MessageIndex] {
        return (1 ... 12).map { self.index($0) }
    }

    private var shownIds: Set<MessageId> {
        return Set(self.shown.map { $0.id })
    }

    private func input(_ content: ChatHistoryLocation, id: Int32 = 1, kept: Set<MessageId> = []) -> ChatHistoryLocationInput {
        return ChatHistoryLocationInput(content: content, chatLocation: .peer(self.peerId), tag: nil, id: id, keptMessageIds: kept)
    }

    private func navigation(_ anchor: MessageIndex, count: Int = 50) -> ChatHistoryLocation {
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
        let kept: Set<MessageId> = [self.index(3).id]
        let current = self.input(.Initial(count: 50, scrollPosition: nil), kept: kept)
        let next = current.afterHoleChange(visibleAnchor: nil, shownMessages: [], count: 50, id: 6)
        XCTAssertEqual(next.content, .Initial(count: 50, scrollPosition: nil))
        XCTAssertEqual(next.keptMessageIds, kept)
        XCTAssertEqual(next.id, 6)
        XCTAssertNotEqual(next, current)
    }

    func testEveryNavigationKeepsTheShownMessages() {
        let current = self.input(.Initial(count: 50, scrollPosition: nil))
        let paging: ChatHistoryLocation = .Navigation(index: .message(self.index(1)), anchorIndex: .message(self.index(1)), count: 90, side: .lower)
        let next = ChatHistoryLocationInput.next(paging, chatLocation: .peer(self.peerId), after: current, id: 6, shownMessageIds: { self.shownIds })
        XCTAssertEqual(next.content, paging)
        XCTAssertEqual(next.keptMessageIds, self.shownIds)
        XCTAssertEqual(next.tag, current.tag)
    }

    func testJumpsAndInitialLoadsKeepNothing() {
        let current = self.input(self.navigation(self.index(8)), kept: self.shownIds)
        let jumps: [ChatHistoryLocation] = [
            .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: .upperBound, scrollPosition: .down(true), count: 50, animated: true),
            .Scroll(index: .message(self.index(2)), anchorIndex: .message(self.index(2)), sourceIndex: .message(self.index(8)), scrollPosition: .none(nil), count: 50, animated: true),
            .Initial(count: 50, scrollPosition: .down(true)),
            .InitialSearch(location: .id(self.index(2).id, nil, nil), count: 50)
        ]
        for jump in jumps {
            var asked = false
            let next = ChatHistoryLocationInput.next(jump, chatLocation: .peer(self.peerId), after: current, id: 6, shownMessageIds: {
                asked = true
                return self.shownIds
            })
            XCTAssertEqual(next.content, jump)
            XCTAssertTrue(next.keptMessageIds.isEmpty, "\(jump)")
            XCTAssertFalse(asked, "\(jump)")
        }
    }

    func testANavigationInAnotherChatKeepsNothing() {
        let current = self.input(.Initial(count: 50, scrollPosition: nil))
        let next = ChatHistoryLocationInput.next(self.navigation(self.index(8)), chatLocation: .peer(self.otherPeerId), after: current, id: 6, shownMessageIds: { self.shownIds })
        XCTAssertTrue(next.keptMessageIds.isEmpty)
        XCTAssertEqual(next.chatLocation, .peer(self.otherPeerId))
    }

    func testTheFirstLocationKeepsNothing() {
        let next = ChatHistoryLocationInput.next(self.navigation(self.index(8)), chatLocation: .peer(self.peerId), after: nil, id: 1, shownMessageIds: { self.shownIds })
        XCTAssertTrue(next.keptMessageIds.isEmpty)
    }

    func testKeptMessagesAreNotPartOfLocationEquality() {
        let lhs = self.input(self.navigation(self.index(8)), id: 6, kept: self.shownIds)
        let rhs = self.input(self.navigation(self.index(8)), id: 6)
        XCTAssertEqual(lhs, rhs)
    }

    func testALoadingViewThatStillHasMessagesKeepsShowingThem() {
        XCTAssertFalse(chatHistoryShowsLoadingProgress(awaitsMessages: true, viewIsLoading: true, viewHasEntries: true))
    }

    func testAnEmptyOrWaitingViewShowsTheProgress() {
        XCTAssertTrue(chatHistoryShowsLoadingProgress(awaitsMessages: true, viewIsLoading: true, viewHasEntries: false))
        XCTAssertTrue(chatHistoryShowsLoadingProgress(awaitsMessages: true, viewIsLoading: false, viewHasEntries: true))
        XCTAssertTrue(chatHistoryShowsLoadingProgress(awaitsMessages: true, viewIsLoading: false, viewHasEntries: false))
    }

    func testALoadedViewNeverShowsTheProgress() {
        for (isLoading, hasEntries) in [(false, false), (false, true), (true, false), (true, true)] {
            XCTAssertFalse(chatHistoryShowsLoadingProgress(awaitsMessages: false, viewIsLoading: isLoading, viewHasEntries: hasEntries))
        }
    }
}
