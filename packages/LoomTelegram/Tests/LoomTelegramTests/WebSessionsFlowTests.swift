import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WebSessionsFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SessionsUI/Sources/SessionsUI/Loom/sessions.websites.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private static func session(_ id: String) -> Value {
        .record(["id": .string(id), "title": .string("Bot " + id), "avatar": .string("peer:" + id), "domain": .string("example.org"), "browser": .string("Safari"), "platform": .string("macOS"), "ip": .string("1.2.3.4"), "region": .string("NL"), "date": .string("12:00")])
    }

    private static func state(_ ids: [String], count: Int? = nil, loading: Bool = false) -> Value {
        .record(["ready": .bool(true), "loading": .bool(loading), "count": .int(count ?? ids.count), "items": .list(ids.map(session))])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var confirm: (() -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("webSessions.state") { [unowned self] _, _, update in
                self.push = update
                return { self.push = nil }
            }
            libraries.implementAction("webSessions.remove") { [unowned self] args, _ in self.calls.append("remove " + args[0].text) }
            libraries.implementAction("webSessions.removeAll") { [unowned self] _, _ in self.calls.append("removeAll") }
            libraries.implementAction("navigate.back") { [unowned self] _, _ in self.calls.append("back") }
            libraries.implementAction("ui.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + args[2].text)
                self.confirm = { call.send(args[0].text, []) }
            }
        }
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, environment: try englishFlowEnvironment(), initialState: [:], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func pump(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testNavigationUsesBetaBackControls() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(runtime.document.meta["commandBackKeyPassThrough"], .bool(true))
        XCTAssertEqual(runtime.document.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertNil(runtime.document.meta["backKeyPassThrough"])
    }

    func testListAndDisconnect() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(runtime.renderedTexts(), [])
        h.push?(Self.state(["1", "2"]))
        XCTAssertEqual(ids(runtime), ["logoutAll", "session-1", "logout-1", "session-2", "logout-2"])
        XCTAssertEqual(runtime.renderedTexts(), [
            "Disconnect All Websites", "You can log in on websites that support signing in with Telegram.", "CONNECTED WEBSITES",
            "Bot 1", "12:00", "example.org, Safari, macOS\n1.2.3.4 ● NL", "Disconnect",
            "Bot 2", "12:00", "example.org, Safari, macOS\n1.2.3.4 ● NL", "Disconnect",
        ])
        try tap(runtime, "logout-2")
        pump(runtime)
        XCTAssertEqual(h.calls, ["confirm Do you want to disconnect this website?"])
        try XCTUnwrap(h.confirm)()
        pump(runtime)
        XCTAssertEqual(h.calls.last, "remove 2")
        try tap(runtime, "logoutAll")
        pump(runtime)
        try XCTUnwrap(h.confirm)()
        pump(runtime)
        XCTAssertEqual(h.calls.suffix(2), ["confirm Are you sure you want to disconnect all websites?", "removeAll"])
    }

    func testRowsKeepTheirDisconnectActionsWithinTheLegacyCard() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(["1", "2", "3"]))
        let rows = elements(runtime) { $0.style.id.hasPrefix("session-") }
        let buttons = elements(runtime) { $0.style.id.hasPrefix("logout-") }
        let titles = elements(runtime) { $0.kind == .text && $0.style.text.hasPrefix("Bot ") }
        let engine = LayoutEngine(measurer: FixedMeasurer())

        func frame(_ element: Element) -> CGRect {
            var result = element.frame
            var ancestor = element.layoutParent
            while let parent = ancestor {
                result.origin.x += parent.frame.minX
                result.origin.y += parent.frame.minY
                ancestor = parent.layoutParent
            }
            return result
        }

        for width: CGFloat in [400, 720] {
            engine.layout(runtime.root, in: CGSize(width: width, height: 500))
            let rowFrames = rows.map(frame)
            let buttonFrames = buttons.map(frame)
            XCTAssertEqual(rowFrames.count, 3)
            XCTAssertEqual(buttonFrames.count, 3)
            XCTAssertEqual(titles.count, 3)
            for (index, row) in rowFrames.enumerated() {
                let cardWidth = min(600, width - 60)
                XCTAssertEqual(row.width, cardWidth, accuracy: 0.5)
                XCTAssertEqual(row.minX, (width - cardWidth) / 2, accuracy: 0.5)
                XCTAssertEqual(row.height, 80, accuracy: 0.5)
                if index > 0 {
                    XCTAssertEqual(row.minY, rowFrames[index - 1].maxY, accuracy: 0.5)
                }
            }
            for (row, button) in zip(rowFrames, buttonFrames) {
                XCTAssertTrue(row.contains(button))
                XCTAssertEqual(row.maxY - button.maxY, 10, accuracy: 0.5)
            }
            for (row, title) in zip(rowFrames, titles.map(frame)) {
                XCTAssertEqual(title.minY - row.minY, 12, accuracy: 0.5)
            }
        }
    }

    func testEmptyListLeavesTheScreen() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state([], loading: true))
        pump(runtime)
        XCTAssertEqual(h.calls, [])
        h.push?(Self.state([], count: 1))
        pump(runtime)
        XCTAssertEqual(h.calls, [])
        h.push?(Self.state([]))
        pump(runtime)
        XCTAssertEqual(h.calls, ["back"])
    }
}
