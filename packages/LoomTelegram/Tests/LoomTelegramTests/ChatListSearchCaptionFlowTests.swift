import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatListSearchCaptionFlowTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func searchDocument(libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.search.loom"), encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
    }

    func testDeferredForumMessagePlacesCaptionsBeforeRoutingRowActions() throws {
        let libraries = LoomTelegramLibraries.registry()
        let id = Value.string("message.forum")
        let token = Value.int(42)
        let label = "Design Team, Sofia, Releases, Ship it, 21.09.26"
        let preview = Value.list([.record(["text": .string("Ship it")])])
        var projections: [[Value]] = []
        libraries.implement("chatList.searchMessage") { inputs in
            projections.append(inputs)
            let width = inputs.dropFirst(2).first?.asDouble ?? 0
            return .record([
                "id": id, "token": token, "kind": .string("message"), "title": .string("Design Team"),
                "author": .list([.record(["text": .string("Sofia")])]), "forum": .string("Releases"),
                "date": .string("21.09.26"), "preview": preview, "label": .string(label),
                "inset": .double(50), "height": .double(74), "titleWidth": .double(200),
                "authorWidth": .double(40), "authorTop": .double(32), "forumWidth": .double(190),
                "previewWidth": .double(width - 110), "previewTop": .double(50),
                "monoforum": .record(["text": .string("DIRECT"), "width": .double(44), "height": .double(17)]),
                "miniAppButton": .record(["text": .string("OPEN"), "width": .double(53), "height": .double(27),
                                          "top": .double(39.5), "trailing": .double(10)])
            ])
        }
        let document = try searchDocument(libraries: libraries)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        let sink = Sink()
        runtime.delegate = sink
        runtime.set("results", .list([.record(["id": id, "token": token, "deferred": .bool(true)])]))
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var elements: [Element] = []
        runtime.root.forEachDescendant { elements.append($0) }
        let row = try XCTUnwrap(elements.first { $0.style.id == id.text })
        let caption = try XCTUnwrap(elements.first { $0.kind == .text && LoomSpans.plainText($0.style.spans) == "Ship it" })
        let topic = try XCTUnwrap(elements.first { $0.kind == .text && $0.style.text == "Releases" })
        let title = try XCTUnwrap(elements.first { $0.kind == .text && $0.style.text == "Design Team" })
        let miniApp = try XCTUnwrap(elements.first { $0.style.id == "mini-app-message.forum" })
        let holder = try XCTUnwrap(elements.first { $0.style.id == "mono-forum-message.forum" })
        XCTAssertEqual(row.style.accessibilityLabel, label)
        XCTAssertEqual(caption.style.margin?.leading, 50)
        XCTAssertEqual(caption.style.margin?.top, 50)
        XCTAssertEqual(caption.style.lineLimit, 1)
        XCTAssertEqual(topic.style.margin?.leading, 102)
        XCTAssertEqual(topic.style.margin?.top, 32)
        XCTAssertEqual(title.style.font.style, "chatListSearchTitle")
        XCTAssertEqual(holder.style.margin?.top, 2)
        XCTAssertEqual(holder.style.accessibilityRole, "none")
        XCTAssertNil(holder.style.onTap)
        XCTAssertNil(holder.style.onMenu)

        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        runtime.perform(action: try XCTUnwrap(miniApp.style.onTap), on: miniApp)
        runtime.perform(action: try XCTUnwrap(miniApp.style.onMenu), on: miniApp)
        XCTAssertFalse(row.style.accessibilityActions.contains("OPEN"))
        XCTAssertEqual(miniApp.style.accessibilityRole, "none")
        XCTAssertNotNil(miniApp.style.onLongPress)
        XCTAssertEqual(sink.events.map { $0.0 }, ["open", "menu", "miniApp", "miniAppMenu"])
        XCTAssertEqual(sink.events.map { $0.1 }, [[id, token], [id, token], [id, token], [id, token, .string("OPEN")]])
        XCTAssertTrue(projections.contains { Array($0.prefix(2)) == [id, token] && $0.last?.asDouble == 350 })
        runtime.set("viewportWidth", .double(250))
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        XCTAssertTrue(projections.contains { Array($0.prefix(2)) == [id, token] && $0.last?.asDouble == 250 })
        var resized: Element?
        runtime.root.forEachDescendant {
            if $0.kind == .text, LoomSpans.plainText($0.style.spans) == "Ship it" {
                resized = $0
            }
        }
        XCTAssertEqual(try XCTUnwrap(resized).style.maxWidth, 140)

        runtime.set("selected", id)
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var selected: Element?
        runtime.root.forEachDescendant {
            if $0.kind == .text, LoomSpans.plainText($0.style.spans) == "Ship it" {
                selected = $0
            }
        }
        XCTAssertEqual(try XCTUnwrap(selected).style.foreground, .token("listSelectionGray"))
    }

    func testPeerFilterHoverUsesTheBetaIconAndKeepsTheFilterAction() throws {
        let libraries = LoomTelegramLibraries.registry()
        let runtime = LoomRuntime(document: try searchDocument(libraries: libraries), libraries: libraries, trust: .app)
        let sink = Sink()
        runtime.delegate = sink
        let id = Value.string("peer.local")
        let token = Value.int(42)
        runtime.set("results", .list([.record([
            "id": id, "token": token, "kind": .string("peer"), "title": .string("Design Team"),
            "height": .int(50), "badge": .string("5"), "control": .string("add"), "controlLabel": .string("Add")
        ])]))

        func elements() -> [Element] {
            _ = runtime.flush()
            runtime.realizeFixtureRows()
            var elements: [Element] = []
            runtime.root.forEachDescendant { elements.append($0) }
            return elements
        }

        let resting = elements()
        XCTAssertFalse(resting.contains { $0.style.image == "icon.chatListSearchAddPeer" })
        let row = try XCTUnwrap(resting.first { $0.style.id == id.text })
        let hover = try XCTUnwrap(row.style.onHover)
        runtime.perform(action: hover, on: row, arguments: [.bool(true)])

        let hovered = elements()
        XCTAssertTrue(hovered.contains { $0.style.image == "icon.chatListSearchAddPeer" })
        let control = try XCTUnwrap(hovered.first { $0.style.accessibilityLabel == "Add" })
        runtime.perform(action: try XCTUnwrap(control.style.onTap), on: control)
        XCTAssertEqual(sink.events.map { $0.0 }, ["control"])
        XCTAssertEqual(sink.events.map { $0.1 }, [[id, token]])

        runtime.set("selected", id)
        let selected = elements()
        XCTAssertTrue(selected.contains { $0.style.image == "icon.chatListSearchAddPeerActive" })
        let selectedRow = try XCTUnwrap(selected.first { $0.style.id == id.text })
        runtime.perform(action: try XCTUnwrap(selectedRow.style.onHover), on: selectedRow, arguments: [.bool(false)])
        XCTAssertFalse(elements().contains { $0.style.image == "icon.chatListSearchAddPeerActive" })
    }
}
