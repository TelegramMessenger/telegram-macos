// Legacy behaviour (ChatListRowItem.menuItems shown by ChatListRowView), each asserted below:
// 1. Right click on a row asks the host for the row's menu (chatList.menu with the row id) (menu).
// 2. The host's records open in the Loom menu presenter with a hover event; a pick runs the legacy item handler and a hover runs its hover action, such as the Sound submenu's preview (presenter).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatListRowMenuFlowTests: XCTestCase {
    private final class MenuSelections: LoomRuntimeDelegate {
        var names: [String] = []
        var arguments: [[Value]] = []

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            names.append(name)
            arguments.append(args)
        }
    }

    private final class Calls {
        var menus: [Value] = []
        var shown: [[Value]] = []
        var picks: [Value] = []
        var hovers: [Value] = []
    }

    private func makeRuntime(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.list.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatList.rows") { _, _, update in
            update(.record(["head": .list([]), "pinned": .list([]), "rest": .list([])]))
            return {}
        }
        libraries.implementAction("chatList.menu") { args, _ in calls.menus += args }
        libraries.implementAction("ui.menu") { args, _ in calls.shown.append(args) }
        libraries.implementAction("chatList.rowMenuPick") { args, _ in calls.picks += args }
        libraries.implementAction("chatList.rowMenuHover") { args, _ in calls.hovers += args }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                     modules: LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent())).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    func testRowMenuOpensInThePresenterAndRunsPickAndHover() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        XCTAssertTrue(runtime.handle("menu", [.string("cp1.1.-1")]))
        XCTAssertEqual(calls.menus, [.string("cp1.1.-1")])
        let items: Value = .list([
            .record(["title": .string("Pin"), "icon": .string("menu_pin"), "id": .int(0)]),
            .record(["title": .string("Sound"), "items": .list([.record(["title": .string("Note"), "id": .int(1), "hover": .bool(true)])])]),
        ])
        XCTAssertTrue(runtime.handle("rowMenuItems", [items]))
        XCTAssertEqual(calls.shown, [[.string("rowMenuPick"), items, .string("rowMenuHover")]])
        XCTAssertTrue(runtime.handle("rowMenuHover", [.int(1)]))
        XCTAssertTrue(runtime.handle("rowMenuPick", [.int(0)]))
        XCTAssertEqual(calls.hovers, [.int(1)])
        XCTAssertEqual(calls.picks, [.int(0)])
    }

    func testComposeStoriesAndSearchOpenInThePresenterAndReturnPicks() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let fixtures = [
            (screen: "chatlist.header-control", event: "composeMenu", title: "New Group", icon: "menu_create_group"),
            (screen: "chatlist.stories-strip", event: "storyMenu", title: "Saved Stories", icon: "menu_stories"),
            (screen: "chatlist.search", event: "searchMenu", title: "Open Profile", icon: "menu_open_profile"),
        ]
        for fixture in fixtures {
            let url = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/\(fixture.screen).loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            var shown: [[Value]] = []
            libraries.implementAction("ui.menu") { args, _ in shown.append(args) }
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                    modules: LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent()))
            let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            let selections = MenuSelections()
            runtime.delegate = selections
            let items: Value = .list([.record(["title": .string(fixture.title), "icon": .string(fixture.icon), "id": .int(0)])])

            XCTAssertTrue(runtime.handle(fixture.event + "Items", [items]))
            XCTAssertEqual(shown, [[.string(fixture.event + "Pick"), items]])
            XCTAssertTrue(runtime.handle(fixture.event + "Pick", [.int(0)]))
            XCTAssertEqual(selections.names, [fixture.event + "Selection"])
            XCTAssertEqual(selections.arguments, [[.int(0)]])
        }
    }
}
