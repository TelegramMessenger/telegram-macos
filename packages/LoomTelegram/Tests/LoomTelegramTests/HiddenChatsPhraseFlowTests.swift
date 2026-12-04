import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class HiddenChatsPhraseFlowTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("HiddenSpaceUI/Sources/HiddenSpaceUI/Loom/hiddenchats.phrase.loom"), encoding: .utf8)
    }

    private func makeRuntime(_ state: [String: Value] = [:]) throws -> (LoomRuntime, Sink) {
        let libraries = LoomTelegramLibraries.registry()
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let env = DefaultEnvironment(strings: ["HiddenChats.Phrase.LengthInfo": "At least %d characters."])
        let sink = Sink()
        let runtime = LoomRuntime(document: doc, environment: env, initialState: state, libraries: libraries, trust: .app)
        runtime.delegate = sink
        _ = runtime.flush()
        return (runtime, sink)
    }

    private func elements(_ root: Element, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(root)
        return out
    }

    private func texts(_ root: Element) -> [String] {
        elements(root) { $0.kind == .text }.map(\.style.text)
    }

    func testCreateAndChangeModePlaceholdersFootersAndInputs() throws {
        let (runtime, sink) = try makeRuntime(["change": .bool(false), "spaceActions": .bool(false), "minLength": .int(8)])
        let phrase = try XCTUnwrap(elements(runtime.root) { $0.style.id == "phrase" }.first)
        let repeated = try XCTUnwrap(elements(runtime.root) { $0.style.id == "repeat" }.first)
        XCTAssertEqual(phrase.kind, .textField)
        XCTAssertTrue(phrase.style.secure)
        XCTAssertEqual(phrase.style.limit, 255)
        XCTAssertEqual(phrase.style.placeholder, "HiddenChats.Phrase.Placeholder")
        XCTAssertEqual(repeated.kind, .textField)
        XCTAssertTrue(repeated.style.secure)
        XCTAssertEqual(repeated.style.placeholder, "HiddenChats.Phrase.RepeatPlaceholder")
        XCTAssertTrue(texts(runtime.root).contains("HiddenChats.Phrase.CreateInfo"))
        XCTAssertTrue(texts(runtime.root).contains("At least 8 characters."))
        XCTAssertTrue(elements(runtime.root) { $0.style.id == "change" }.isEmpty)
        XCTAssertTrue(elements(runtime.root) { $0.style.id == "delete" }.isEmpty)

        XCTAssertEqual(phrase.style.secretField, "hiddenchats.phrase")
        XCTAssertEqual(repeated.style.secretField, "hiddenchats.repeat")
        XCTAssertNil(phrase.style.binding)
        XCTAssertNil(repeated.style.binding)
        runtime.perform(action: try XCTUnwrap(phrase.style.onChange), on: phrase, arguments: [.record(["kind": .string("type"), "length": .int(11)])])
        runtime.perform(action: try XCTUnwrap(repeated.style.onChange), on: repeated, arguments: [.record(["kind": .string("type"), "length": .int(11)])])
        runtime.perform(action: try XCTUnwrap(repeated.style.onTap), on: repeated)
        XCTAssertNil(runtime.value(of: "phrase"))
        XCTAssertNil(runtime.value(of: "repeated"))
        XCTAssertEqual(sink.events.map(\.name), ["input", "input", "submit"])
        XCTAssertEqual(sink.events.map(\.args), [[.string("phrase"), .int(11)], [.string("repeat"), .int(11)], [.string("repeat")]])

        runtime.set("change", .bool(true))
        runtime.set("minLength", .int(10))
        _ = runtime.flush()
        let updatedPhrase = try XCTUnwrap(elements(runtime.root) { $0.style.id == "phrase" }.first)
        XCTAssertEqual(updatedPhrase.style.placeholder, "HiddenChats.Phrase.NewPlaceholder")
        XCTAssertTrue(texts(runtime.root).contains("HiddenChats.Phrase.ChangeInfo"))
        XCTAssertTrue(texts(runtime.root).contains("At least 10 characters."))
    }

    func testSpaceActionsSectionShowsAndEmitsOpenEvents() throws {
        let (runtime, sink) = try makeRuntime(["change": .bool(false), "spaceActions": .bool(true), "minLength": .int(8)])
        XCTAssertTrue(texts(runtime.root).contains("HiddenChats.Phrase.SpaceHeader"))
        XCTAssertTrue(texts(runtime.root).contains("HiddenChats.Phrase.SpaceInfo"))
        let changeRow = try XCTUnwrap(elements(runtime.root) { $0.style.id == "change" }.first)
        let deleteRow = try XCTUnwrap(elements(runtime.root) { $0.style.id == "delete" }.first)
        runtime.perform(action: try XCTUnwrap(changeRow.style.onTap), on: changeRow)
        runtime.perform(action: try XCTUnwrap(deleteRow.style.onTap), on: deleteRow)
        XCTAssertEqual(sink.events.map(\.name), ["open", "open"])
        XCTAssertEqual(sink.events.map(\.args), [[.string("change")], [.string("delete")]])
    }
}
