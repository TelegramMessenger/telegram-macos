import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class WebappBrowserFlowTests: XCTestCase {
    private func source() throws -> String {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        return try String(contentsOf: packages.appendingPathComponent("WebAppUI/Sources/WebAppUI/Loom/webapp.browser.loom"), encoding: .utf8)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func tab(
        id: String,
        title: String,
        subtitle: String = "",
        loadingState: String = "none",
        pageReady: Bool = true,
        isBackButton: Bool = false,
        needConfirmation: Bool = false
    ) -> [String: Value] {
        [
            "id": .string(id),
            "origin": ["kind": "bot", "title": .string(title)],
            "peer": ["id": "1"],
            "subtitle": .string(subtitle),
            "loadingState": .string(loadingState),
            "pageReady": .bool(pageReady),
            "isBackButton": .bool(isBackButton),
            "needConfirmation": .bool(needConfirmation),
        ]
    }

    private func stateRecord(
        tabs: [[String: Value]],
        selectedId: String,
        fullscreen: Bool = false,
        shakeId: String = "",
        shakeSeq: Int = 0
    ) -> Value {
        .record([
            "fullscreen": .bool(fullscreen),
            "shakeId": .string(shakeId),
            "shakeSeq": .int(shakeSeq),
            "tabs": .list(tabs.map { tab in
                var fields = tab
                fields["selected"] = .bool(tab["id"] == .string(selectedId))
                return .record(fields)
            }),
        ])
    }

    func testTabsNavigationMenusConfirmationsShortcutsAndFullscreen() throws {
        let libraries = LoomTelegramLibraries.registry()
        var sourceCount = 0
        var pushState: ((Value) -> Void)?
        var calls: [String] = []

        libraries.implementSource("webBrowser.state") { _, _, update in
            sourceCount += 1
            pushState = update
            return { sourceCount -= 1 }
        }
        libraries.implementAction("webBrowser.selectTab") { args, _ in calls.append("selectTab:\(args[0].text)") }
        libraries.implementAction("webBrowser.selectIndex") { args, _ in calls.append("selectIndex:\(args[0].text)") }
        libraries.implementAction("webBrowser.back") { args, _ in calls.append("back:\(args[0].text)") }
        libraries.implementAction("webBrowser.reload") { _, _ in calls.append("reload") }
        libraries.implementAction("webBrowser.closeTab") { args, _ in calls.append("closeTab:\(args[0].text)") }
        libraries.implementAction("webBrowser.closeAll") { _, _ in calls.append("closeAll") }
        libraries.implementAction("webBrowser.moreMenu") { args, _ in calls.append("moreMenu:\(args[0].text)") }
        libraries.implementAction("webBrowser.tabMenu") { args, _ in calls.append("tabMenu:\(args[0].text)") }
        libraries.implementAction("ui.pass") { _, _ in calls.append("pass") }
        libraries.implementAction("ui.confirm") { args, _ in calls.append("confirm:\(args[0].text):\(args[2].text):\(args[3].text)") }

        let document = try Document(data: LoomCompiler.compile(source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["background"], .string("clear"))
        XCTAssertEqual(document.meta["widthState"], .string("width"))
        XCTAssertEqual(document.meta["acceptsFocus"], .bool(false))

        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(sourceCount, 1)

        let drawn = runtime.root.children.filter { $0.kind == .rect }
        XCTAssertTrue(drawn.contains { $0.style.shadowStyle != .null })
        XCTAssertTrue(drawn.contains { $0.style.background == .token("background") })

        func mediaSource(under id: String) -> String? {
            guard let owner = element(id, in: runtime.root) else { return nil }
            var found: String?
            owner.forEachDescendant { child in
                if child.kind == .media, found == nil { found = child.style.image }
            }
            return found
        }

        func tap(_ id: String) throws {
            let el = try XCTUnwrap(element(id, in: runtime.root))
            runtime.perform(action: try XCTUnwrap(el.style.onTap), on: el)
            _ = runtime.flush()
        }

        func menu(_ id: String) throws {
            let el = try XCTUnwrap(element(id, in: runtime.root))
            runtime.perform(action: try XCTUnwrap(el.style.onMenu), on: el)
            _ = runtime.flush()
        }

        try tap("close")
        XCTAssertEqual(calls, ["closeAll"])
        calls.removeAll()

        let t1 = tab(id: "t1", title: "Wallet", isBackButton: true)
        let t2 = tab(id: "t2", title: "Game", subtitle: "Arcade", needConfirmation: true)
        pushState?(stateRecord(tabs: [t1, t2], selectedId: "t1"))
        _ = runtime.flush()

        XCTAssertNotNil(element("header", in: runtime.root))
        XCTAssertNotNil(element("content", in: runtime.root))
        XCTAssertNil(element("error", in: runtime.root))
        XCTAssertNil(element("fullscreen-controls", in: runtime.root))
        XCTAssertEqual(mediaSource(under: "close"), "webBrowser:backClose:back")
        XCTAssertEqual(mediaSource(under: "more"), "webBrowser:more:0")

        try tap("close")
        XCTAssertEqual(calls, ["back:t1"])
        calls.removeAll()

        try tap("tab:t2")
        try menu("tab:t2")
        try tap("more")
        XCTAssertEqual(calls, ["selectTab:t2", "tabMenu:t2", "moreMenu:more"])
        XCTAssertEqual(runtime.value(of: "morePulse"), .int(1))
        XCTAssertEqual(mediaSource(under: "more"), "webBrowser:more:1")
        calls.removeAll()

        pushState?(stateRecord(tabs: [t1, t2], selectedId: "t2"))
        _ = runtime.flush()
        XCTAssertEqual(mediaSource(under: "close"), "webBrowser:backClose:close")

        for (name, expected) in [("cmd1", "selectIndex:0"), ("cmd2", "selectIndex:1"), ("cmd9", "selectIndex:8"), ("cmd0", "selectIndex:9"), ("cmdR", "reload"), ("cmdT", "moreMenu:more")] {
            XCTAssertTrue(runtime.handle("key", [.string(name)]), name)
            XCTAssertEqual(calls, [expected], name)
            calls.removeAll()
        }
        for name in ["up", "down", "left", "right", "tab", "escape", "delete", "return", "space", "pageUp", "home", "end", "findReturn"] {
            XCTAssertTrue(runtime.handle("key", [.string(name)]), name)
            XCTAssertEqual(calls, ["pass"], name)
            calls.removeAll()
        }
        _ = runtime.flush()

        try tap("close")
        XCTAssertEqual(calls, ["confirm:confirmClose:Webpage.Confirm.Close:Webpage.Confirm.Ok"])
        XCTAssertEqual(runtime.value(of: "pendingCloseId"), .string("t2"))
        calls.removeAll()

        XCTAssertTrue(runtime.handle("confirmClose"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["closeTab:t2"])
        XCTAssertEqual(runtime.value(of: "pendingCloseId"), .string(""))
        calls.removeAll()

        XCTAssertTrue(runtime.handle("requestClose", [.string(""), .bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["closeTab:t2"])
        calls.removeAll()

        XCTAssertTrue(runtime.handle("selectIndex", [.int(1)]))
        XCTAssertTrue(runtime.handle("reload"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["selectIndex:1", "reload"])
        calls.removeAll()

        pushState?(stateRecord(tabs: [t1, t2], selectedId: "t2", shakeId: "t2", shakeSeq: 3))
        _ = runtime.flush()
        let shaken = try XCTUnwrap(element("tab:t2", in: runtime.root)?.style.keyframes)
        XCTAssertEqual(shaken.values["x"], [-3, 3])
        XCTAssertEqual(shaken.restart, .int(3))

        pushState?(stateRecord(tabs: [t1, t2], selectedId: "t2", fullscreen: true))
        _ = runtime.flush()
        XCTAssertNil(element("header", in: runtime.root))
        XCTAssertNotNil(element("fullscreen-controls", in: runtime.root))
        XCTAssertNotNil(element("fs-close", in: runtime.root))
        XCTAssertNotNil(element("fs-more", in: runtime.root))

        XCTAssertTrue(runtime.handle("closeButton"))
        XCTAssertTrue(runtime.handle("openMenu"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["closeTab:t2", "moreMenu:fs-more"])
        calls.removeAll()

        let loadingTab = tab(id: "t3", title: "Loading", loadingState: "loading", pageReady: false)
        pushState?(stateRecord(tabs: [loadingTab], selectedId: "t3"))
        _ = runtime.flush()
        XCTAssertNotNil(element("loading", in: runtime.root))
        XCTAssertNil(element("content", in: runtime.root))
        XCTAssertNil(element("error", in: runtime.root))

        let errorTab = tab(id: "t4", title: "Failed", loadingState: "error", pageReady: false)
        pushState?(stateRecord(tabs: [errorTab], selectedId: "t4"))
        _ = runtime.flush()
        XCTAssertNotNil(element("error", in: runtime.root))
        XCTAssertNil(element("content", in: runtime.root))
        XCTAssertNil(element("loading", in: runtime.root))

        runtime.stopSources()
        XCTAssertEqual(sourceCount, 0)
    }

    func testFindBarSearchesTheSelectedWebPageAndClosesWithEscapeOrTabChange() throws {
        let libraries = LoomTelegramLibraries.registry()
        var pushState: ((Value) -> Void)?
        var pushFound: ((Value) -> Void)?
        var calls: [String] = []
        libraries.implementSource("webBrowser.state") { _, _, update in
            pushState = update
            return {}
        }
        libraries.implementSource("webBrowser.findResult") { _, _, update in
            pushFound = update
            update(["status": "idle"])
            return {}
        }
        libraries.implementAction("webBrowser.find") { args, _ in calls.append("find:\(args[0].text)") }
        libraries.implementAction("webBrowser.findNext") { args, _ in calls.append("findNext:\(args[0].isTruthy)") }
        libraries.implementAction("webBrowser.closeFind") { _, _ in calls.append("closeFind") }
        libraries.implementAction("ui.focus") { args, _ in calls.append("focus:\(args[0].text)") }
        libraries.implementAction("ui.pass") { _, _ in calls.append("pass") }

        let document = try Document(data: LoomCompiler.compile(source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        let site = tab(id: "t1", title: "Site")
        let other = tab(id: "t2", title: "Other")
        var article = tab(id: "t3", title: "Article")
        article["origin"] = ["kind": "instantView"]
        pushState?(stateRecord(tabs: [site, other, article], selectedId: "t1"))
        _ = runtime.flush()
        XCTAssertNil(element("findBar", in: runtime.root))

        XCTAssertTrue(runtime.handle("key", [.string("search")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["focus:findField"])
        XCTAssertNotNil(element("findBar", in: runtime.root))
        XCTAssertNotNil(element("content", in: runtime.root))
        calls.removeAll()

        let field = try XCTUnwrap(element("findField", in: runtime.root))
        runtime.set("findQuery", .string("pepe"))
        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.string("pepe")])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["find:pepe"])
        calls.removeAll()

        XCTAssertTrue(runtime.handle("key", [.string("findReturn")]))
        XCTAssertTrue(runtime.handle("findFocus", [.bool(true)]))
        XCTAssertTrue(runtime.handle("key", [.string("findReturn")]))
        XCTAssertTrue(runtime.handle("key", [.string("findShiftReturn")]))
        XCTAssertTrue(runtime.handle("key", [.string("findNext")]))
        XCTAssertTrue(runtime.handle("key", [.string("findPrevious")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["pass", "findNext:false", "findNext:true", "findNext:false", "findNext:true"])
        calls.removeAll()

        pushFound?(["status": "notFound"])
        _ = runtime.flush()
        XCTAssertEqual(element("findSummary", in: runtime.root)?.style.text, "PageFind.NoResults")
        pushFound?(["status": "found"])
        _ = runtime.flush()
        XCTAssertNil(element("findSummary", in: runtime.root))

        XCTAssertTrue(runtime.handle("key", [.string("escape")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["closeFind"])
        XCTAssertNil(element("findBar", in: runtime.root))
        XCTAssertEqual(runtime.value(of: "findQuery"), .string(""))
        calls.removeAll()

        XCTAssertTrue(runtime.handle("key", [.string("findNext")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["focus:findField"])
        calls.removeAll()
        pushState?(stateRecord(tabs: [site, other, article], selectedId: "t2"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["closeFind"])
        XCTAssertNil(element("findBar", in: runtime.root))
        calls.removeAll()

        pushState?(stateRecord(tabs: [site, other, article], selectedId: "t3"))
        _ = runtime.flush()
        for name in ["search", "findNext", "escape"] {
            XCTAssertTrue(runtime.handle("key", [.string(name)]))
        }
        _ = runtime.flush()
        XCTAssertEqual(calls, ["pass", "pass", "pass"])
        XCTAssertNil(element("findBar", in: runtime.root))
    }

    func testWebBrowserCapabilitiesRequireAppTrust() throws {
        let libraries = LoomTelegramLibraries.registry()
        XCTAssertThrowsError(try LoomCompiler.compile(source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
    }
}
