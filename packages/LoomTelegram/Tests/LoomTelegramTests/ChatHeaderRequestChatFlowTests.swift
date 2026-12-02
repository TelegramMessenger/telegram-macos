import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderRequestChatFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The text (the **bold** names in medium, every ** marker removed as legacy detectBoldColorInString does) wraps to the panel width minus 60 pt and is centred",
        "A click anywhere on the panel shows the request info alert and opens the pending requests",
        "The dismiss cross sits 10 pt from the trailing edge and hides the peer status panel",
    ]

    private func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private final class Calls {
        var taps: [String] = []
        var dismissed = 0
    }

    func testTapOpensRequestsAndDismissHides() throws {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.requestchat.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let spans: Value = .list([
            .record(["text": .string("Anna"), "weight": .string("medium")]),
            .record(["text": .string(" is an admin of ")]),
            .record(["text": .string("Book Club"), "weight": .string("medium")]),
            .record(["text": .string(", a group you requested to join.")]),
        ])
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.record(["spans": spans, "text": .string("Anna is an admin of Book Club, a group you requested to join."), "dismissWidth": .double(16), "dismissY": .double(10)]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        libraries.implementAction("chatHeader.dismiss") { _, _ in calls.dismissed += 1 }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: 380, height: 36))

        let request = try XCTUnwrap(element("request", in: runtime.root))
        XCTAssertEqual(request.frame.size, CGSize(width: 380, height: 36), legacyBehaviors[1])
        var textWidth: CGFloat = 0
        request.forEachDescendant { if $0.kind == .text { textWidth = max(textWidth, $0.frame.width) } }
        XCTAssertLessThanOrEqual(textWidth, 320, legacyBehaviors[0])
        runtime.perform(action: try XCTUnwrap(request.style.onTap), on: request)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["requestChat"], legacyBehaviors[1])

        let dismiss = try XCTUnwrap(element("dismiss", in: runtime.root))
        XCTAssertEqual(dismiss.frame.minX, 380 - 10 - 16, legacyBehaviors[2])
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        _ = runtime.flush()
        XCTAssertEqual(calls.dismissed, 1, legacyBehaviors[2])
    }
}
