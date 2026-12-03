import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class PreHistoryFlowTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.prehistory.loom"), encoding: .utf8)
    }

    private func makeRuntime(_ state: [String: Value] = [:]) throws -> (LoomRuntime, Sink) {
        let libraries = LoomTelegramLibraries.registry()
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let sink = Sink()
        let runtime = LoomRuntime(document: doc, initialState: state, libraries: libraries, trust: .app)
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

    private func isChecked(_ row: Element) -> Bool {
        elements(row) { $0.kind == .image && $0.style.image == "check" && !$0.style.hidden }.count == 1
    }

    func testSelectionRowsAndFooterVariants() throws {
        let (runtime, _) = try makeRuntime(["visible": .bool(false), "group": .bool(false)])
        let rows = elements(runtime.root) { !$0.style.id.isEmpty }
        XCTAssertEqual(rows.map(\.style.id), ["visible", "hidden"])
        let visibleRow = try XCTUnwrap(rows.first { $0.style.id == "visible" })
        let hiddenRow = try XCTUnwrap(rows.first { $0.style.id == "hidden" })
        XCTAssertFalse(isChecked(visibleRow))
        XCTAssertTrue(isChecked(hiddenRow))
        XCTAssertTrue(elements(runtime.root) { $0.kind == .text }.map(\.style.text).contains("PreHistorySettings.Description.Hidden"))

        runtime.set("group", .bool(true))
        _ = runtime.flush()
        XCTAssertTrue(elements(runtime.root) { $0.kind == .text }.map(\.style.text).contains("PreHistorySettings.Description.Group.Hidden"))

        runtime.set("visible", .bool(true))
        _ = runtime.flush()
        XCTAssertTrue(isChecked(try XCTUnwrap(elements(runtime.root) { $0.style.id == "visible" }.first)))
        XCTAssertFalse(isChecked(try XCTUnwrap(elements(runtime.root) { $0.style.id == "hidden" }.first)))
        XCTAssertTrue(elements(runtime.root) { $0.kind == .text }.map(\.style.text).contains("PreHistorySettings.Description.Visible"))
    }

    func testTappingRowsEmitsOpenEvents() throws {
        let (runtime, sink) = try makeRuntime()
        let visibleRow = try XCTUnwrap(elements(runtime.root) { $0.style.id == "visible" }.first)
        let hiddenRow = try XCTUnwrap(elements(runtime.root) { $0.style.id == "hidden" }.first)
        runtime.perform(action: try XCTUnwrap(visibleRow.style.onTap), on: visibleRow)
        runtime.perform(action: try XCTUnwrap(hiddenRow.style.onTap), on: hiddenRow)
        XCTAssertEqual(sink.events.map(\.name), ["open", "open"])
        XCTAssertEqual(sink.events.map(\.args), [[.string("visible")], [.string("hidden")]])
    }
}
