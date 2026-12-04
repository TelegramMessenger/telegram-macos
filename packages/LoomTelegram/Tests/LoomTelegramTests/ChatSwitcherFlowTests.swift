import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatSwitcherFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the switcher opens with the up to 8 preloaded recent chats and selects the second one (selectedIndex = min(1, count - 1)): testOpensOnTheSecondChatAndStepsWrap, testASingleChatStaysSelected",
        "Ctrl+Tab while it is open selects the next chat and Ctrl+Shift+Tab the previous one, wrapping at both ends (selectNext/selectPrevious): testOpensOnTheSecondChatAndStepsWrap",
        "releasing Control opens the selected chat (navigateToChat) and closes the switcher (the flagsChanged monitor -> confirmSelection): testReleasingControlOpensTheSelectedChat",
        "Return does the same as releasing Control: testReturnAndClickOpen",
        "a click on an avatar selects that chat and opens it: testReturnAndClickOpen",
        "Escape closes the switcher without opening anything (escapeKeyAction -> close); other keys go on: testOtherKeysPass",
        "VoiceOver announces the selected chat's title whenever the selection changes, including the first one: testOpensOnTheSecondChatAndStepsWrap, testASingleChatStaysSelected",
        "the chat opens once: a second Control release or Return after confirming does nothing (legacy opened it again, not copied): testReleasingControlOpensTheSelectedChat",
        "a clear, undimmed modal without a header; analytics screen macos.chat_switcher: testModalMeta",
    ]

    private final class Calls {
        var emitInput: ((Value) -> Void)?
        var actions: [String] = []
        var announced: [String] = []
        var passed = 0
        var seq = 0
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("QuickSwitcher/Sources/QuickSwitcher/Loom/chat.switcher.loom"), encoding: .utf8)
    }

    private func document(_ libraries: LoomLibraries) throws -> Document {
        try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
    }

    private func makeRuntime(_ calls: Calls, titles: [String], savedIndex: Int? = nil) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        let items: [Value] = titles.enumerated().map { index, title in
            .record(["index": .int(index), "id": .string(String(100 + index)), "title": .string(title), "saved": .bool(index == savedIndex), "avatar": .string("peer:\(100 + index)")])
        }
        libraries.implementSource("altTab.peers") { _, _, update in
            update(.record(["ready": .bool(true), "items": .list(items)]))
            return {}
        }
        libraries.implementSource("altTab.input") { _, _, update in
            calls.emitInput = update
            return { calls.emitInput = nil }
        }
        libraries.implementAction("altTab.open") { args, _ in calls.actions.append("open \(args.first?.text ?? "")") }
        libraries.implementAction("altTab.announce") { args, _ in calls.announced.append(args.first?.text ?? "") }
        libraries.implementAction("ui.done") { _, _ in calls.actions.append("done") }
        libraries.implementAction("ui.pass") { _, _ in calls.passed += 1 }
        let runtime = LoomRuntime(document: try document(libraries), environment: try DefaultEnvironment(strings: englishScreenStrings()), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func send(_ calls: Calls, _ runtime: LoomRuntime, delta: Int = 0, released: Bool = false) throws {
        calls.seq += 1
        try XCTUnwrap(calls.emitInput)(.record(["seq": .int(calls.seq), "delta": .int(delta), "released": .bool(released)]))
        _ = runtime.flush()
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testModalMeta() throws {
        let document = try document(LoomTelegramLibraries.registry())
        XCTAssertEqual(document.meta["presentation"], "modal")
        XCTAssertEqual(document.meta["analytics"], "macos.chat_switcher")
        XCTAssertEqual(document.meta["dim"], .bool(false))
        XCTAssertEqual(document.meta["header"], .bool(false))
        XCTAssertEqual(document.meta["modalBackground"], "clear")
        XCTAssertEqual(document.meta["size"], "fixed")
    }

    func testOpensOnTheSecondChatAndStepsWrap() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, titles: ["My Account", "Alice", "Bob", "Carol", "Dmitry", "Eve"], savedIndex: 0)
        XCTAssertEqual(runtime.value(of: "selected"), .int(1))
        XCTAssertEqual(calls.announced, ["Alice"])
        XCTAssertNotNil(element("peer_5", in: runtime))
        try send(calls, runtime, delta: 1)
        XCTAssertEqual(runtime.value(of: "selected"), .int(2))
        for _ in 0..<4 { try send(calls, runtime, delta: 1) }
        XCTAssertEqual(runtime.value(of: "selected"), .int(0))
        try send(calls, runtime, delta: -1)
        XCTAssertEqual(runtime.value(of: "selected"), .int(5))
        XCTAssertEqual(calls.announced, ["Alice", "Bob", "Carol", "Dmitry", "Eve", "Saved Messages", "Eve"])
        XCTAssertEqual(calls.actions, [])
    }

    func testSavedMessagesAndPeerTitlesAreRenderedAndAnnounced() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, titles: ["Alice", "My Account"], savedIndex: 1)
        var texts: [String] = []
        var labels: [String] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .text { texts.append(element.style.text) }
            if element.style.accessibilityRole == "radioButton" { labels.append(element.style.accessibilityLabel) }
        }
        XCTAssertEqual(texts, ["Alice", "Saved Messages"])
        XCTAssertEqual(labels, ["Alice", "Saved Messages"])
        XCTAssertEqual(calls.announced, ["Saved Messages"])
        try send(calls, runtime, delta: 1)
        XCTAssertEqual(calls.announced, ["Saved Messages", "Alice"])
    }

    func testASingleChatStaysSelected() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, titles: ["Alice"])
        XCTAssertEqual(runtime.value(of: "selected"), .int(0))
        try send(calls, runtime, delta: 1)
        try send(calls, runtime, delta: -1)
        XCTAssertEqual(runtime.value(of: "selected"), .int(0))
        XCTAssertEqual(calls.announced, ["Alice"])
    }

    func testReleasingControlOpensTheSelectedChat() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, titles: ["Alice", "Bob", "Carol"])
        try send(calls, runtime, delta: 1)
        try send(calls, runtime, released: true)
        XCTAssertEqual(calls.actions, ["open 102", "done"])
        try send(calls, runtime, released: true)
        XCTAssertTrue(runtime.handle("key", ["return"]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["open 102", "done"])
    }

    func testReturnAndClickOpen() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, titles: ["Alice", "Bob", "Carol"])
        XCTAssertTrue(runtime.handle("key", ["return"]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["open 101", "done"])

        let other = Calls()
        let clicked = try makeRuntime(other, titles: ["Alice", "Bob", "Carol"])
        let avatar = try XCTUnwrap(element("peer_2", in: clicked))
        clicked.perform(action: try XCTUnwrap(avatar.style.onTap), on: avatar)
        _ = clicked.flush()
        XCTAssertEqual(clicked.value(of: "selected"), .int(2))
        XCTAssertEqual(other.actions, ["open 102", "done"])
        XCTAssertEqual(other.announced, ["Bob", "Carol"])
    }

    func testOtherKeysPass() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, titles: ["Alice", "Bob"])
        for name in ["escape", "up", "down", "tab", "left", "right", "cmd1", "delete"] {
            XCTAssertTrue(runtime.handle("key", [.string(name)]))
        }
        _ = runtime.flush()
        XCTAssertEqual(calls.passed, 8)
        XCTAssertEqual(calls.actions, [])
    }
}
