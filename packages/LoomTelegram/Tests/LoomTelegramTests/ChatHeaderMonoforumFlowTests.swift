import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderMonoforumFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The topics toggle is a 40x40 button at the leading edge (MonoforumHorizontalView toggleButton) that switches the topics view (chatInteraction.toggleMonoforumState)",
        "The segment strip starts 40 pt in; the All / New Chat tab has no leading inset and 10 pt after its title; topic tabs have 10 pt on both sides",
        "Titles sit 2 pt above the vertical centre of the 40 pt strip (ScrollableSegmentItem insets top 3, bottom 5)",
        "A click on a tab selects it: the first tab clears the thread, a topic tab opens its thread (chatInteraction.updateChatLocationThread)",
        "Right click on a topic tab opens chatInteraction.monoforumMenuItems for it; the first tab has no menu",
        "The selected tab carries the 6 pt accent selector at y 37 (half under the bottom edge), as wide as its title and badge",
        "Unread and pinned badges sit 5 pt after the title, 2 pt above it",
    ]

    private final class Calls {
        var taps: [String] = []
        var moveArguments: [Value]?
    }

    private func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func make(_ calls: Calls, topicIds: (Int, Int) = (11, 12), selectedId: Int = 11, pinned: Bool = false) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.monoforum.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let items: [Value] = [
            .record(["id": .int(topicIds.0), "label": .string("Topic"),
                     "spans": .list([.record(["text": .string("🤡"), "emoji": .string("monoforum.emoji.42")]), .record(["text": .string("  Topic")])]),
                     "pinnedIndex": pinned ? .int(0) : .null,
                     "icon": .string("badge"), "iconW": .double(19), "iconH": .double(17)]),
            .record(["id": .int(topicIds.1), "label": .string("Other"),
                     "spans": .list([.record(["text": .string("🤡"), "emoji": .string("monoforum.topic.12")]), .record(["text": .string("  Other")])]),
                     "pinnedIndex": pinned ? .int(1) : .null, "icon": .string("")]),
        ]
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.record(["toggle": .string("toggle"), "toggleW": .double(20), "toggleH": .double(20),
                          "lineHeight": .double(18), "items": .list(items), "selectedId": .int(selectedId)]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in
            if action == .moveMonoforum {
                calls.moveArguments = arguments
            } else {
                calls.taps.append(chatHeaderActionDescription(action, arguments))
            }
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 40))
        return runtime
    }

    func testToggleSwitchesTheTopicsView() throws {
        let calls = Calls()
        let runtime = try make(calls)
        let toggle = try XCTUnwrap(element("toggle", in: runtime.root))
        XCTAssertEqual(toggle.frame, CGRect(x: 0, y: 0, width: 40, height: 40), legacyBehaviors[0])
        runtime.perform(action: try XCTUnwrap(toggle.style.onTap), on: toggle)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["toggleMonoforum"], legacyBehaviors[0])
    }

    func testTabsStartAfterTheToggleAndSelect() throws {
        let calls = Calls()
        let runtime = try make(calls)
        let all = try XCTUnwrap(element("mf.0", in: runtime.root))
        let topic = try XCTUnwrap(element("mf.1", in: runtime.root))
        let other = try XCTUnwrap(element("mf.2", in: runtime.root))
        XCTAssertEqual(frameInRoot(all).minX, 40, legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(all).height, 40, legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(topic).minX, frameInRoot(all).maxX, legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(other).minX, frameInRoot(topic).maxX, legacyBehaviors[1])
        for e in [all, topic, other] {
            runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
            _ = runtime.flush()
        }
        XCTAssertEqual(calls.taps, ["selectMonoforum.0", "selectMonoforum.1", "selectMonoforum.2"], legacyBehaviors[3])
    }

    func testTitleSitsAboveCentreAndBadgeFollowsIt() throws {
        let runtime = try make(Calls())
        let topic = try XCTUnwrap(element("mf.1", in: runtime.root))
        var text: Element?
        var badge: Element?
        topic.forEachDescendant { e in
            if text == nil, e.kind == .text { text = e }
            if badge == nil, e.kind == .image, e.style.image == "badge" { badge = e }
        }
        let title = try XCTUnwrap(text)
        XCTAssertEqual(frameInRoot(title).minY, 9, legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(title).minX, frameInRoot(topic).minX + 10, legacyBehaviors[1])
        let icon = try XCTUnwrap(badge)
        XCTAssertEqual(frameInRoot(icon).minX, frameInRoot(title).maxX + 5, legacyBehaviors[6])
        XCTAssertEqual(icon.frame.size, CGSize(width: 19, height: 17), legacyBehaviors[6])
    }

    func testOnlyTopicTabsOpenTheMenu() throws {
        let calls = Calls()
        let runtime = try make(calls)
        for id in ["mf.0", "mf.1"] {
            let e = try XCTUnwrap(element(id, in: runtime.root))
            runtime.perform(action: try XCTUnwrap(e.style.onMenu), on: e)
            _ = runtime.flush()
        }
        XCTAssertEqual(calls.taps, ["monoforumMenu.1"], legacyBehaviors[4])
    }

    func testReorderSendsNumericBoundsOffsetByTheMovableSlice() throws {
        let calls = Calls()
        let runtime = try make(calls, pinned: true)
        var loop: Element?
        runtime.root.forEachDescendant { element in
            if element.style.onMove != nil { loop = element }
        }
        let reorder = try XCTUnwrap(loop)
        runtime.performMove(reorder, from: 0, to: 1)
        _ = runtime.flush()
        let values = try XCTUnwrap(calls.moveArguments)
        XCTAssertEqual(values.first, .string(""))
        XCTAssertEqual(values.dropFirst().map(\.asDouble), [1, 2])
        XCTAssertTrue(values.dropFirst().allSatisfy { $0.asString == nil })
    }

    func testSelectedTabCarriesTheSelector() throws {
        let runtime = try make(Calls())
        let topic = try XCTUnwrap(element("mf.1", in: runtime.root))
        var selector: Element?
        topic.forEachDescendant { e in
            if selector == nil, e.kind == .rect { selector = e }
        }
        let bar = try XCTUnwrap(selector, legacyBehaviors[5])
        XCTAssertEqual(frameInRoot(bar).minY, 37, legacyBehaviors[5])
        XCTAssertEqual(bar.frame.height, 6, legacyBehaviors[5])
        XCTAssertEqual(frameInRoot(bar).minX, frameInRoot(topic).minX + 10, legacyBehaviors[5])
        XCTAssertEqual(frameInRoot(bar).maxX, frameInRoot(topic).maxX - 10, legacyBehaviors[5])
        let all = try XCTUnwrap(element("mf.0", in: runtime.root))
        var other: Element?
        all.forEachDescendant { e in
            if other == nil, e.kind == .rect { other = e }
        }
        XCTAssertNil(other, legacyBehaviors[5])
    }

    func testAdjacentLargeTopicIdsOnlySelectTheExactTopic() throws {
        let runtime = try make(Calls(), topicIds: (9007199254740992, 9007199254740993), selectedId: 9007199254740993)
        let first = try XCTUnwrap(element("mf.1", in: runtime.root))
        let second = try XCTUnwrap(element("mf.2", in: runtime.root))
        for (tab, expected) in [(first, false), (second, true)] {
            var hasSelector = false
            tab.forEachDescendant { element in
                if element.kind == .rect { hasSelector = true }
            }
            XCTAssertEqual(hasSelector, expected)
        }
    }
}
