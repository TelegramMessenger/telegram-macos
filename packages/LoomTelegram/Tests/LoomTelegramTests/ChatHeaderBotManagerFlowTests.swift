import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderBotManagerFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The 30 pt bot avatar sits 25 pt from the leading edge, the name (13 medium) and the access status (13 grayText) start 11 pt after it",
        "STOP/START is a pill sized to its title plus 8x4, 10 pt before the settings button, hidden when the bot can neither reply nor is paused",
        "A click on the panel opens the manage link, STOP/START toggles the pause, the settings button opens the Manage / Revoke menu",
        "The settings button sits 10 pt from the trailing edge; the text ends 10 pt before the pill (or the settings button)",
    ]

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private final class Calls {
        var taps: [String] = []
    }

    private func run(showStop: Bool) throws -> (LoomRuntime, Calls) {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.botmanager.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.record(["avatar": .string("peer:1"), "title": .string("Support Bot"), "status": .string("bot manages this chat"), "stop": .string("STOP"), "showStop": .bool(showStop),
                          "stopWidth": .double(40), "stopHeight": .double(20), "setupWidth": .double(24), "setupY": .double(8)]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: 380, height: 40))
        return (runtime, calls)
    }

    func testLayoutAndActions() throws {
        let (runtime, calls) = try run(showStop: true)
        let setup = try XCTUnwrap(element("setup", in: runtime.root))
        XCTAssertEqual(setup.frame.minX, 380 - 10 - 24, legacyBehaviors[3])
        let stop = try XCTUnwrap(element("stop", in: runtime.root))
        XCTAssertEqual(stop.frame.minX, 380 - 10 - 24 - 10 - 40, legacyBehaviors[1])
        XCTAssertEqual(stop.frame.size, CGSize(width: 40, height: 20), legacyBehaviors[1])
        XCTAssertEqual(stop.frame.minY, 10, legacyBehaviors[1])
        for id in ["stop", "setup", "manage"] {
            let element = try XCTUnwrap(element(id, in: runtime.root))
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }
        XCTAssertEqual(calls.taps, ["toggleBotPaused", "botSettingsMenu", "manageBot"], legacyBehaviors[2])
        let setupButton = try XCTUnwrap(element("setup", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(setupButton.style.onMenu), on: setupButton)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps.last, "botSettingsMenu", "The settings menu also opens on right click, as legacy ImageButton.contextMenu does")
    }

    func testNoPillWhenTheBotOnlyReads() throws {
        let (runtime, _) = try run(showStop: false)
        XCTAssertNil(element("stop", in: runtime.root), legacyBehaviors[1])
    }
}
