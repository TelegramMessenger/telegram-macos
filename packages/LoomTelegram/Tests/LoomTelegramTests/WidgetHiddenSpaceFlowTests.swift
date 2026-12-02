import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of WidgetHiddenSpaceController (WidgetHiddenSpaceController.swift), each covered below:
 1. A Hidden Chats title over two buttons: Add Chats (plus) hides more chats, Leave (lock) leaves the hidden space.
 2. Four facts, each a tinted symbol with a title and a subtitle.
 3. The How safe is this? link under the facts explains the hidden space.
*/
final class WidgetHiddenSpaceFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
    }

    private func screen(_ calls: Calls) throws -> (LoomRuntime, Document) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WidgetUI/Sources/WidgetUI/Loom/widget.hiddenspace.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("widgetHiddenSpace.explain") { _, _ in calls.actions.append("explain") }
        libraries.implementAction("widgetHiddenSpace.hideChats") { _, _ in calls.actions.append("hideChats") }
        libraries.implementAction("widgetHiddenSpace.leave") { _, _ in calls.actions.append("leave") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, document)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
        return result
    }

    func testTitleAndButtons() throws {
        let calls = Calls()
        let (runtime, document) = try screen(calls)
        XCTAssertEqual(document.meta["analytics"], .string("widget.hidden_space"))
        let texts = texts(in: runtime)
        for text in ["HiddenChats.Phrase.Title", "HiddenChats.Widget.AddChats", "HiddenChats.Widget.Leave"] {
            XCTAssertTrue(texts.contains(text), text)
        }
        XCTAssertEqual(element("add", in: runtime)?.style.accessibilityLabel, "HiddenChats.Widget.AddChats")
        try tap("add", in: runtime)
        try tap("leave", in: runtime)
        XCTAssertEqual(calls.actions, ["hideChats", "leave"])
    }

    func testFacts() throws {
        let (runtime, _) = try screen(Calls())
        let texts = texts(in: runtime)
        for text in ["HiddenChats.Widget.PhraseTitle", "HiddenChats.Widget.PhraseText", "HiddenChats.Widget.HiddenTitle", "HiddenChats.Widget.HiddenText", "HiddenChats.Widget.CallsTitle", "HiddenChats.Widget.CallsText", "HiddenChats.Widget.CloseTitle", "HiddenChats.Widget.CloseText"] {
            XCTAssertTrue(texts.contains(text), text)
        }
        var symbols: [String] = []
        runtime.root.forEachDescendant { if !$0.style.image.isEmpty { symbols.append($0.style.image) } }
        XCTAssertEqual(symbols, ["plus", "lock.fill", "key.fill", "eye.slash.fill", "phone.down.fill", "lock.fill"])
        for index in 0..<4 {
            XCTAssertNotNil(element("fact.\(index)", in: runtime))
        }
    }

    func testHowSafeLink() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        XCTAssertNotNil(element("desc", in: runtime))
        XCTAssertTrue(runtime.handle("link", [.string("")]))
        XCTAssertEqual(calls.actions, ["explain"])
    }
}
