import AppKit
import AvatarUI
import LoomCore
import LoomTelegram
import LoomUI
import RevealOptions
import XCTest
@testable import ChatListUI
import LoomCompiler

final class ChatListLoomSelectionTests: XCTestCase {
    private let rows = ["a", "b", "c", "d"]

    func testNavigationSelectionMatchesTheSameChatInEachFolder() {
        let peerId = ChatListLoomBench.sampleUsers(1)[0].id
        let opened = UIChatListEntryId.chatId(.chatList(peerId), peerId, -1)
        let allChats = ChatListLoomRows.key(.chatId(.chatList(peerId), peerId, 0))
        let firstFolder = ChatListLoomRows.key(.chatId(.chatList(peerId), peerId, 7))
        let secondFolder = ChatListLoomRows.key(.chatId(.chatList(peerId), peerId, 8))

        XCTAssertNotEqual(allChats, firstFolder)
        XCTAssertNotEqual(firstFolder, secondFolder)
        XCTAssertEqual(ChatListLoomRows.selectionKey(opened, folderId: 0), allChats)
        XCTAssertEqual(ChatListLoomRows.selectionKey(opened, folderId: 7), firstFolder)
        XCTAssertEqual(ChatListLoomRows.selectionKey(opened, folderId: 8), secondFolder)
    }

    func testNavigationSelectionPreservesTopicAndSpecialRowIdentity() {
        let peerId = ChatListLoomBench.sampleUsers(1)[0].id
        let openedTopic = UIChatListEntryId.chatId(.forum(42), peerId, -1)
        let topicRow = ChatListLoomRows.key(.chatId(.forum(42), peerId, 7))
        let otherTopicRow = ChatListLoomRows.key(.chatId(.forum(43), peerId, 7))

        XCTAssertEqual(ChatListLoomRows.selectionKey(openedTopic, folderId: 7), topicRow)
        XCTAssertNotEqual(ChatListLoomRows.selectionKey(openedTopic, folderId: 7), otherTopicRow)
        for id: UIChatListEntryId in [.forum(peerId), .aiAssistant, .aiChat(1), .empty] {
            XCTAssertEqual(ChatListLoomRows.selectionKey(id, folderId: 7), ChatListLoomRows.key(id))
        }
    }

    func testOptionDownWrapsLikeTableSelectNext() {
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: "b", direction: 1, wraps: true), ["c", "d", "a"])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: "d", direction: 1, wraps: true), ["a", "b", "c"])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: nil, direction: 1, wraps: true), rows)
    }

    func testOptionUpStopsAtTheTopAndNeedsASelection() {
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: "c", direction: -1, wraps: true), ["b", "a"])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: "a", direction: -1, wraps: true), [])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: nil, direction: -1, wraps: true), [])
    }

    func testControlTabStopsAtTheEnds() {
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: "d", direction: 1, wraps: false), [])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: "a", direction: -1, wraps: false), [])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: nil, direction: -1, wraps: false), ["d", "c", "b", "a"])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: "gone", direction: 1, wraps: false), rows)
    }

    func testOptionDownKeepsVisibleRowsStillAndRevealsTheNextRowAtTheBottom() throws {
        let list = try KeyboardList(selected: 5, height: 1_050)
        XCTAssertEqual(list.scroll.scrollOffset.y, 0)
        var offsets: [CGFloat] = []
        list.view.onScroll = { offsets.append($0.scrollOffset.y) }

        for row in 6...15 {
            XCTAssertEqual(try list.move(1, wraps: true), "chat-\(row)")
            XCTAssertEqual(list.scroll.scrollOffset.y, 0, "Row \(row) is fully visible")
        }
        XCTAssertTrue(offsets.isEmpty)

        XCTAssertEqual(try list.move(1, wraps: true), "chat-16")
        XCTAssertEqual(list.scroll.scrollOffset.y, 70)
        XCTAssertEqual(list.view.absoluteFrame(try XCTUnwrap(list.view.element(id: "chat-16"))).maxY,
                       list.view.absoluteFrame(list.scroll).maxY)

        list.view.scroll(list.scroll, toOffset: 92, animated: false)
        XCTAssertEqual(try list.move(1, wraps: true), "chat-17")
        XCTAssertEqual(list.scroll.scrollOffset.y, 140)
    }

    func testOptionUpRevealsOnlyThePartClippedByTheHeader() throws {
        let list = try KeyboardList(selected: 7, height: 700, topInset: 90)
        list.view.scroll(list.scroll, toOffset: 372, animated: false)
        XCTAssertEqual(try list.move(-1, wraps: true), "chat-6")
        XCTAssertEqual(list.scroll.scrollOffset.y, 350)
        XCTAssertEqual(list.view.absoluteFrame(try XCTUnwrap(list.view.element(id: "chat-6"))).minY,
                       list.view.absoluteFrame(list.scroll).minY + 90)
    }

    func testControlTabKeepsVisibleRowsStillAtANonzeroOffset() throws {
        let list = try KeyboardList(selected: 10, height: 700)
        list.view.scroll(list.scroll, toOffset: 428, animated: false)

        XCTAssertEqual(try list.move(1, wraps: false), "chat-11")
        XCTAssertEqual(list.scroll.scrollOffset.y, 428)
        XCTAssertEqual(try list.move(-1, wraps: false), "chat-10")
        XCTAssertEqual(list.scroll.scrollOffset.y, 428)
    }

    func testKeyboardHighlightPreservesTheViewportUntilTargetLeavesIt() throws {
        let list = try KeyboardList(selected: 7, height: 700, topInset: 90)
        list.view.scroll(list.scroll, toOffset: 372, animated: false)

        ChatListKeyboardSelection.reveal("chat-7", in: list.view, topInset: 90, highlightDirection: 1, previous: "chat-6")
        XCTAssertEqual(list.scroll.scrollOffset.y, 372)

        ChatListKeyboardSelection.reveal("chat-15", in: list.view, topInset: 90, highlightDirection: 1, previous: "chat-14")
        XCTAssertEqual(list.scroll.scrollOffset.y, 910)

        ChatListKeyboardSelection.reveal("chat-13", in: list.view, topInset: 90, highlightDirection: -1, previous: "chat-14")
        XCTAssertEqual(list.scroll.scrollOffset.y, 370)
    }

    func testDropResolvesTheVisiblePeerAfterScrolling() throws {
        let list = try KeyboardList(selected: 7, height: 320, topInset: 60)
        let window = NSWindow(contentRect: list.view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = list.view
        window.contentView = view
        let peers = Dictionary(uniqueKeysWithValues: zip(["chat-7", "chat-8"], ChatListLoomBench.sampleUsers(2)))
        view.peerDropTargets = { [weak view] point in
            view?.chatListDropTarget(atWindowPoint: point) { peers[$0].map(PeerDropTarget.Item.peer) }
        }
        view.scroll(list.scroll, toOffset: 420, animated: false)
        for id in ["chat-7", "chat-8"] {
            let row = try XCTUnwrap(view.element(id: id))
            let rect = view.rect(of: row)
            let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            let target = try XCTUnwrap(PeerDropTarget.resolve(in: window, atWindowPoint: point))
            guard case let .peer(peer) = target.item else { return XCTFail("Expected a peer") }
            XCTAssertEqual(peer.id, peers[id]?.id)
            XCTAssertTrue(target.rect.contains(point))
        }
    }

    func testLiveTrackpadOffsetsMatchLegacyReveal() throws {
        let list = try KeyboardList(selected: 2, height: 700, swipeable: true)
        let view = list.view
        view.revealScrollInverted = { true }
        let row = try XCTUnwrap(view.element(id: "chat-1"))
        let layer = try XCTUnwrap(row.renderObject as? CALayer)
        let frame = view.absoluteFrame(row)
        let point = CGPoint(x: frame.midX, y: frame.midY)

        let legacyRow = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let legacy = RevealOptionsController(hostView: legacyRow)
        legacy.updateLayout(size: frame.size)
        legacy.setOptions(left: [], right: [RevealOption(key: 1, title: "Pin", icon: .none, color: .blue, iconColor: .white, textColor: .white)])
        XCTAssertTrue(legacy.begin(direction: -1))

        func wheel(_ phase: Int64, x: Int32 = 0, y: Int32 = 0, momentum: Int64 = 0) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }

        view.scrollWheel(with: try wheel(1), at: point)
        var translation: CGFloat = 0
        for (x, y) in [(Int32(-17), Int32(3)), (-24, -30), (-8, 4), (-12, -2), (9, 3)] {
            let event = try wheel(2, x: x, y: y)
            translation += event.scrollingDeltaX
            legacy.update(translation: translation)
            view.scrollWheel(with: event, at: point)
            XCTAssertEqual(layer.transform.m41, translation, accuracy: 0.01)
            XCTAssertEqual(layer.transform.m41, legacy.revealOffset, accuracy: 0.01)
            XCTAssertEqual(list.scroll.scrollOffset.y, 0)
        }
        legacy.end(translation: translation, cancelled: false)
        view.scrollWheel(with: try wheel(4), at: point)
        for phase in [Int64(1), 2, 3] {
            view.scrollWheel(with: try wheel(0, x: -4, y: -20, momentum: phase), at: point)
        }
        XCTAssertTrue(legacy.isOpen)
        XCTAssertTrue(view.isRevealOpen)
        XCTAssertEqual(list.scroll.scrollOffset.y, 0)
    }

    private struct KeyboardList {
        let keys: [String]
        let view: LoomView
        let scroll: Element
        let topInset: CGFloat

        init(selected: Int, height: CGFloat, topInset: CGFloat = 0, swipeable: Bool = false) throws {
            let keys = (1...30).map { "chat-\($0)" }
            self.keys = keys
            self.topInset = topInset
            let url = try XCTUnwrap(Bundle.module.url(forResource: "chatlist.list", withExtension: "loomb", subdirectory: "Loom"))
            let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
            let rows: [Value] = keys.enumerated().map { index, key in
                .record(["id": .string(key), "kind": .string("chat"), "title": .string(key), "next": .string(index + 1 < keys.count ? keys[index + 1] : ""),
                         "swipeTrailing": .list(swipeable ? [.record(["id": .string("pin"), "title": .string("Pin")])] : [])])
            }
            let head: [Value] = [.record(["id": .string("space"), "kind": .string("space")])]
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("chatList.rows") { _, _, update in
                update(.record(["head": .list(head), "pinned": .list(Array(rows.prefix(2))), "rest": .list(Array(rows.dropFirst(2)))]))
                return {}
            }
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            view = LoomView(document: document, initialState: ["selected": .string(keys[selected - 1]), "spaceHeight": .double(Double(topInset))],
                            frame: NSRect(x: 0, y: 0, width: 380, height: height), native: context, trust: .app)
            view.hostedViewsFollowScroll = true
            view.updateNow()
            scroll = try XCTUnwrap(view.firstScroll())
            XCTAssertEqual(scroll.contentSize.height, 30 * 70 + topInset)
        }

        func move(_ direction: Int, wraps: Bool) throws -> String {
            let selected = view.runtime.value(of: "selected")?.asString
            let key = ChatListKeyboardSelection.move(rows: keys, selected: selected, direction: direction, wraps: wraps, in: view, topInset: topInset) { key in
                view.runtime.set("selected", .string(key))
                return key
            }
            view.updateNow()
            return try XCTUnwrap(key)
        }
    }
}
