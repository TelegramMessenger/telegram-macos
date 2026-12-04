import CoreGraphics
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AIAssistantTabFlowTests: XCTestCase {
    private enum LegacyBehavior {
        static let loading = "The host prunes empty chats before loading the sidebar; the tab is ready without waiting for network data."
        static let stage = "Entering or leaving the tab changes whether an opened chat is picked for this tab."
        static let compose = "New Chat and New Temporary Chat open their respective conversations without closing the tab."
        static let project = "New Project asks for a name; cancellation and failed creation leave chats alone; successful creation opens a chat in that project."
        static let group = "New Group appears when the service supports groups and opens the existing group creation flow."
        static let shortcuts = "Shortcuts opens the existing library anchored to the compose button."
        static let search = "Search forwards changes to the sidebar, shows matches or the empty result, and restores the sidebar when cleared or cancelled."
        static let floating = "The footer is visible only when the floating assistant is available and hidden; the switch enables it, and external visibility and availability changes refresh the footer."
        static let inset = "The tab leaves the container's bottom inset outside the scroll area and footer."
    }

    private final class Tab {
        private(set) var runtime: LoomRuntime!
        var calls: [(String, [Value])] = []
        var menu: [LoomMenuItem] = []
        var updatePresentation: ((Value) -> Void)?
        var updateStage: ((Value) -> Void)?
        var updateSidebar: ((Value) -> Void)?

        init(chrome: Bool = true, inTab: Bool = true) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.sidebar.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
            libraries.implementSource("assistantSidebar.state") { [weak self] _, _, update in
                self?.updateSidebar = update
                update(Self.sidebar())
                return {}
            }
            libraries.implementSource("assistantTab.presentation") { [weak self] args, _, update in
                if args[0].isTruthy {
                    self?.updatePresentation = update
                    update(Self.presentation())
                }
                return {}
            }
            libraries.implementSource("assistantTab.onStage") { [weak self] args, _, update in
                if args[0].isTruthy { self?.updateStage = update }
                return {}
            }
            libraries.implement("assistantSidebar.symbol") { args in
                .record(["image": args[0], "w": .int(12), "h": .int(12)])
            }
            for name in document.functions where libraries.function(name)?.kind == .action {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.calls.append((name, args))
                    if name == "ui.menu" { self?.menu = LoomMenuItem.parse(args[1]) }
                }
            }
            runtime = LoomRuntime(document: document, initialState: ["tabChrome": .bool(chrome), "inTab": .bool(inTab)], libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func presentation(available: Bool = true, shown: Bool = false, inset: Int = 64) -> Value {
            .record(["floatingAvailable": .bool(available), "floatingShown": .bool(shown), "bottomInset": .int(inset)])
        }

        static func sidebar(groups: Bool = true, results: [Value] = []) -> Value {
            .record(["groupsSupported": .bool(groups), "results": .list(results), "conversations": []])
        }

        func row(_ id: String, in parent: Element? = nil) -> Element? {
            guard let element = parent ?? runtime.root else { return nil }
            if element.style.id == id { return element }
            return element.children.lazy.compactMap { self.row(id, in: $0) }.first
        }

        func interact(_ id: String, action: (Style) -> Int32?) throws {
            let element = try XCTUnwrap(row(id))
            runtime.perform(action: try XCTUnwrap(action(element.style.snapshot)), on: element)
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            try interact(id) { $0.onTap }
        }

        func layout() {
            let layout = LayoutEngine(measurer: FixedMeasurer())
            layout.layout(runtime.root, in: CGSize(width: 380, height: 600))
        }

        func frame(_ id: String) throws -> CGRect {
            func frameInRoot(_ element: Element) -> CGRect {
                guard let parent = element.parent else { return element.frame }
                if element.kind.isTransparent { return frameInRoot(parent) }
                let origin = frameInRoot(parent).origin
                return element.frame.offsetBy(dx: origin.x, dy: origin.y)
            }
            return frameInRoot(try XCTUnwrap(row(id)))
        }

        func event(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }

        func choose(_ id: String) throws {
            let item = try XCTUnwrap(menu.first { $0.reply == .string(id) })
            XCTAssertEqual(calls.last?.1.first, .string("tabComposePicked"))
            event("tabComposePicked", [item.reply])
        }

        func expect(_ name: String, _ args: [Value], _ behavior: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(calls.last?.0, name, behavior, file: file, line: line)
            XCTAssertEqual(calls.last?.1, args, behavior, file: file, line: line)
        }
    }

    func testTabChromeAndSidebarAreAvailableWithoutRemoteResults() throws {
        let tab = try Tab()
        XCTAssertNotNil(tab.row("tab-compose"), LegacyBehavior.loading)
        XCTAssertNotNil(tab.row("tab-search"), LegacyBehavior.loading)
        XCTAssertNotNil(tab.row("new-chat"), LegacyBehavior.loading)
        XCTAssertNil(tab.row("search"))
        tab.updateSidebar?(.null)
        _ = tab.runtime.flush()
        XCTAssertNotNil(tab.row("tab-compose"), LegacyBehavior.loading)
        XCTAssertNotNil(tab.row("tab-search"), LegacyBehavior.loading)
        XCTAssertNil(tab.row("new-chat"), LegacyBehavior.loading)
        let standalone = try Tab(chrome: false, inTab: false)
        XCTAssertNil(standalone.row("tab-compose"))
        XCTAssertNil(standalone.row("tab-search"))
        XCTAssertNil(standalone.row("floating-assistant"))
        XCTAssertNil(standalone.updateStage)
        XCTAssertNotNil(standalone.row("search"))
    }

    func testTabVisibilityTracksEntryExitAndReentry() throws {
        let tab = try Tab()
        XCTAssertTrue(tab.calls.isEmpty, LegacyBehavior.stage)
        for shown in [true, false, true] {
            tab.updateStage?(.bool(shown))
            _ = tab.runtime.flush()
            tab.expect("assistantTab.setTabShown", [.bool(shown)], LegacyBehavior.stage)
        }
        XCTAssertEqual(tab.runtime.value(of: "tabOnStage"), .bool(true))
    }

    func testComposeMenuOpensChatsGroupsAndAnchoredShortcuts() throws {
        let tab = try Tab()
        try tab.tap("tab-compose")
        XCTAssertEqual(tab.menu.map { $0.reply.text }, ["newChat", "temporary", "newProject", "newGroup", "shortcuts"])
        XCTAssertEqual(tab.menu.map { $0.icon }, ["menu_edit", "menu_secret_chat", "menu_folder_add", "menu_create_group", "menu_folder_flash"])
        try tab.choose("newChat")
        tab.expect("assistantSidebar.request", [.string("newChat"), .null], LegacyBehavior.compose)
        try tab.interact("tab-compose") { $0.onMenu }
        try tab.choose("temporary")
        tab.expect("assistantSidebar.request", [.string("temporary")], LegacyBehavior.compose)
        try tab.tap("tab-compose")
        try tab.choose("newGroup")
        tab.expect("assistantSidebar.request", [.string("newGroup")], LegacyBehavior.group)
        try tab.interact("tab-compose") { $0.onLongPress }
        try tab.choose("shortcuts")
        tab.expect("assistantSidebar.request", [.string("shortcuts"), .string("tab-compose")], LegacyBehavior.shortcuts)
        let count = tab.calls.count
        tab.updateSidebar?(Tab.sidebar(groups: false))
        _ = tab.runtime.flush()
        try tab.tap("tab-compose")
        XCTAssertEqual(tab.calls.count, count + 1)
        XCTAssertEqual(tab.menu.map { $0.reply.text }, ["newChat", "temporary", "newProject", "shortcuts"], LegacyBehavior.group)
        XCTAssertFalse(tab.calls.contains { $0.0 == "ui.done" }, LegacyBehavior.compose)
    }

    func testComposeProjectOnlyOpensChatAfterSuccessfulCreation() throws {
        let tab = try Tab()
        func askForName() throws {
            try tab.tap("tab-compose")
            try tab.choose("newProject")
            tab.expect("assistantSidebar.request", [.string("askName"), .string("AIAssistant.SidebarController.NewProject"), .string("")], LegacyBehavior.project)
            guard case let .record(naming)? = tab.runtime.value(of: "naming") else { return XCTFail("Missing project intent") }
            XCTAssertEqual(naming["operation"], .string("addProject"))
        }
        try askForName()
        XCTAssertFalse(tab.calls.contains { $0.1.first == .string("addProject") || $0.1.first == .string("newChat") }, LegacyBehavior.project)
        try askForName()
        tab.event("nameEntered", [.string("Rejected")])
        tab.expect("assistantSidebar.request", [.string("addProject"), .string("Rejected"), .bool(true)], LegacyBehavior.project)
        XCTAssertEqual(tab.runtime.value(of: "naming"), .null)
        let count = tab.calls.count
        tab.event("projectAdded", [.null, .bool(true)])
        XCTAssertEqual(tab.calls.count, count, LegacyBehavior.project)
        try askForName()
        tab.event("nameEntered", [.string("Work")])
        tab.event("projectAdded", [.string("Work"), .bool(true)])
        tab.expect("assistantSidebar.request", [.string("newChat"), .string("Work")], LegacyBehavior.project)
        XCTAssertFalse(tab.calls.contains { $0.0 == "ui.done" })
    }

    func testSearchBindingFiltersOpensResultsAndClears() throws {
        let tab = try Tab()
        let search = try XCTUnwrap(tab.row("tab-search"))
        tab.runtime.writeBinding(search, .string("first"))
        _ = tab.runtime.flush()
        tab.expect("assistantSidebar.search", [.string("first")], LegacyBehavior.search)
        XCTAssertNil(tab.row("new-chat"))
        XCTAssertNotNil(tab.row("tab-empty-search"))
        let match: Value = .record(["id": .int(1), "title": .string("First")])
        tab.updateSidebar?(Tab.sidebar(results: [match]))
        _ = tab.runtime.flush()
        try tab.tap("results:1")
        tab.expect("assistantSidebar.request", [.string("openChat"), .int(1)], LegacyBehavior.search)
        tab.runtime.writeBinding(try XCTUnwrap(tab.row("tab-search")), .string(""))
        _ = tab.runtime.flush()
        tab.expect("assistantSidebar.search", [.string("")], LegacyBehavior.search)
        XCTAssertEqual(tab.runtime.value(of: "query"), .string(""))
        XCTAssertNotNil(tab.row("new-chat"))
        XCTAssertNil(tab.row("results:1"))
        XCTAssertFalse(tab.calls.contains { $0.0 == "ui.done" })
    }

    func testChromeAndFooterStayOutsideSidebarScroll() throws {
        let tab = try Tab()
        tab.layout()
        XCTAssertEqual(try tab.frame("tab-compose"), CGRect(x: 336, y: 10, width: 30, height: 30))
        XCTAssertEqual(try tab.frame("tab-search"), CGRect(x: 10, y: 50, width: 360, height: 30))
        XCTAssertEqual(try tab.frame("sidebar-scroll"), CGRect(x: 0, y: 90, width: 380, height: 398), LegacyBehavior.inset)
        XCTAssertEqual(try tab.frame("floating-assistant"), CGRect(x: 316, y: 500, width: 44, height: 24), LegacyBehavior.inset)
        XCTAssertEqual(try tab.frame("tab-bottom-inset").minY, 536, LegacyBehavior.inset)
        tab.updatePresentation?(Tab.presentation(shown: true))
        _ = tab.runtime.flush()
        tab.layout()
        XCTAssertEqual(try tab.frame("sidebar-scroll").maxY, 536, LegacyBehavior.inset)
        tab.updatePresentation?(Tab.presentation(shown: true, inset: 0))
        _ = tab.runtime.flush()
        tab.layout()
        XCTAssertEqual(try tab.frame("sidebar-scroll").maxY, 600, LegacyBehavior.inset)
    }

    func testFloatingAssistantSwitchAndExternalChanges() throws {
        let tab = try Tab()
        let toggle = try XCTUnwrap(tab.row("floating-assistant"))
        XCTAssertEqual(toggle.style.value, 0, LegacyBehavior.floating)
        tab.runtime.perform(action: try XCTUnwrap(toggle.style.onChange), on: toggle, arguments: [.bool(true)])
        tab.expect("assistantTab.setFloatingShown", [.bool(true)], LegacyBehavior.floating)
        tab.updatePresentation?(Tab.presentation(shown: true))
        _ = tab.runtime.flush()
        XCTAssertNil(tab.row("floating-assistant"), LegacyBehavior.floating)
        tab.updatePresentation?(Tab.presentation(available: false))
        _ = tab.runtime.flush()
        XCTAssertNil(tab.row("floating-assistant"), LegacyBehavior.floating)
        tab.updatePresentation?(Tab.presentation(inset: 0))
        _ = tab.runtime.flush()
        XCTAssertNotNil(tab.row("floating-assistant"), LegacyBehavior.floating)
        XCTAssertEqual(tab.runtime.value(of: "tabPresentation"), Tab.presentation(inset: 0), LegacyBehavior.inset)
        XCTAssertEqual(tab.calls.filter { $0.0 == "assistantTab.setFloatingShown" }.count, 1)
    }
}
