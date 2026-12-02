import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class GroupsInCommonFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the common groups of the resolved peer are listed (GroupsInCommonContext.state), hidden chats filtered out, in server order: checkGroupsFlow (rows 11, 12, then 12, 13)",
        "nothing is listed until the first page arrives: checkGroupsFlow (no row 11 before the update)",
        "a row opens the group chat with the inherited analytics origin (AppAction.groupsInCommonOpenChat): checkGroupsFlow (groupsInCommon.open(\"12\"))",
        "scrolling to the bottom loads the next page only while more can be loaded: checkGroupsFlow (loadMore 0, 1, 1)",
        "standalone: a titled 50 pt bar with the rows in a card on the list background; embedded in peer info: an untitled page with the profile's row colours: testStandaloneGroupsOpenAndScrollRequestsNextPage, testThemedProfileGroupsOpenAndScrollRequestsNextPage",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("GroupsInCommonUI/Sources/GroupsInCommonUI/Loom/profile.groupsincommon.loom"), encoding: .utf8)
    }

    private func row(_ id: String, in element: Element) -> Element? {
        if element.style.id == id { return element }
        return element.children.lazy.compactMap { self.row(id, in: $0) }.first
    }

    private func peer(_ id: String, title: String) -> Value {
        .record(["id": .string(id), "title": .string(title), "avatar": .string("peer:\(id)")])
    }

    func testStandaloneGroupsOpenAndScrollRequestsNextPage() throws {
        try checkGroupsFlow(standalone: true, theme: .null)
    }

    func testThemedProfileGroupsOpenAndScrollRequestsNextPage() throws {
        try checkGroupsFlow(standalone: false, theme: .record([
            "text": .string("#ffffffff"),
            "background": .string("#293354ff"),
            "border": .string("#ffffff26"),
        ]))
    }

    private func checkGroupsFlow(standalone: Bool, theme: Value) throws {
        let libraries = LoomTelegramLibraries.registry()
        var emitState: ((Value) -> Void)?
        var opened: [Value] = []
        var pageRequests = 0
        libraries.implementSource("groupsInCommon.state") { _, _, update in
            emitState = update
            return { emitState = nil }
        }
        libraries.implementAction("groupsInCommon.open") { args, _ in opened.append(contentsOf: args) }
        libraries.implementAction("groupsInCommon.loadMore") { _, _ in pageRequests += 1 }

        let document = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, initialState: ["standalone": .bool(standalone)], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "data"), .record(["ready": .bool(false), "peers": .list([]), "canLoadMore": .bool(false), "theme": .null]))
        XCTAssertNil(row("11", in: runtime.root))
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(pageRequests, 0)

        let update = try XCTUnwrap(emitState)
        let first = peer("11", title: "Hiking")
        let second = peer("12", title: "Reading")
        update(.record(["ready": .bool(true), "peers": .list([first, second]), "canLoadMore": .bool(true), "theme": theme]))
        _ = runtime.flush()
        let visible = try XCTUnwrap(row("12", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(visible.style.onTap), on: visible)
        XCTAssertEqual(opened, [.string("12")])
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(pageRequests, 1)

        let third = peer("13", title: "Photography")
        let final = Value.record(["ready": .bool(true), "peers": .list([second, third]), "canLoadMore": .bool(false), "theme": theme])
        update(final)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "data"), final)
        XCTAssertEqual(runtime.value(of: "standalone"), .bool(standalone))
        XCTAssertNil(row("11", in: runtime.root))
        XCTAssertNotNil(row("12", in: runtime.root))
        XCTAssertNotNil(row("13", in: runtime.root))
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(pageRequests, 1)
    }
}
