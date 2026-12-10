import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderPinnedFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The pinned message preview (legacy ChatAccessoryView + ReplyModel, hosted) starts at x 24, as wide as the panel minus 40 and minus the 30 pt cross or the inline button",
        "The vertical particle list (count and selected index) sits at x 22, y 5, 2 x 30",
        "A click on the panel focuses the pinned message, or scrolls to the first message in its own thread",
        "The cross (one pinned message: unpin; several: the pinned list icon opens the pinned messages) sits 10 pt from the trailing edge",
        "A telegram_call link or a single reply-markup button replaces the cross with an accent capsule button that runs it",
        "Right click opens the Hide Pinned menu",
        "Bot task chats (custom chat contents) show the neural activity view 7 pt from the trailing edge and no cross",
        "Loom preview: the legacy ChatAccessoryView container (38 pt, centred: y 1) clipped to the content area at x 24; header at (8 + media inset, 2), message one line below it at x 8 (+ the 36 pt cutout with media), both one line",
        "Loom preview: the 30 x 30 media thumbnail at (8, 4) of the container; header and message move right by 36 pt",
        "Loom preview: on a pinned message change the old container slides out by its height (up for a newer message) and fades, the new one fades in place, both 0.2 s easeInEaseOut",
        "Loom preview: a poll message puts the poll icon at the text's x and moves the text right by the icon width + 4",
    ]

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private func media(_ name: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.kind == .media, element.style.image == name { found = element }
        }
        return found
    }

    private final class Calls {
        var taps: [String] = []
    }

    private func run(_ panel: Value, width: CGFloat = 380) throws -> (LoomRuntime, Calls) {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.pinned.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(panel)
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let environment = DefaultEnvironment(strings: ["VoiceOver.Common.Close": "Close", "Chat.Title.PinnedMessages_other": "%d Pinned Messages"])
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: width, height: 40))
        return (runtime, calls)
    }

    private func panel(count: Int = 1, button: String? = nil, buttonWidth: Double = 0, tasks: Bool = false, items: [Value] = []) -> Value {
        .record(["dismiss": .string(""), "dismissWidth": .double(16), "dismissHeight": .double(16),
                 "totalCount": .int(count), "scale": .double(2), "markupTitle": button.map(Value.string) ?? .null,
                 "buttonWidth": .double(buttonWidth), "buttonHeight": .double(25), "tasks": .bool(tasks), "nativeLabel": .string("Pinned message"),
                 "previewWidth": .double(310), "items": .list(items)])
    }

    private func item(key: String, leaving: Bool? = nil, entering: Bool = false, media: Bool = false, poll: Bool = false,
                      messageLabel: String = "The reading club meets on Thursday") -> Value {
        let inset: Double = media ? 36 : 0
        let pollWidth: Double = poll ? 12 : 0
        return .record(LoomRecord([
            "key": .string(key), "height": .double(38), "leaving": leaving.map(Value.bool) ?? .null, "entering": .bool(entering),
            "header": .list([.record(["text": .string("Pinned Message"), "weight": .string("medium"), "size": .double(13)])]),
            "headerHeight": .double(16), "headerLabel": .string("Pinned Message"),
            "message": .list([.record(["text": .string("The reading club meets on Thursday"), "size": .double(13)])]),
            "messageHeight": .double(16), "messageLabel": .string(messageLabel),
            "mediaInset": .double(inset), "hasMedia": .bool(media), "thumbImage": .string(media ? "media:pinned.\(key)" : ""), "thumbRound": .bool(false),
            "poll": .string(poll ? "poll" : ""), "hasPoll": .bool(poll), "pollW": .double(pollWidth), "pollH": .double(12),
        ]))
    }

    private func texts(_ root: Element) -> [Element] {
        var found: [Element] = []
        root.forEachDescendant { if $0.kind == .text { found.append($0) } }
        return found
    }

    func testLoomPreviewPlacesHeaderAndMessageLikeTheAccessoryView() throws {
        let (runtime, calls) = try run(panel(items: [item(key: "1")]))
        XCTAssertNil(media("pinned:content", in: runtime.root), legacyBehaviors[7])
        let lines = texts(runtime.root)
        XCTAssertEqual(lines.count, 2, legacyBehaviors[7])
        XCTAssertEqual(lines[0].frame.minX, 8, legacyBehaviors[7])
        XCTAssertEqual(lines[0].frame.minY, 2, legacyBehaviors[7])
        XCTAssertEqual(lines[1].frame.minX, 8, legacyBehaviors[7])
        XCTAssertEqual(lines[1].frame.minY, 18, legacyBehaviors[7])
        let container = try XCTUnwrap(lines[0].parent)
        XCTAssertEqual(container.frame.size, CGSize(width: 310, height: 38), legacyBehaviors[7])
        XCTAssertEqual(container.style.offsetY, 1, legacyBehaviors[7])
        var clipCandidate = container.parent
        while let candidate = clipCandidate, candidate.kind.isTransparent { clipCandidate = candidate.parent }
        let clip = try XCTUnwrap(clipCandidate)
        XCTAssertEqual(clip.frame.minX, 24, legacyBehaviors[7])
        XCTAssertEqual(clip.frame.width, 310, legacyBehaviors[7])
        let open = try XCTUnwrap(element("open", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(open.style.onTap), on: open)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["openPinned"], legacyBehaviors[2])
    }

    func testLoomPreviewThumbnailAndPoll() throws {
        let (runtime, _) = try run(panel(items: [item(key: "4", media: true, poll: true)]))
        var renderedThumb: Element?
        runtime.root.forEachDescendant { if $0.kind == .image, $0.style.image == "media:pinned.4" { renderedThumb = $0 } }
        let thumb = try XCTUnwrap(renderedThumb)
        XCTAssertNil(media("pinned:thumb:4", in: runtime.root))
        XCTAssertEqual(thumb.frame, CGRect(x: 8, y: 4, width: 30, height: 30), legacyBehaviors[8])
        let lines = texts(runtime.root)
        XCTAssertEqual(lines[0].frame.minX, 44, legacyBehaviors[8])
        XCTAssertEqual(lines[1].frame.minX, 44 + 16, legacyBehaviors[10])
        var poll: Element?
        runtime.root.forEachDescendant { if $0.kind == .image, $0.style.image == "poll" { poll = $0 } }
        XCTAssertEqual(try XCTUnwrap(poll).frame.origin, CGPoint(x: 44, y: 21), legacyBehaviors[10])
    }

    func testLoomPreviewSlideKeepsTheLeavingContainerAboveAndFadesIt() throws {
        let (runtime, _) = try run(panel(items: [item(key: "1", leaving: true), item(key: "2", entering: true)]))
        let containers = texts(runtime.root).filter { $0.frame.minY == 2 }.compactMap { $0.parent }
        XCTAssertEqual(containers.count, 2, legacyBehaviors[9])
        XCTAssertEqual(containers.map { $0.style.offsetY }, [-38, 1], legacyBehaviors[9])
        XCTAssertEqual(containers.map { $0.style.opacity }, [0, 1], legacyBehaviors[9])
        XCTAssertEqual(containers.map { $0.style.transition }, ["fade|fade", "fade|fade"], legacyBehaviors[9])
    }

    func testAccessibilityUsesTheCurrentPreviewAndPinCount() throws {
        let (runtime, _) = try run(panel(count: 127, items: [
            item(key: "1", leaving: true, messageLabel: "Outgoing preview"),
            item(key: "2", entering: true, messageLabel: "هذا نص طويل لرسالة مثبتة مع اسم طويل מאוד"),
        ]))
        let open = try XCTUnwrap(element("open", in: runtime.root))
        let dismiss = try XCTUnwrap(element("dismiss", in: runtime.root))
        XCTAssertEqual(open.style.accessibilityLabel, "Pinned Message. هذا نص طويل لرسالة مثبتة مع اسم طويل מאוד")
        XCTAssertEqual(open.style.accessibilityRole, "groupWithChildren")
        XCTAssertEqual(dismiss.style.accessibilityLabel, "127 Pinned Messages")
    }

    func testPanelOpensDismissesAndShowsTheMenu() throws {
        let (runtime, calls) = try run(panel())
        let content = try XCTUnwrap(media("pinned:content", in: runtime.root))
        XCTAssertEqual(content.frame.minX, 24, legacyBehaviors[0])
        XCTAssertEqual(content.frame.width, 380 - 70, legacyBehaviors[0])
        let particles = try XCTUnwrap(media("pinned:particles", in: runtime.root))
        XCTAssertEqual(particles.frame, CGRect(x: 22, y: 5, width: 2, height: 30), legacyBehaviors[1])
        let open = try XCTUnwrap(element("open", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(open.style.onTap), on: open)
        _ = runtime.flush()
        let dismiss = try XCTUnwrap(element("dismiss", in: runtime.root))
        XCTAssertEqual(dismiss.frame.minX, 380 - 10 - 16, legacyBehaviors[3])
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        _ = runtime.flush()
        runtime.perform(action: try XCTUnwrap(open.style.onMenu), on: open)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["openPinned", "dismissPinned", "pinnedMenu"], legacyBehaviors[2] + "; " + legacyBehaviors[5])
    }

    func testInlineButtonReplacesTheCross() throws {
        let (runtime, calls) = try run(panel(button: "Join", buttonWidth: 58))
        XCTAssertNil(element("dismiss", in: runtime.root), legacyBehaviors[4])
        let button = try XCTUnwrap(element("button", in: runtime.root))
        XCTAssertEqual(button.frame.minX, 380 - 10 - 58, legacyBehaviors[4])
        XCTAssertEqual(try XCTUnwrap(media("pinned:content", in: runtime.root)).frame.width, 380 - 40 - 58, legacyBehaviors[0])
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["activatePinnedButton"], legacyBehaviors[4])
    }

    func testTasksShowTheActivityInsteadOfTheCross() throws {
        let (runtime, _) = try run(panel(tasks: true))
        XCTAssertNil(element("dismiss", in: runtime.root), legacyBehaviors[6])
        XCTAssertEqual(try XCTUnwrap(media("pinned:tasks", in: runtime.root)).frame.minX, 380 - 7 - 34, legacyBehaviors[6])
        XCTAssertEqual(try XCTUnwrap(media("pinned:content", in: runtime.root)).frame.width, 380 - 70, legacyBehaviors[0])
    }
}
