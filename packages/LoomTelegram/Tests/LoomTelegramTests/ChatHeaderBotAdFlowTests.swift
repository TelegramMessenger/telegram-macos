import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderBotAdFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "\"Ad\" (13 medium) at 20, 10, then the \"what's this?\" capsule (11 pt on 20 % accent, 8 x 4 padding) 5 pt after it",
        "The bot's name 4 pt below, then the ad text (the legacy InteractiveTextView with entities and custom emoji, hosted) 4 pt below that",
        "A click on the panel opens the ad link and records the click",
        "A click on the capsule or a right click opens the message menu",
        "Without media the close button (36 pt, 40 pt from the trailing edge) hides ads for Premium or opens Premium; with media a 40 pt rounded thumbnail sits 60 pt from the trailing edge",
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

    private func run(media: Bool) throws -> (LoomRuntime, Calls) {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.botad.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let panel: Value = .record(["ad": .string("Ad"), "adWidth": .double(16), "adHeight": .double(17), "what": .string("what's this?"), "whatWidth": .double(60), "whatHeight": .double(14),
                                    "header": .string("Reading Club Bot"), "headerWidth": .double(120), "headerHeight": .double(17), "textWidth": .double(300), "textHeight": .double(17),
                                    "height": .double(79), "media": .bool(media), "dismiss": .string(""), "dismissWidth": .double(20), "dismissHeight": .double(20)])
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(panel)
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: 380, height: 79))
        return (runtime, calls)
    }

    func testOpenMenuAndDismiss() throws {
        let (runtime, calls) = try run(media: false)
        let what = try XCTUnwrap(element("what", in: runtime.root))
        XCTAssertEqual(what.frame.size, CGSize(width: 68, height: 18), legacyBehaviors[0])
        let text = try XCTUnwrap(media("ad:text", in: runtime.root))
        XCTAssertEqual(text.frame.size, CGSize(width: 300, height: 17), legacyBehaviors[1])
        let open = try XCTUnwrap(element("open", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(open.style.onTap), on: open)
        _ = runtime.flush()
        runtime.perform(action: try XCTUnwrap(what.style.onTap), on: what)
        _ = runtime.flush()
        runtime.perform(action: try XCTUnwrap(open.style.onMenu), on: open)
        _ = runtime.flush()
        let dismiss = try XCTUnwrap(element("dismiss", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["openBotAd", "botAdMenu", "botAdMenu", "dismissBotAd"], legacyBehaviors[2])
    }

    func testMediaReplacesTheCloseButton() throws {
        let (runtime, _) = try run(media: true)
        XCTAssertNil(element("dismiss", in: runtime.root), legacyBehaviors[4])
        XCTAssertNotNil(media("ad:media", in: runtime.root), legacyBehaviors[4])
    }
}
