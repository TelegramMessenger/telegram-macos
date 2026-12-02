import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy WebGameViewController behaviour and where each item is covered:
// 1. Opens as a page of the in-app browser with the bot.game analytics screen and the web view filling the page (testThePageIsOneWebViewFillingTheBrowserPage).
// 2. Loads the game message once: title is the inline bot's name or the game title, subtitle the game's short name, the browser header follows it; the page keeps its one web view when the message arrives (testStateRecordReachesTheScreen, testTheWebViewSurvivesTheMessageArriving).
// 3. share_game from the page script and the browser menu's Share item: shares meUrlPrefix + (inline bot username ?? "gamebot") + "?game=" + game name (testShareGameSharesTheGameLink, testShareGameFallsBackToGamebot).
// 4. share_game before the message loaded does nothing (legacy crashed on the implicitly unwrapped game; testShareGameBeforeTheMessageLoadedDoesNothing).
// 5. share_score opens the chat picker and forwards the game with the score (testShareScoreForwardsTheScore).
// 6. Escape closes the browser tab without confirmation (testEscapeClosesTheTab).
// 7. game_loaded, game_over and unknown events do nothing (testOtherEventsDoNothing).
// 8. Lockdown and main-frame guards on script events, the navigation policy (Lockdown cancel with its toast, link confirmation), the request (returnCacheDataElseLoad, 15 s), the proxy script, reload, back (nothing), add tab (false) and the web view teardown stay verbatim in WebGameLoomLibrary.swift (WebAppUI needs SharedCore, which LoomTests can't build).

final class WebGameFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WebAppUI/Sources/WebAppUI/Loom/webapp.game.loom"), encoding: .utf8)
    }

    private func find(_ root: Element, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(root)
        return out
    }

    private func record(ready: Bool = true, shareUser: String = "lumberbot", gameName: String = "lumberjack") -> Value {
        .record([
            "ready": .bool(ready),
            "title": .string(ready ? "Lumber Bot" : ""),
            "subtitle": .string(ready ? gameName : ""),
            "shareUser": .string(shareUser),
            "gameName": .string(ready ? gameName : ""),
            "linkPrefix": .string("https://t.me/"),
        ])
    }

    private final class Calls {
        var list: [String] = []
        var sources = 0
    }

    private func make(_ state: Value, calls: Calls) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("webGame.state") { _, _, update in
            calls.sources += 1
            update(state)
            return {}
        }
        libraries.implementAction("webGame.shareLink") { args, _ in calls.list.append("shareLink(\(args.first?.text ?? ""))") }
        libraries.implementAction("webGame.shareScore") { _, _ in calls.list.append("shareScore") }
        libraries.implementAction("webGame.close") { _, _ in calls.list.append("close") }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func send(_ event: String, to runtime: LoomRuntime) throws {
        let page = try XCTUnwrap(find(runtime.root) { $0.kind == .media }.first)
        runtime.perform(action: try XCTUnwrap(page.style.onChange), on: page, arguments: [.string(event)])
        _ = runtime.flush()
    }

    func testThePageIsOneWebViewFillingTheBrowserPage() throws {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("bot.game"))
        XCTAssertEqual(doc.meta["background"], .string("clear"))
        XCTAssertNil(doc.meta["presentation"])
        XCTAssertNil(doc.meta["button"])
        let runtime = try make(record(), calls: Calls())
        let media = find(runtime.root) { $0.kind == .media }
        XCTAssertEqual(media.map { $0.style.image }, ["webGame:page"])
        XCTAssertEqual(media.first?.style.id, "game")
        XCTAssertTrue(find(runtime.root) { $0.kind == .text }.isEmpty)
    }

    func testStateRecordReachesTheScreen() throws {
        let calls = Calls()
        let runtime = try make(record(), calls: calls)
        XCTAssertEqual(calls.sources, 1)
        XCTAssertEqual(runtime.value(of: "game"), record())
        XCTAssertTrue(calls.list.isEmpty)
    }

    func testTheWebViewSurvivesTheMessageArriving() throws {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        var calls: [String] = []
        libraries.implementSource("webGame.state") { _, _, update in
            push = update
            update(self.record(ready: false))
            return {}
        }
        libraries.implementAction("webGame.shareLink") { args, _ in calls.append("shareLink(\(args.first?.text ?? ""))") }
        libraries.implementAction("webGame.shareScore") { _, _ in calls.append("shareScore") }
        libraries.implementAction("webGame.close") { _, _ in calls.append("close") }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        let before = try XCTUnwrap(find(runtime.root) { $0.kind == .media }.first)
        try send("share_game", to: runtime)
        XCTAssertTrue(calls.isEmpty)
        push?(record())
        _ = runtime.flush()
        let after = try XCTUnwrap(find(runtime.root) { $0.kind == .media }.first)
        XCTAssertTrue(before === after)
        try send("share_game", to: runtime)
        try send("share_game", to: runtime)
        XCTAssertEqual(calls, ["shareLink(https://t.me/lumberbot?game=lumberjack)", "shareLink(https://t.me/lumberbot?game=lumberjack)"])
    }

    func testShareGameSharesTheGameLink() throws {
        let calls = Calls()
        let runtime = try make(record(), calls: calls)
        try send("share_game", to: runtime)
        XCTAssertEqual(calls.list, ["shareLink(https://t.me/lumberbot?game=lumberjack)"])
    }

    func testShareGameFallsBackToGamebot() throws {
        let calls = Calls()
        let runtime = try make(record(shareUser: "", gameName: "tower"), calls: calls)
        try send("share_game", to: runtime)
        XCTAssertEqual(calls.list, ["shareLink(https://t.me/gamebot?game=tower)"])
    }

    func testShareGameBeforeTheMessageLoadedDoesNothing() throws {
        let calls = Calls()
        let runtime = try make(record(ready: false), calls: calls)
        try send("share_game", to: runtime)
        XCTAssertTrue(calls.list.isEmpty)
    }

    func testShareScoreForwardsTheScore() throws {
        let calls = Calls()
        let runtime = try make(record(), calls: calls)
        try send("share_score", to: runtime)
        XCTAssertEqual(calls.list, ["shareScore"])
    }

    func testEscapeClosesTheTab() throws {
        let calls = Calls()
        let runtime = try make(record(), calls: calls)
        try send("escape", to: runtime)
        XCTAssertEqual(calls.list, ["close"])
    }

    func testOtherEventsDoNothing() throws {
        let calls = Calls()
        let runtime = try make(record(), calls: calls)
        for event in ["game_loaded", "game_over", "web_app_ready", ""] {
            try send(event, to: runtime)
        }
        XCTAssertTrue(calls.list.isEmpty)
    }
}
