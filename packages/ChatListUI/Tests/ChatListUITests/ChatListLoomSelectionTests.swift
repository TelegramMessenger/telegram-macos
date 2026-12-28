import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
@_spi(LoomTools) import LoomUI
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
        let id = "chatlist-activity:chat-1", first = try XCTUnwrap(view.element(id: id))
        func animated() -> [Element] { view.elements(in: id, where: { $0.style.keyframes != nil }) }
        let bar = try XCTUnwrap(animated().first)
        for progress: Int32 in [15, 50, 98] { show(.uploadingFile(progress: progress)) }
        XCTAssertTrue(view.element(id: id) === first && animated().first === bar)
        show(.recordingVoice)
        _ = try XCTUnwrap(view.element(id: id)); let recording = animated()
        XCTAssertFalse(recording.contains { $0 === bar })
        XCTAssertEqual(recording.count, 3)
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

    func testAScreenReaderHearsWhichRowIsOpen() throws {
        func chosen(_ name: String, _ state: [String: Value]) throws -> [String] {
            let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom"))
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = LoomTelegramLibraries.registry()
            let view = LoomView(document: try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram)), context: context, initialState: state, frame: CGRect(x: 0, y: 0, width: 380, height: 400), trust: .app)
            view.updateNow()
            return view.inspectionRows().filter { $0["selected"] as? Bool == true }.compactMap { $0["path"] as? String }
        }
        let rows = Value.list(["first", "second"].map { .record(["id": .string($0), "kind": .string("chat"), "title": .string($0), "label": .string($0), "next": .string(""), "swipe": .null]) })
        let peers = Value.list(["first", "second"].map { .record(["id": .string($0), "title": .string($0), "presence": .null]) })
        let contacts = Value.record(["ready": .bool(true), "items": peers, "now": .int(100), "timeDifference": .int(0)])
        let documents: [(String) throws -> [String]] = [
            { try chosen("chatlist.list", ["rows": .record(["head": .list([]), "pinned": .list([]), "rest": rows]), "selected": .string($0)]) },
            { try chosen("forum.sidebar.rows", ["rows": rows, "selected": .string($0)]) },
            { try chosen("contacts.list", ["visible": .bool(true), "data": contacts, "selection": .string($0)]) }
        ]
        for paths in documents {
            let first = try paths("first"), second = try paths("second")
            XCTAssertEqual([first.count, second.count], [1, 1], "\(first) \(second)")
            XCTAssertNotEqual(first, second)
        }
    }

    func testChatRowsWaitForOpenBeforeHighlighting() {
        let size = CGSize(width: 320, height: 60), user = ChatListLoomBench.sampleUsers(1)[0]
        let chat = ChatListRowItem(size, context: SearchCaptionTestContext(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))), stableId: .chatId(.chatList(user.id), user.id, 0), mode: .chat, messages: [], renderedPeer: EngineRenderedPeer(peer: EnginePeer(user)))
        XCTAssertFalse(ChatListSession<SearchCaptionTestContext>.selectsBeforeOpen(chat))
        XCTAssertTrue(ChatListSession<SearchCaptionTestContext>.selectsBeforeOpen(ChatListRow(size, stableId: UIChatListEntryId.auction)))
        XCTAssertFalse(ChatListSession<SearchCaptionTestContext>.selectsBeforeOpen(ChatListRow(size, stableId: UIChatListEntryId.grace)))
    }
}
