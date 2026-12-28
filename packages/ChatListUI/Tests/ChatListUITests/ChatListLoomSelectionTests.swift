import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatListUI
import LoomCompiler

final class ChatListLoomSelectionTests: XCTestCase {
    func testUploadProgressKeepsTheMountedActivityIndicator() throws {
        TestTheme.scaledOnce
        let peer = ChatListLoomBench.sampleUsers(1)[0]
        let list = try KeyboardList(selected: 1, height: 280), view = list.view
        func show(_ input: PeerInputActivity?) { list.show(input, of: peer) }
        show(nil); XCTAssertNil(view.element(id: "chatlist-activity:chat-1"))
        show(.uploadingFile(progress: 1))
        let first = try XCTUnwrap(view.element(id: "chatlist-activity:chat-1"))
        let bar = try XCTUnwrap(first.keyframed.first)
        for progress: Int32 in [15, 50, 98] { show(.uploadingFile(progress: progress)) }
        XCTAssertTrue(view.element(id: "chatlist-activity:chat-1") === first && first.keyframed.first === bar)
        show(.recordingVoice)
        let recording = try XCTUnwrap(view.element(id: "chatlist-activity:chat-1"))
        XCTAssertFalse(recording.keyframed.contains { $0 === bar })
        XCTAssertEqual(recording.keyframed.count, 3)
        show(nil); XCTAssertNil(view.element(id: "chatlist-activity:chat-1"))
    }

    func testKeyboardSelectionScrollsTheViewport() throws {
        let list = try KeyboardList(selected: 5, height: 1_050)
        var offsets: [CGFloat] = []; list.view.onScroll = { offsets.append($0.scrollOffset.y) }
        for row in 6...15 { XCTAssertEqual(try list.move(1, wraps: true), "chat-\(row)"); XCTAssertEqual(list.scroll.scrollOffset.y, 0) }
        XCTAssertTrue(offsets.isEmpty)
        XCTAssertEqual(try list.move(1, wraps: true), "chat-16"); XCTAssertEqual(list.scroll.scrollOffset.y, 70)
        list.view.scroll(list.scroll, toOffset: 92, animated: false)
        XCTAssertEqual(try list.move(1, wraps: true), "chat-17"); XCTAssertEqual(list.scroll.scrollOffset.y, 140)

        let insetList = try KeyboardList(selected: 7, height: 700, topInset: 90)
        insetList.view.scroll(insetList.scroll, toOffset: 372, animated: false)
        XCTAssertEqual(try insetList.move(-1, wraps: true), "chat-6"); XCTAssertEqual(insetList.scroll.scrollOffset.y, 350)

        let nonZero = try KeyboardList(selected: 10, height: 700)
        nonZero.view.scroll(nonZero.scroll, toOffset: 428, animated: false)
        XCTAssertEqual(try nonZero.move(1, wraps: false), "chat-11"); XCTAssertEqual(nonZero.scroll.scrollOffset.y, 428)
        XCTAssertEqual(try nonZero.move(-1, wraps: false), "chat-10"); XCTAssertEqual(nonZero.scroll.scrollOffset.y, 428)

        let hi = try KeyboardList(selected: 7, height: 700, topInset: 90)
        hi.view.scroll(hi.scroll, toOffset: 372, animated: false)
        ChatListKeyboardSelection.reveal("chat-7", in: hi.view, topInset: 90, highlightDirection: 1, previous: "chat-6")
        XCTAssertEqual(hi.scroll.scrollOffset.y, 372)
        ChatListKeyboardSelection.reveal("chat-15", in: hi.view, topInset: 90, highlightDirection: 1, previous: "chat-14")
        XCTAssertEqual(hi.scroll.scrollOffset.y, 910)
        ChatListKeyboardSelection.reveal("chat-13", in: hi.view, topInset: 90, highlightDirection: -1, previous: "chat-14")
        XCTAssertEqual(hi.scroll.scrollOffset.y, 370)
    }

    func testARowOpenedByItsNumberStandsAboveTheBottomBar() throws {
        let list = try KeyboardList(selected: 1, height: 420)
        list.scroll.contentInsetBottom = 90
        func reveal(_ row: Int) { ChatListKeyboardSelection.reveal("chat-\(row)", in: list.view, topInset: 0) }
        reveal(4); XCTAssertEqual(list.scroll.scrollOffset.y, 0)
        reveal(9); XCTAssertEqual(list.scroll.scrollOffset.y, 300)
        reveal(6); XCTAssertEqual(list.scroll.scrollOffset.y, 300)
        reveal(1); XCTAssertEqual(list.scroll.scrollOffset.y, 0)
    }

    func testVisibleCountersIncludeTheForumAndOnlyItsOnscreenTopicsEvenAtZero() throws {
        let list = try KeyboardList(selected: 1, height: 140)
        let window = TestWindow.hosting(list.view)
        defer { window.close() }
        let users = ChatListLoomBench.sampleUsers(5)
        let topics = ChatListLoomBench.sampleTopicItems(users, base: 1_700_000_000)
        let forum = PeerAndThreadId(peerId: topics[0].renderedPeer.peerId, threadId: nil)
        var items = Dictionary(uniqueKeysWithValues: zip(list.keys, topics))
        func visible() -> Set<PeerAndThreadId> {
            ChatListMessageCounters.visibleThreads(in: list.view) { items[$0] }
        }
        func topic(_ index: Int) -> PeerAndThreadId {
            PeerAndThreadId(peerId: forum.peerId, threadId: topics[index].messages[0].threadId)
        }
        XCTAssertEqual(visible(), [forum, topic(0), topic(1)])
        list.view.scroll(list.scroll, toOffset: 175, animated: false)
        XCTAssertEqual(visible(), [forum, topic(2), topic(3), topic(4)])
        let chats = ChatListLoomBench.sampleItems(users, base: 1_700_000_000)
        items = Dictionary(uniqueKeysWithValues: zip(list.keys, chats))
        XCTAssertEqual(visible(), Set(chats[2...4].map { PeerAndThreadId(peerId: $0.renderedPeer.peerId, threadId: nil) }))
        list.view.scrollerInsets.top = 35
        list.view.setScrollInsets(top: 0, bottom: 35)
        XCTAssertEqual(visible(), [PeerAndThreadId(peerId: chats[3].renderedPeer.peerId, threadId: nil)])
        items.removeAll()
        XCTAssertTrue(visible().isEmpty)
    }

    func testADropFindsTheChatUnderThePointer() throws {
        let list = try KeyboardList(selected: 7, height: 320, topInset: 60)
        let view = list.view, window = TestWindow.hosting(view)
        defer { window.close() }
        let peers = Dictionary(uniqueKeysWithValues: zip(["chat-7", "chat-8"], ChatListLoomBench.sampleUsers(2)))
        ChatListDropTarget.register(view) { [weak view] point in view?.chatListDropTarget(atWindowPoint: point) { peers[$0].map(ChatListDropTarget.Item.peer) } }
        view.scroll(list.scroll, toOffset: 420, animated: false)
        view.updateNow()
        for id in ["chat-7", "chat-8"] {
            let rect = view.rect(of: try XCTUnwrap(view.element(id: id)))
            let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            let target = try XCTUnwrap(ChatListDropTarget.resolve(in: window, atWindowPoint: point))
            guard case let .peer(peer) = target.item else { return XCTFail("Expected a peer") }
            XCTAssertEqual(peer.id, peers[id]?.id); XCTAssertTrue(target.rect.contains(point))
        }
    }
}
