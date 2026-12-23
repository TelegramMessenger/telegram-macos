import AppKit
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
    private let rows = ["a", "b", "c", "d"]

    func testUploadProgressKeepsTheMountedActivityIndicator() throws {
        UITestBootstrap.install()
        let peer = ChatListLoomBench.sampleUsers(1)[0]
        let list = try KeyboardList(selected: 1, height: 280), view = list.view
        func show(_ input: PeerInputActivity?) {
            let activity = ChatListLoomRows.activityRecord(input.map { [PeerListState.InputActivities.Activity(peer, $0)] } ?? [], peerId: peer.id)
            let row = Value.record(["id": .string("chat-1"), "kind": .string("chat"), "title": .string("Upload"), "activity": activity.record, "typing": .string(activity.key), "next": .string("")])
            view.runtime.set("rows", .record(["head": .list([]), "pinned": .list([]), "rest": .list([row])]))
            view.updateNow()
        }
        show(nil); XCTAssertNil(view.element(id: "chatlist-activity:chat-1"))
        show(.uploadingFile(progress: 1))
        let first = try XCTUnwrap(view.element(id: "chatlist-activity:chat-1"))
        func keyframed(_ element: Element) -> [Element] { element.children.flatMap { ($0.style.keyframes != nil ? [$0] : []) + keyframed($0) } }
        let bar = try XCTUnwrap(keyframed(first).first), barLayer = try XCTUnwrap(bar.renderObject as? CALayer)
        XCTAssertNotNil(barLayer.animation(forKey: "loom.kf.x"))
        for progress: Int32 in [15, 50, 98] { show(.uploadingFile(progress: progress)) }
        XCTAssertTrue(view.element(id: "chatlist-activity:chat-1") === first && bar.renderObject as? CALayer === barLayer && barLayer.superlayer != nil)
        show(.recordingVoice)
        let recording = try XCTUnwrap(view.element(id: "chatlist-activity:chat-1"))
        XCTAssertFalse(keyframed(recording).contains { $0 === bar })
        XCTAssertTrue(keyframed(recording).contains { ($0.renderObject as? CALayer)?.animation(forKey: "loom.kf.width") != nil })
        show(nil); XCTAssertNil(view.element(id: "chatlist-activity:chat-1"))
    }

    func testKeyboardSelectionTargetsAndViewportScrolling() throws {
        let cases: [(String?, Int, Bool, [String])] = [
            ("b", 1, true, ["c", "d", "a"]), ("d", 1, true, ["a", "b", "c"]), (nil, 1, true, rows),
            ("c", -1, true, ["b", "a"]), ("a", -1, true, []), (nil, -1, true, []),
            ("d", 1, false, []), ("a", -1, false, []), (nil, -1, false, ["d", "c", "b", "a"]), ("gone", 1, false, rows),
        ]
        for (sel, dir, wraps, expected) in cases {
            XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: sel, direction: dir, wraps: wraps), expected)
        }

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

    func testVisibleCountersIncludeTheForumAndOnlyItsOnscreenTopicsEvenAtZero() throws {
        let list = try KeyboardList(selected: 1, height: 140)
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

    func testDropResolutionAndLiveTrackpadSwipeOffsets() throws {
        let list = try KeyboardList(selected: 7, height: 320, topInset: 60)
        let window = NSWindow(contentRect: list.view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let view = list.view; window.contentView = view
        let peers = Dictionary(uniqueKeysWithValues: zip(["chat-7", "chat-8"], ChatListLoomBench.sampleUsers(2)))
        ChatListDropTarget.register(view) { [weak view] point in view?.chatListDropTarget(atWindowPoint: point) { peers[$0].map(ChatListDropTarget.Item.peer) } }
        view.scroll(list.scroll, toOffset: 420, animated: false)
        for id in ["chat-7", "chat-8"] {
            let rect = view.rect(of: try XCTUnwrap(view.element(id: id)))
            let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            let target = try XCTUnwrap(ChatListDropTarget.resolve(in: window, atWindowPoint: point))
            guard case let .peer(peer) = target.item else { return XCTFail("Expected a peer") }
            XCTAssertEqual(peer.id, peers[id]?.id); XCTAssertTrue(target.rect.contains(point))
        }

        let swipeList = try KeyboardList(selected: 2, height: 700, swipeable: true), sview = swipeList.view
        sview.revealScrollInverted = { true }
        let row = try XCTUnwrap(sview.element(id: "chat-1")), layer = try XCTUnwrap(row.renderObject as? CALayer)
        let frame = sview.absoluteFrame(row), point = CGPoint(x: frame.midX, y: frame.midY)
        func wheel(_ phase: Int64, x: Int32 = 0, y: Int32 = 0, momentum: Int64 = 0) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        sview.scrollWheel(with: try wheel(1), at: point)
        var translation: CGFloat = 0
        for (x, y) in [(Int32(-17), Int32(3)), (-24, -30), (-8, 4), (-12, -2), (9, 3)] {
            let event = try wheel(2, x: x, y: y); translation += event.scrollingDeltaX
            sview.scrollWheel(with: event, at: point)
            XCTAssertEqual(layer.transform.m41, translation, accuracy: 0.01); XCTAssertEqual(swipeList.scroll.scrollOffset.y, 0)
        }
        sview.scrollWheel(with: try wheel(4), at: point)
        for phase in [Int64(1), 2, 3] { sview.scrollWheel(with: try wheel(0, x: -4, y: -20, momentum: phase), at: point) }
        XCTAssertTrue(sview.isRevealOpen); XCTAssertEqual(swipeList.scroll.scrollOffset.y, 0)
    }

    private struct KeyboardList {
        let keys: [String], view: LoomView, scroll: Element, topInset: CGFloat
        init(selected: Int, height: CGFloat, topInset: CGFloat = 0, swipeable: Bool = false) throws {
            let keys = (1...30).map { "chat-\($0)" }; self.keys = keys; self.topInset = topInset
            let url = try XCTUnwrap(Bundle.module.url(forResource: "chatlist.list", withExtension: "loomb", subdirectory: "Loom"))
            let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
            let rows: [Value] = keys.enumerated().map { i, key in .record(["id": .string(key), "kind": .string("chat"), "title": .string(key), "next": .string(i + 1 < keys.count ? keys[i + 1] : ""), "swipe": swipeable ? .record(["topic": true]) : .null]) }
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("chats.dialogRows") { _, _, update in update(.record(["head": .list([.record(["id": .string("space"), "kind": .string("space")])]), "pinned": .list(Array(rows.prefix(2))), "rest": .list(Array(rows.dropFirst(2)))])); return {} }
            var context = LoomUIContext(theme: .light, localize: { $0 == "ChatList.Swiping.Mute" ? "Mute" : $0 }); context.libraries = libraries
            view = LoomView(document: document, context: context, initialState: ["selected": .string(keys[selected - 1]), "spaceHeight": .double(Double(topInset))], frame: NSRect(x: 0, y: 0, width: 380, height: height), trust: .app)
            view.hostedViewsFollowScroll = true; view.updateNow()
            scroll = try XCTUnwrap(view.firstScroll()); XCTAssertEqual(scroll.contentSize.height, 30 * 70 + topInset)
        }
        func move(_ direction: Int, wraps: Bool) throws -> String {
            let key = ChatListKeyboardSelection.move(rows: keys, selected: view.runtime.value(of: "selected")?.asString, direction: direction, wraps: wraps, in: view, topInset: topInset) { view.runtime.set("selected", .string($0)); return $0 }
            view.updateNow(); return try XCTUnwrap(key)
        }
    }
}
