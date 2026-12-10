import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomUI
import LoomTelegram

// Legacy behaviour (PeerInfoView's TableView, replaced by peer.info.page hosted by PeerInfoLoomPage):
// - the profile is one vertical list: header row, info and action cards, the shared media pane last, with no gaps between rows
// - every row is exactly as tall as its item (TableRowItem.height), so the header collapse, card gradients and the pinned media pane compute their frames from the sum of the rows above
// - an updated item keeps its row (same stable id), so scrolling keeps the visible rows still
// - scrolling to the end of the list loads more group members (TableView.setScrollHandler, direction .bottom)
// - an info card (phone, username, bio, actions) is drawn in the page itself, centred at its block width like PeerInfoLoomRowsView's container, with ids and actions scoped to its card key
// - an edit card (PeerInfoLoomEditView: name, note, title and description fields, edit action rows and footers) is drawn in the page too: its text fields keep their values from the edit session's draft (seeded once per session), typing updates the draft, rows and links act on their own card, and every card row sits on its own rounded card background

final class PeerInfoPageFlowTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: min(40, maxWidth), height: 16) }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Sink: LoomRuntimeDelegate {
        var emitted: [String] = []
        var calls: [[String]] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { emitted.append(name) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func row(_ id: Int, _ height: Double) -> Value {
        .record(["id": .int(id), "media": .string("peerinfo-row:\(id)"), "height": .double(height)])
    }

    private func runtime(_ rows: [Value], sink: Sink? = nil, edit: Value = .null) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.page.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("peerRows.button") { args, _ in sink?.calls.append(["button"] + args.map(\.text)) }
        libraries.implementAction("peerRows.link") { args, _ in sink?.calls.append(["link"] + args.map(\.text)) }
        libraries.implementAction("peerEdit.input") { args, _ in sink?.calls.append(["input"] + args.prefix(2).map(\.text)) }
        libraries.implementAction("peerEdit.tap") { args, _ in sink?.calls.append(["tap"] + args.map(\.text)) }
        libraries.implementAction("peerEdit.link") { args, _ in sink?.calls.append(["editLink"] + args.map(\.text)) }
        libraries.implementSource("peerEdit.state") { _, _, push in
            push(edit)
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                               modules: LoomModules.fileResolver(root: url.deletingLastPathComponent())).encoded())
        let runtime = LoomRuntime(document: document, initialState: ["rows": .list(rows)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func media(_ runtime: LoomRuntime) -> [Element] {
        runtime.root.forEachDescendant { list in
            if list.isLazy {
                for index in 0..<list.rowCount { _ = runtime.realize(list, row: index) }
            }
        }
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 480, height: 4_000))
        var result: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .media { result.append($0) } }
        return result.sorted { $0.frame.minY < $1.frame.minY }
    }

    func testRowsStackWithTheirItemHeights() throws {
        let runtime = try runtime([row(1, 320.5), row(2, 96), row(3, 1), row(4, 700)])
        let rows = media(runtime)
        XCTAssertEqual(rows.map(\.style.image), ["peerinfo-row:1", "peerinfo-row:2", "peerinfo-row:3", "peerinfo-row:4"])
        XCTAssertEqual(rows.map(\.style.id), rows.map(\.style.image))
        XCTAssertEqual(rows.map { Double($0.frame.height) }, [320.5, 96, 1, 700])
        var top: CGFloat = 0
        for row in rows {
            XCTAssertEqual(row.frame.minY, top, accuracy: 0.001, row.style.image)
            XCTAssertEqual(row.frame.width, 480, row.style.image)
            top += row.frame.height
        }
    }

    func testUpdatedHeightMovesOnlyTheRowsBelow() throws {
        let runtime = try runtime([row(1, 300), row(2, 96), row(3, 700)])
        let before = media(runtime).map(\.frame)
        runtime.set("rows", .list([row(1, 300), row(2, 140), row(3, 700)]))
        _ = runtime.flush()
        let after = media(runtime).map(\.frame)
        XCTAssertEqual(after[0], before[0])
        XCTAssertEqual(after[1].minY, before[1].minY)
        XCTAssertEqual(after[1].height, 140)
        XCTAssertEqual(after[2].minY, 440)
    }

    func testOnlyEditModeChangesAnimatePageUpdates() throws {
        let runtime = try runtime([])
        let profile = Value.record(["editing": .bool(false)])
        let editor = Value.record(["editing": .bool(true)])
        let profileRows = Value.list([row(1, 300), row(2, 57)])
        let editorRows = Value.list([row(1, 180), row(3, 200)])

        func update(_ rows: Value, _ header: Value, duration: Double, line: UInt = #line) {
            XCTAssertTrue(runtime.handle("updatePage", [rows, header]), line: line)
            XCTAssertEqual(runtime.flush().animation, duration, accuracy: 0.001, line: line)
            XCTAssertEqual(runtime.value(of: "rows"), rows, line: line)
            XCTAssertEqual(runtime.value(of: "header"), header, line: line)
        }

        update(profileRows, profile, duration: 0)
        update(editorRows, editor, duration: 0.2)
        update(.list([row(1, 180), row(3, 220)]), editor, duration: 0)
        update(profileRows, profile, duration: 0.2)

        runtime.set("reduceMotion", .bool(true))
        update(editorRows, editor, duration: 0)
        update(profileRows, profile, duration: 0)
    }

    func testSectionGapsKeepTheirGeometryWithoutMountingMedia() throws {
        let gap: Value = .record(["id": 2, "media": "peerinfo-row:2", "height": 20, "gap": .bool(true)])
        let runtime = try runtime([])
        XCTAssertTrue(media(runtime).isEmpty)

        runtime.set("rows", .list([row(1, 300), gap, row(3, 700)]))
        _ = runtime.flush()
        let populated = media(runtime)
        XCTAssertEqual(populated.map(\.style.image), ["peerinfo-row:1", "peerinfo-row:3"])
        XCTAssertEqual(populated.last?.frame.minY, 320)
        var spacer: Element?
        runtime.root.forEachDescendant { if $0.style.id == "peerinfo-row:2" { spacer = $0 } }
        XCTAssertEqual(spacer?.frame, CGRect(x: 0, y: 300, width: 480, height: 20))
        XCTAssertNil(spacer?.style.onTap)

        runtime.set("rows", .list([row(1, 340), gap, row(3, 700)]))
        _ = runtime.flush()
        XCTAssertEqual(media(runtime).last?.frame.minY, 360)
        XCTAssertEqual(spacer?.frame.minY, 340)

        runtime.set("rows", .list([row(1, 340), row(3, 700)]))
        _ = runtime.flush()
        XCTAssertEqual(media(runtime).last?.frame.minY, 340)
        runtime.root.forEachDescendant { XCTAssertNotEqual($0.style.id, "peerinfo-row:2") }
    }

    private func cardRow(_ id: Int, key: String, x: Double, width: Double, height: Double) -> Value {
        let row: Value = .record([
            "id": .string(key + "r0"), "index": 0, "card": .string(key), "label": "phone", "labelColor": "#999999ff", "labelHeight": 16,
            "spans": .list([.record(["text": "+1 555 0105"])]), "textWidth": 300, "textHeight": 17, "height": .double(height),
            "labelY": 10, "textY": 30, "border": .bool(false), "button": "copy", "qr": .bool(false), "selectable": .bool(true),
            "plain": "+1 555 0105", "buttonX": 340, "buttonY": 18, "buttonW": 20, "buttonH": 20, "buttonLabel": "Copy",
            "qrX": 0, "qrY": 0, "qrW": 0, "qrH": 0, "more": .bool(false), "moreSpans": .list([]),
            "moreX": 0, "moreY": 0, "moreW": 0, "moreH": 0, "shadowX": 0, "shadowY": 0, "desc": "",
        ])
        return .record([
            "id": .int(id), "media": .string("peerinfo-row:\(id)"), "height": .double(height), "x": .double(x),
            "card": .record(["rows": .list([row]), "key": .string(key), "separator": "#e0e0e0ff", "icon": "", "fill": "#ffffffff",
                             "resizeDuration": 0, "width": .double(width)]),
        ])
    }

    func testInfoCardsDrawInThePageAtTheirBlockWidth() throws {
        let sink = Sink()
        let runtime = try runtime([row(1, 300), cardRow(2, key: "c2/", x: 50, width: 380, height: 57), cardRow(3, key: "c3/", x: 50, width: 380, height: 57), row(4, 700)], sink: sink)
        runtime.delegate = sink
        let rows = media(runtime)
        XCTAssertEqual(rows.map(\.style.image), ["peerinfo-row:1", "peerinfo-row:4"])
        XCTAssertEqual(rows.map { Double($0.frame.minY) }, [0, 414])
        var cards: [Element] = []
        runtime.root.forEachDescendant { if $0.style.id.hasPrefix("peerinfo-row:") && $0.kind != .media { cards.append($0) } }
        XCTAssertEqual(cards.map(\.style.id), ["peerinfo-row:2", "peerinfo-row:3"])
        XCTAssertEqual(cards.map(\.frame.height), [57, 57])
        var cardRows: [Element] = []
        runtime.root.forEachDescendant { if $0.style.id == "c2/r0" || $0.style.id == "c3/r0" { cardRows.append($0) } }
        XCTAssertEqual(cardRows.count, 2)
        for row in cardRows {
            XCTAssertEqual(row.frame.width, 380, row.style.id)
            XCTAssertEqual(row.frame.height, 57, row.style.id)
        }
        var copy: Element?
        runtime.root.forEachDescendant { if $0.style.id == "copy:c3/r0" { copy = $0 } }
        let button = try XCTUnwrap(copy)
        let action = try XCTUnwrap(button.style.onTap)
        runtime.perform(action: action, on: button, arguments: [])
        XCTAssertEqual(sink.calls, [["button", "0", "copy", "c3/"]])
    }

    func testScrollEndAsksForMoreMembers() throws {
        let runtime = try runtime([row(1, 300)])
        let sink = Sink()
        runtime.delegate = sink
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(sink.emitted, ["loadMore"])
    }

    private func field(_ id: String, _ text: String, separator: Bool, top: Double, bottom: Double) -> Value {
        .record(["id": .string(id), "placeholder": .string(id), "text": .string(text), "limit": 255, "separator": .bool(separator),
                 "bgTop": .double(top), "bgBottom": .double(bottom)])
    }

    private func editRow(_ id: Int, key: String, session: Int, x: Double, width: Double, height: Double, first: String, last: String) -> Value {
        let action: Value = .record([
            "id": "a2", "kind": "action", "index": 2, "height": 40, "label": "Delete Contact", "pressColor": "highlight",
            "title": .record(["hosted": .bool(false), "spans": .list([.record(["text": "Delete Contact"])]), "size": 13, "weight": "regular",
                              "x": 14, "y": 11, "w": 120, "h": 17]),
            "topRadius": 10, "bottomRadius": 10, "bgTop": 10, "bgBottom": 10,
        ])
        let cards: [Value] = [
            .record(["id": 1, "kind": "names", "fields": .list([field("firstName", first, separator: true, top: 10, bottom: 0), field("lastName", last, separator: false, top: 0, bottom: 10)])]),
            .record(["id": 2, "kind": "rows", "fields": .list([]), "rows": .list([
                .record(["id": "a1", "kind": "gap", "index": 1, "height": 20]), action,
            ])]),
        ]
        let edit: Value = .record([
            "session": .int(session), "cards": .list(cards), "shakeId": "firstName", "emojiTint": "#999999ff", "fill": "clear",
            "fieldBackground": "#00000000", "separator": "#e0e0e0ff", "text": "#000000ff", "placeholder": "secondary", "footerColor": "secondary",
            "counterOverflow": "red", "cornerRadius": 10, "key": .string(key), "width": .double(width), "coloured": .bool(false), "cardFill": "#ffffffff",
        ])
        return .record(["id": .int(id), "media": .string("peerinfo-row:\(id)"), "height": .double(height), "x": .double(x), "edit": edit])
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testEditCardsDrawInThePageWithTheirSessionDraft() throws {
        let sink = Sink()
        let edit: Value = .record(["session": 3, "fields": .list([field("firstName", "Ada", separator: true, top: 10, bottom: 0), field("lastName", "Lovelace", separator: false, top: 0, bottom: 10)])])
        let runtime = try runtime([row(1, 300), editRow(2, key: "c2/", session: 3, x: 50, width: 380, height: 200, first: "Ada", last: "Lovelace"), row(4, 700)], sink: sink, edit: edit)
        runtime.delegate = sink
        let rows = media(runtime)
        XCTAssertEqual(rows.map(\.style.image), ["peerinfo-row:1", "peerinfo-row:4"])
        XCTAssertEqual(rows.map { Double($0.frame.minY) }, [0, 500])
        XCTAssertEqual(runtime.value(of: "firstName"), .string("Ada"))
        XCTAssertEqual(runtime.value(of: "lastName"), .string("Lovelace"))
        let first = try XCTUnwrap(element(runtime, "c2/firstName"))
        XCTAssertEqual(first.kind, .textField)
        XCTAssertNotNil(element(runtime, "c2/lastName"))
        let body = try XCTUnwrap(element(runtime, "c2/body"))
        XCTAssertEqual(body.frame.width, 380)
        let card = try XCTUnwrap(element(runtime, "peerinfo-row:2"))
        XCTAssertEqual(card.frame.height, 200)
        XCTAssertNotNil(element(runtime, "c2/row:firstName"))
        XCTAssertNotNil(element(runtime, "c2/row:a2"))
        XCTAssertNotNil(element(runtime, "c2/a1"))

        XCTAssertTrue(runtime.handle("input", [.string("firstName"), .string("Augusta"), .list([])]))
        XCTAssertEqual(sink.calls.last, ["input", "firstName", "Augusta"])

        let row = try XCTUnwrap(element(runtime, "c2/row:a2"))
        let action = try XCTUnwrap(row.style.onTap)
        runtime.perform(action: action, on: row, arguments: [])
        XCTAssertEqual(sink.calls.last, ["tap", "2", "c2/"])
    }

    func testEditFieldsSeedOncePerSession() throws {
        let edit: Value = .record(["session": 1, "fields": .list([field("title", "Club", separator: true, top: 10, bottom: 0)])])
        let runtime = try runtime([row(1, 300)], edit: edit)
        XCTAssertEqual(runtime.value(of: "title"), .string("Club"))
        XCTAssertEqual(runtime.value(of: "titleSession"), .int(1))
    }

    func testCardAccessibilityUsesTheNativeRoleAndKeepsPressArguments() throws {
        let sink = Sink()
        let key = "c2/"
        guard case var .record(info) = cardRow(2, key: key, x: 50, width: 380, height: 57) else {
            return XCTFail("Expected an info card")
        }
        info["ax"] = .record(["personalChannel": .record(["label": "Channel", "nativeRole": "AXButton", "value": "Summary"])])
        let footer: Value = .record(["id": "a0", "kind": "footer", "height": 35, "textX": 14, "textY": 5,
                                     "textWidth": 100, "textHeight": 16, "spans": [.record(["text": "Edit"])], "exposesLinks": false])
        let edit: Value = .record(["session": 3, "key": "c3/", "width": 380,
                                   "cards": [.record(["id": 1, "rows": .list([footer])])]])
        var row: LoomRecord = ["id": 3, "media": "peerinfo-row:3", "height": 35, "x": 50, "edit": edit,
                               "ax": .record(["rowCount": 1, "includesChildren": false,
                                              "footer": .record(["label": "Edit", "nativeRole": "AXLink"])])]
        let runtime = try runtime([.record(info), .record(row)], sink: sink)
        _ = media(runtime)
        let channel = try XCTUnwrap(element(runtime, "peerinfo-row:2"))
        XCTAssertEqual(channel.style.accessibilityRole, "button")
        XCTAssertEqual(channel.style.accessibilityValue, "Summary")
        runtime.perform(action: try XCTUnwrap(channel.style.onAccessibilityPress), on: channel)
        let link = try XCTUnwrap(element(runtime, "peerinfo-row:3"))
        XCTAssertEqual(link.style.accessibilityRole, "link")
        runtime.perform(action: try XCTUnwrap(link.style.onAccessibilityPress), on: link)
        XCTAssertEqual(sink.calls, [["button", "-1", "accessibilityPress", key], ["tap", "-1", "c3/"]])

        row["ax"] = .record(["rowCount": 1, "includesChildren": true,
                             "footer": .record(["label": "Edit", "nativeRole": "AXLink"])])
        runtime.set("rows", .list([.record(info), .record(row)]))
        _ = runtime.flush()
        _ = media(runtime)
        XCTAssertNil(try XCTUnwrap(element(runtime, "peerinfo-row:3")).style.onAccessibilityPress)
    }

    func testCardsAnimateOnlyWhenTheNativeResizeRequestsIt() throws {
        let hours: Value = .record(["id": "c2/r0", "kind": "hours", "height": 48, "days": [], "daysY": 48, "daysHeight": 0])
        var card: LoomRecord = ["key": "c2/", "width": 380, "rows": .list([hours]), "resizeDuration": 0]
        var row: LoomRecord = ["id": 2, "media": "peerinfo-row:2", "height": 48, "x": 50, "card": .record(card)]
        let runtime = try runtime([.record(row)])
        for (request, duration) in [(true, 0.2), (false, 0)] {
            card["resizeAnimation"] = .record(["requested": .bool(request), "duration": 0.2])
            row["card"] = .record(card)
            runtime.set("rows", .list([.record(row)]))
            _ = runtime.flush()
            _ = media(runtime)
            XCTAssertEqual(try XCTUnwrap(element(runtime, "c2/r0")).style.animation, duration, accuracy: 0.001)
        }
    }
}
