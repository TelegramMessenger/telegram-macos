import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of ForumSidebarView (ForumSidebarView.swift), each covered below or by the host:
 1. A rounded card with the chat title centred in a 50 pt band, a bordered search field under it, a separator and the topic rows (the ChatListUI rows view, hosted at "forum:rows").
 2. Typing in the search field searches the topics and messages of the chat and shows the search results ("forum:search") in place of the topic rows; clearing it or cancelling the search shows the topic rows again (host: ForumSidebarView.search).
 3. Cmd+K focuses the search field; Escape clears an active search (host: focusSearch / cancelSearch).
 4. A 44 pt accent Create Topic pill with a bottom fade only when the chat is a forum the user can create topics in; it opens the topic editor.
 5. Return activates the highlighted search result while searching (host: activateSearchResult).
*/
final class ForumSidebarFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
        var focus: [String] = []
    }

    private func screen(_ calls: Calls) throws -> (LoomRuntime, Document) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/forum.sidebar.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("forumSidebar.search") { args, _ in calls.actions.append("search:" + args[0].text) }
        libraries.implementAction("forumSidebar.newTopic") { _, _ in calls.actions.append("newTopic") }
        libraries.implementAction("ui.focus") { args, _ in calls.focus.append(args[0].text) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: ["ForumTopic.Title.Create": "Create Topic"]), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, document)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
        return result
    }

    func testTitleRowsAndCreateTopic() throws {
        let calls = Calls()
        let (runtime, document) = try screen(calls)
        XCTAssertEqual(document.meta["analytics"], .string("chat.forum_sidebar"))
        XCTAssertNotNil(element("search", in: runtime))
        XCTAssertEqual(element("rows", in: runtime)?.style.image, "forum:rows")
        XCTAssertNil(element("newTopic", in: runtime))

        XCTAssertTrue(runtime.handle("update", [.string("Group Forum"), .bool(true)]))
        XCTAssertTrue(texts(in: runtime).contains("Group Forum"))
        let create = try XCTUnwrap(element("newTopic", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("Create Topic"))
        runtime.perform(action: try XCTUnwrap(create.style.onTap), on: create)
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["newTopic"])

        XCTAssertTrue(runtime.handle("update", [.string("Saved"), .bool(false)]))
        XCTAssertNil(element("newTopic", in: runtime))
    }

    func testSearchFocusAndCancel() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        XCTAssertTrue(runtime.handle("focusSearch"))
        XCTAssertEqual(calls.focus, ["search"])
        let search = try XCTUnwrap(element("search", in: runtime))
        runtime.perform(action: try XCTUnwrap(search.style.onChange), on: search, arguments: [.string("design")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["search:design"])
        XCTAssertTrue(runtime.handle("cancelSearch"))
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertEqual(calls.actions, ["search:design", "search:"])
    }

    func testSearchShowsResultsInPlaceOfTopicRows() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        XCTAssertEqual(element("rows", in: runtime)?.style.image, "forum:rows")
        XCTAssertNil(element("results", in: runtime))

        func type(_ text: String) throws {
            let search = try XCTUnwrap(element("search", in: runtime))
            runtime.perform(action: try XCTUnwrap(search.style.onChange), on: search, arguments: [.string(text)])
            _ = runtime.flush()
        }

        try type("design")
        XCTAssertNil(element("rows", in: runtime))
        XCTAssertEqual(element("results", in: runtime)?.style.image, "forum:search")
        try type("designs")
        XCTAssertEqual(element("results", in: runtime)?.style.image, "forum:search")
        try type("")
        XCTAssertEqual(element("rows", in: runtime)?.style.image, "forum:rows")
        XCTAssertNil(element("results", in: runtime))

        try type("x")
        XCTAssertNil(element("rows", in: runtime))
        XCTAssertTrue(runtime.handle("cancelSearch"))
        XCTAssertEqual(element("rows", in: runtime)?.style.image, "forum:rows")
        XCTAssertNil(element("results", in: runtime))
        XCTAssertEqual(calls.actions, ["search:design", "search:designs", "search:", "search:x", "search:"])
    }
}
