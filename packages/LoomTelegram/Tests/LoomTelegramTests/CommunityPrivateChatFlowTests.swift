import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class CommunityPrivateChatFlowTests: XCTestCase {
    private func makeRuntime(state: [String: Value], done: @escaping ([Value]) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.private_chat.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in done(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["header"], .bool(false))
        XCTAssertEqual(document.meta["button"], .string("Community.MessageGroupOwner"))
        XCTAssertEqual(document.meta["cancelButton"], .string("Modal.Cancel"))
        XCTAssertEqual(document.meta["buttonLayout"], .string("glass"))
        XCTAssertNil(document.meta["returnKey"])

        let environment = DefaultEnvironment(strings: [
            "Community.Group": "Group",
            "Community.Members_other": "%1$d members",
            "Community.InviteOnlyInfo": "This group is invite-only.\nOnly its members can view it.",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ root: Element) -> [Element] {
        [root] + root.children.flatMap(elements)
    }

    func testPrimaryReturnsMessageOwnerOnce() throws {
        var results: [[Value]] = []
        let runtime = try makeRuntime(state: [
            "chatTitle": .string("Lab Private Group"),
            "avatar": .string("peer:123"),
            "memberCount": .int(125),
            "hasOwner": .bool(true),
        ]) { results.append($0) }
        let rows = elements(runtime.root)
        let header = try XCTUnwrap(rows.first { $0.style.id == "header" })
        let notice = try XCTUnwrap(rows.first { $0.style.id == "notice" })
        XCTAssertNil(header.style.onTap)
        XCTAssertNil(notice.style.onTap)
        XCTAssertTrue(elements(header).contains { $0.kind == .image })
        XCTAssertEqual(elements(header).filter { $0.kind == .text }.map { $0.style.text }, ["Lab Private Group", "125 members"])
        XCTAssertEqual(elements(notice).filter { $0.kind == .text }.map { $0.style.text }, ["This group is invite-only.\nOnly its members can view it."])

        XCTAssertFalse(runtime.handle("key", [.string("return")]))
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertEqual(results, [])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [[.string("messageOwner")]])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testCancelReturnsNoActionWithOrWithoutOwner() throws {
        var results: [[Value]] = []
        let withOwner = try makeRuntime(state: ["hasOwner": .bool(true)]) { results.append($0) }
        XCTAssertTrue(withOwner.handle("cancel"))
        XCTAssertTrue(withOwner.handle("primary"))
        XCTAssertEqual(withOwner.value(of: "finished"), .bool(true))
        XCTAssertEqual(results, [[]])

        let withoutOwner = try makeRuntime(state: [:]) { results.append($0) }
        XCTAssertEqual(withoutOwner.value(of: "button"), .record(["title": .string("Modal.Cancel")]))
        XCTAssertTrue(withoutOwner.handle("primary"))
        XCTAssertEqual(withoutOwner.value(of: "finished"), .bool(true))
        XCTAssertEqual(results, [[], []])
    }

    func testMissingPeerAndNonpositiveCounts() throws {
        for count in [0, -1] {
            let runtime = try makeRuntime(state: ["memberCount": .int(count)]) { _ in XCTFail("Unexpected completion") }
            let header = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "header" })
            XCTAssertFalse(elements(header).contains { $0.kind == .image })
            XCTAssertEqual(elements(header).filter { $0.kind == .text }.map { $0.style.text }, ["Group"])
        }
    }
}
