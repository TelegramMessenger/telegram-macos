import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
@_spi(LoomTools) import LoomUI
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatListUI
import LoomCompiler

final class ChatListLoomSelectionTests: XCTestCase {
    func testUploadProgressKeepsTheMountedActivityIndicator() throws {
        TestTheme.scaledOnce
        let peer = EnginePeer(ChatListLoomBench.sampleUsers(1)[0])
        let list = try KeyboardList(selected: 1, height: 280), view = list.view
        func show(_ input: PeerInputActivity?) { list.show(input, of: peer) }
        show(nil); XCTAssertNil(view.element(withId: "chatlist-activity:chat-1"))
        show(.uploadingFile(progress: 1))
        let id = "chatlist-activity:chat-1", first = try XCTUnwrap(view.element(withId: id))
        func animated() -> [Element] { view.elements(where: { $0.style.keyframes != nil && sequence(first: $0, next: \.parent).contains { $0.style.id == id } }) }
        let bar = try XCTUnwrap(animated().first)
        for progress: Int32 in [15, 50, 98] { show(.uploadingFile(progress: progress)) }
        XCTAssertTrue(view.element(withId: id) === first && animated().first === bar)
        show(.recordingVoice)
        _ = try XCTUnwrap(view.element(withId: id)); let recording = animated()
        XCTAssertFalse(recording.contains { $0 === bar })
        XCTAssertEqual(recording.count, 3)
        show(nil); XCTAssertNil(view.element(withId: "chatlist-activity:chat-1"))
    }

    func testKeyboardSelectionScrollsTheViewport() throws {
        let list = try KeyboardList(selected: 5, height: 1_050)
        var offsets: [CGFloat] = []; list.view.followPageScroll { offsets.append($0.scrollOffset.y) }
        for row in 6...15 { try list.expectMove(1, to: row, offset: 0) }
        XCTAssertTrue(offsets.isEmpty)
        try list.expectMove(1, to: 16, offset: 70)
        list.scrollTo(92)
        try list.expectMove(1, to: 17, offset: 140)

        let nonZero = try KeyboardList(selected: 10, height: 700)
        nonZero.scrollTo(428)
        try nonZero.expectMove(1, wraps: false, to: 11, offset: 428)
        try nonZero.expectMove(-1, wraps: false, to: 10, offset: 428)

        let inset = try KeyboardList(selected: 7, height: 700, topInset: 90)
        inset.scrollTo(372)
        inset.expectReveal(7, after: 6, offset: 372)
        inset.expectReveal(15, after: 14, offset: 910)
        inset.expectReveal(13, after: 14, offset: 370)
        inset.scrollTo(372)
        try inset.expectMove(-1, to: 6, offset: 350)
    }

    func testARowOpenedByItsNumberStandsAboveTheBottomBar() throws {
        let list = try KeyboardList(selected: 1, height: 420)
        list.view.setScrollInsets(top: 0, bottom: 90)
        list.view.updateNow()
        XCTAssertEqual(list.scroll.contentInsetBottom, 90)
        list.expectReveal(4, offset: 0)
        list.expectReveal(9, offset: 300)
        list.expectReveal(6, offset: 300)
        list.expectReveal(1, offset: 0)
    }

    func testVisibleCountersIncludeTheForumAndOnlyItsOnscreenTopicsEvenAtZero() throws {
        let list = try KeyboardList(selected: 1, height: 140)
        let window = TestWindow.hosting(list.view)
        defer { window.close() }
        let users = ChatListLoomBench.sampleUsers(5)
        let topics = ChatListLoomBench.sampleTopicItems(users, base: 1_700_000_000)
        let forumId = topics[0].renderedPeer.peerId
        var items = Dictionary(uniqueKeysWithValues: zip(list.keys, topics))
        let visible = { ChatListMessageCounters.visibleThreads(in: list.view) { items[$0] } }
        XCTAssertEqual(visible(), [.init(peerId: forumId, threadId: nil), .init(peerId: forumId, threadId: topics[0].messages[0].threadId), .init(peerId: forumId, threadId: topics[1].messages[0].threadId)])
        list.scrollTo(175)
        XCTAssertEqual(visible(), [.init(peerId: forumId, threadId: nil), .init(peerId: forumId, threadId: topics[2].messages[0].threadId), .init(peerId: forumId, threadId: topics[3].messages[0].threadId), .init(peerId: forumId, threadId: topics[4].messages[0].threadId)])
        let chats = ChatListLoomBench.sampleItems(users, base: 1_700_000_000)
        items = Dictionary(uniqueKeysWithValues: zip(list.keys, chats))
        XCTAssertEqual(visible(), Set(chats[2...4].map { .init(peerId: $0.renderedPeer.peerId, threadId: nil) }))
        #if !os(macOS)
        (list.view as? LoomView)?.scrollerInsets.top = 35
        #endif
        list.view.setScrollInsets(top: 0, bottom: 35)
        list.view.updateNow()
        XCTAssertEqual(visible(), [.init(peerId: chats[3].renderedPeer.peerId, threadId: nil)])
        items.removeAll()
        XCTAssertTrue(visible().isEmpty)
    }

    func testADropFindsTheChatUnderThePointer() throws {
        let list = try KeyboardList(selected: 7, height: 320, topInset: 60)
        let view = list.view, window = TestWindow.hosting(view)
        defer { window.close() }
        let peers = Dictionary(uniqueKeysWithValues: zip(["chat-7", "chat-8"], ChatListLoomBench.sampleUsers(2)))
        ChatListDropTarget.register(view) { [weak view] point in view?.chatListDropTarget(atWindowPoint: point) { peers[$0].map(ChatListDropTarget.Item.peer) } }
        list.scrollTo(420)
        for id in ["chat-7", "chat-8"] {
            let rect = view.rect(of: try XCTUnwrap(view.element(withId: id)))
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
            let view = LoomPlatformView.openPage(document: try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram)), context: context, initialState: state, frame: CGRect(x: 0, y: 0, width: 380, height: 400), trust: .app)
            view.updateNow()
            return view.inspectionRows().filter { $0["selected"] as? Bool == true }.compactMap { $0["path"] as? String }
        }
        let rows = Value.list(["first", "second"].map { .record(["id": .string($0), "kind": .string("chat"), "title": .string($0), "label": .string($0), "swipe": .null]) })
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
}
