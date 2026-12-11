import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class RecentCallsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a 50 pt Recent Calls title bar above the list: testRowsAndCalls",
        "call rows keep the trailing date at full width when the peer name must truncate: testLongPeerNamePreservesDateWidth",
        "the first 100 calls of the account, newest first, hidden chats filtered out, grouped calls titled with their count, missed incoming calls in red (recentCalls.state): testRowsAndCalls",
        "with calls: a Create New Call row and a Recent Calls separator above the calls; Create New Call opens the group call picker (showNewCallModal): testRowsAndCalls",
        "without calls: the empty text and a Create New Call button: testEmptyStateOpensNewCall",
        "tapping a call calls the peer again, or joins its conference call; a finished conference call does nothing: testRowsAndCalls",
        "joining a conference call that fails shows the flood, unknown or no longer available toast, or the error alert: testCallErrors",
        "the context menu's Delete opens confirmation for the exact group at the time the menu opened: testDeleteFromMenuKeepsOriginalGroup",
    ]

    private final class Calls {
        var calls: [[Value]] = []
        var newCalls = 0
        var cancellations = 0
        var menus: [[Value]] = []
        var confirmations: [[Value]] = []
        var toasts: [String] = []
        var infos: [String] = []
    }

    private func screen(_ calls: Calls) throws -> (LoomRuntime, (Value) -> Void) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.recent.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var emit: ((Value) -> Void)?
        libraries.implementSource("recentCalls.state") { _, _, update in
            emit = update
            return { emit = nil }
        }
        libraries.implementAction("recentCalls.call") { args, _ in calls.calls.append(args) }
        libraries.implementAction("recentCalls.cancelCall") { _, _ in calls.cancellations += 1 }
        libraries.implementAction("recentCalls.confirmDelete") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("recentCalls.newCall") { _, _ in calls.newCalls += 1 }
        libraries.implementAction("ui.menu") { args, _ in calls.menus.append(args) }
        libraries.implementAction("ui.toast") { args, _ in calls.toasts.append(args[0].text) }
        libraries.implementAction("ui.info") { args, _ in calls.infos.append(args[0].text) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("call.history"))
        let environment = try englishFlowEnvironment()
        let runtime = LoomRuntime(document: document, environment: environment, initialState: [:], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { value in emit?(value) })
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func call(_ id: String, title: String, failed: Bool = false, conference: Bool = false, ended: Bool = false, messageIds: [String] = [], date: String = "12:00", outgoing: Bool = true, duration: Int = 0) -> Value {
        .record([
            "id": .string(id), "messageIds": .list(messageIds.map(Value.string)), "title": .string(title), "avatar": .string("peer:\(id)"), "outgoing": .bool(outgoing), "durationSeconds": .int(duration),
            "failed": .bool(failed), "date": .string(date), "conference": .bool(conference), "ended": .bool(ended), "peerName": .string(title),
            "mark": .string(""), "markWidth": .int(16), "leftMark": .string(""), "trust": .string(""),
        ])
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private func layout(_ runtime: LoomRuntime, width: CGFloat, height: CGFloat = 520) {
        runtime.set("width", .double(width))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: width, height: height))
    }

    private func frame(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frame(parent) }
        let origin = frame(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    func testEmptyStateOpensNewCall() throws {
        let calls = Calls()
        let (runtime, update) = try screen(calls)
        XCTAssertNil(element(runtime, "newCall"))
        XCTAssertNil(element(runtime, "emptyTitle"))
        XCTAssertNil(element(runtime, "emptyNewCall"))
        XCTAssertEqual(runtime.renderedTexts(), ["Recent Calls"])
        XCTAssertTrue(runtime.handle("newCall"))
        XCTAssertEqual(calls.newCalls, 0)
        update(.record(["ready": .bool(true), "calls": .list([])]))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "newCall"))
        XCTAssertEqual(runtime.renderedTexts(), ["Recent Calls", "Your recent calls will appear here", "Create New Call"])
        try tap(runtime, "emptyNewCall")
        XCTAssertEqual(calls.newCalls, 1)
    }

    func testRenderedCallStatuses() throws {
        let (runtime, update) = try screen(Calls())
        let cases: [(Value, String)] = [
            (call("1", title: "Team", failed: true, conference: true), "Group Call"),
            (call("2", title: "Team", conference: true, ended: true), "Group Call"),
            (call("3", title: "Ada", failed: true, outgoing: false), "Missed"),
            (call("4", title: "Ada", outgoing: false), "Incoming"),
            (call("5", title: "Ada (2)", messageIds: ["a", "b"]), "Outgoing"),
            (call("6", title: "Ada", outgoing: false, duration: 1), "Incoming (1 sec)"),
            (call("7", title: "Ada", duration: 59), "Outgoing (59 sec)"),
            (call("8", title: "Ada", outgoing: false, duration: 60), "Incoming (1 min)"),
            (call("9", title: "Ada", duration: 179), "Outgoing (2 min)"),
        ]
        update(.record(["ready": .bool(true), "calls": .list(cases.map { $0.0 })]))
        for (index, item) in cases.enumerated() {
            let row = try XCTUnwrap(element(runtime, String(index + 1)))
            var texts: [String] = []
            row.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            XCTAssertEqual(Array(texts.dropFirst()), [item.1, "12:00"])
        }
    }

    func testRowsAndCalls() throws {
        let calls = Calls()
        let (runtime, update) = try screen(calls)
        update(.record(["ready": .bool(true), "calls": .list([call("a", title: "Alice (2)"), call("b", title: "Bob", failed: true), call("c", title: "Team", conference: true), call("d", title: "Old", conference: true, ended: true)])]))
        _ = runtime.flush()
        XCTAssertNotNil(element(runtime, "newCall"))
        for id in ["a", "b", "c", "d"] { XCTAssertNotNil(element(runtime, id)) }
        try tap(runtime, "newCall")
        XCTAssertEqual(calls.newCalls, 1)
        try tap(runtime, "a")
        try tap(runtime, "c")
        try tap(runtime, "d")
        XCTAssertEqual(calls.calls, [[.string("a"), .string("callFailed")], [.string("c"), .string("callFailed")]])
        update(.record(["ready": .bool(true), "calls": .list([call("b", title: "Bob", failed: true)])]))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "a"))
        XCTAssertNotNil(element(runtime, "b"))
    }

    func testHeaderTitleAndSidebarBorderFollowLayoutEdits() throws {
        let (runtime, update) = try screen(Calls())
        update(.record(["ready": true, "calls": []]))
        runtime.set("titleAlignment", "leading")
        runtime.set("titleOffsetX", 12)
        runtime.set("titleOffsetY", 3)
        _ = runtime.flush()
        let title = element(runtime, "calls-title")
        XCTAssertEqual(title?.style.textAlign, .start)
        XCTAssertEqual(title?.style.offsetX, 12)
        XCTAssertEqual(title?.style.offsetY, 3)
        XCTAssertNotNil(element(runtime, "sidebar-right-border"))
        runtime.set("showsRightBorder", false)
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "sidebar-right-border"))
    }

    func testLegacyRowMetricsAndEmptyPlacement() throws {
        let (runtime, update) = try screen(Calls())
        update(.record(["ready": .bool(true), "calls": .list([])]))
        for size in [CGSize(width: 240, height: 520), CGSize(width: 380, height: 521)] {
            layout(runtime, width: size.width, height: size.height)
            let title = frame(try XCTUnwrap(element(runtime, "emptyTitle")))
            let button = frame(try XCTUnwrap(element(runtime, "emptyNewCall")))
            let centerTitle = 50 + ((size.height - 50 - title.height) / 2).rounded()
            XCTAssertEqual(title.minY, centerTitle)
            XCTAssertEqual(button.minY, title.maxY + 15)
            XCTAssertEqual(button.width, min(260, size.width - 40))
            XCTAssertEqual(button.height, 40)
        }
        update(.record(["ready": .bool(true), "calls": .list([call("a", title: "Alice"), call("b", title: "Bob")])]))
        layout(runtime, width: 380)
        XCTAssertEqual(frame(try XCTUnwrap(element(runtime, "newCall"))).minY, 50)
        XCTAssertEqual(frame(try XCTUnwrap(element(runtime, "a"))).minY, 110)
        XCTAssertEqual(frame(try XCTUnwrap(element(runtime, "b"))).minY, 156)
        XCTAssertEqual(frame(try XCTUnwrap(element(runtime, "b"))).height, 46)
    }

    func testLongPeerNamePreservesDateWidth() throws {
        let (runtime, update) = try screen(Calls())
        let date = "Woensdagmiddag"
        let title = "A long peer name that cannot fit in this narrow Calls list"
        update(.record(["ready": .bool(true), "calls": .list([call("a", title: title, date: date)])]))
        layout(runtime, width: 240)

        let row = try XCTUnwrap(element(runtime, "a"))
        func text(_ value: String, in element: Element) -> Element? {
            if element.kind == .text, element.style.text == value { return element }
            return element.children.lazy.compactMap { text(value, in: $0) }.first
        }
        let dateFrame = frame(try XCTUnwrap(text(date, in: row)))
        let titleFrame = frame(try XCTUnwrap(text(title, in: row)))
        XCTAssertEqual(dateFrame.width, CGFloat(date.count * 7 + 20))
        XCTAssertEqual(dateFrame.maxX, 230)
        XCTAssertLessThanOrEqual(titleFrame.maxX, dateFrame.minX)
    }

    func testCallErrors() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        for code in ["flood", "doesNotExist", "generic", "failed"] {
            XCTAssertTrue(runtime.handle("callFailed", [.string(code)]))
        }
        XCTAssertEqual(calls.toasts.count, 3)
        XCTAssertEqual(calls.infos.count, 1)
    }

    func testLeavingTabCancelsPendingCall() throws {
        let calls = Calls()
        let (runtime, update) = try screen(calls)
        update(.record(["ready": .bool(true), "calls": .list([call("a", title: "Alice")])]))
        try tap(runtime, "a")
        XCTAssertEqual(calls.calls.count, 1)
        XCTAssertEqual(calls.cancellations, 0)
        XCTAssertTrue(runtime.handle("willDisappear"))
        XCTAssertEqual(calls.cancellations, 1)
    }

    func testDeleteFromMenuKeepsOriginalGroup() throws {
        let calls = Calls()
        let (runtime, update) = try screen(calls)
        let original = ["1_0_17", "1_0_16"]
        update(.record(["ready": .bool(true), "calls": .list([call("a", title: "Alice", messageIds: original)])]))
        let paintedRow = try XCTUnwrap(element(runtime, "a"))
        update(.record(["ready": .bool(true), "calls": .list([call("a", title: "Alice", messageIds: ["1_0_18", "1_0_17", "1_0_16"])])]))
        runtime.perform(action: try XCTUnwrap(paintedRow.style.onMenu), on: paintedRow)

        let menu = try XCTUnwrap(calls.menus.first)
        XCTAssertEqual(menu[0], .string("deleteGroup"))
        let item = try XCTUnwrap(LoomMenuItem.parse(menu[1]).first)
        XCTAssertTrue(item.destructive)
        XCTAssertEqual(item.icon, "menu_delete")

        update(.record(["ready": .bool(true), "calls": .list([])]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("deleteGroup", [item.reply]))
        let confirmation = try XCTUnwrap(calls.confirmations.first)
        XCTAssertEqual(confirmation[0], .list(original.map(Value.string)))
        XCTAssertEqual(confirmation[4], .string("Cancel"))
        XCTAssertEqual(calls.confirmations.count, 1)

        XCTAssertTrue(runtime.handle("menu", [.string("missing")]))
        XCTAssertEqual(calls.menus.count, 1)
    }
}
