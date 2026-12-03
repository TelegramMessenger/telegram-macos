import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (S-153):
// - Modal titled Example Apps with a close button that closes it; analytics screen stars.app_examples
// - Watches engine.peers.recommendedAppPeerIds(); nil ids mean an empty list
// - Loads each recommended bot peer and keeps the recommendation order, dropping ids with no peer
// - A grey APPS THAT ACCEPT STARS band heads the list
// - Each row shows the bot's avatar, title and badges; the status is its monthly users count or Presence.bot
// - Clicking a row opens the bot's Mini App (StarsHooks.openMiniApp) and leaves the modal open
// - The list follows later recommendation updates, including going empty
// - Recent apps were subscribed but never shown

final class StarAppExamplesFlowTests: XCTestCase {
    func testRecommendationsRenderInOrderAndOpenWithoutClosing() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.app_examples.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()

        let firstID = Value.string("12345678901")
        let secondID = Value.string("98765432109")
        let ids: Value = .list([secondID, firstID])
        let records: Value = .list([
            .record(["id": secondID, "title": .string("Verified app"), "avatar": .string("peer:98765432109"), "bot": .bool(true), "status": .string("12,345 monthly users"), "badge": .string("icon.peerVerified"), "mark": .string(""), "markWidth": .int(16), "leftMark": .string(""), "trust": .string("verified")]),
            .record(["id": firstID, "title": .string("Another app"), "avatar": .string("peer:12345678901"), "bot": .bool(true), "status": .string(""), "badge": .string(""), "mark": .string(""), "markWidth": .int(16), "leftMark": .string(""), "trust": .string("")]),
        ])
        var publishIDs: ((Value) -> Void)?
        var requests: [[Value]] = []
        var launches: [[Value]] = []
        var results: [[Value]] = []
        libraries.implementSource("stars.recommendedApps") { _, _, update in
            publishIDs = update
            return { publishIDs = nil }
        }
        libraries.implementSource("peers.get") { args, _, update in
            requests.append(args)
            update(args == [ids] ? records : .list([]))
            return {}
        }
        libraries.implementAction("stars.openRecommendedApp") { args, _ in launches.append(args) }
        libraries.implementAction("ui.done") { args, _ in results.append(args) }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "ExampleApps.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertNil(document.meta["button"])
        XCTAssertNil(document.meta["analytics"])
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()

        func elements(_ root: Element) -> [Element] {
            [root] + root.children.flatMap(elements)
        }

        func visibleIDs(_ tree: [Element]) -> [String] {
            tree.map { $0.style.id }.filter { !$0.isEmpty }
        }

        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "apps"), .list([]))
        XCTAssertEqual(visibleIDs(elements(runtime.root)), ["header"])
        XCTAssertEqual(requests, [[.list([])]])

        try XCTUnwrap(publishIDs)(ids)
        _ = runtime.flush()
        XCTAssertEqual(requests, [[.list([])], [ids]])
        XCTAssertEqual(runtime.value(of: "appIds"), ids)
        XCTAssertEqual(runtime.value(of: "apps"), records)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertNotNil(runtime.realize(list, row: 0))
        XCTAssertNotNil(runtime.realize(list, row: 1))
        let tree = elements(runtime.root)
        XCTAssertEqual(visibleIDs(tree), ["header", secondID.text, firstID.text])
        XCTAssertEqual(tree.filter { $0.kind == .text }.map { $0.style.text }, [
            "ExampleApps.Header", "Verified app", "12,345 monthly users", "Another app", "Presence.bot",
        ])
        XCTAssertEqual(tree.filter { $0.kind == .image }.map { $0.style.image }, ["peer:98765432109", "icon.peerVerified", "peer:12345678901"])
        XCTAssertEqual(tree.filter { $0.kind == .divider }.count, 1)

        for id in [secondID, firstID] {
            let row = try XCTUnwrap(tree.first(where: { $0.style.id == id.text }))
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        XCTAssertEqual(launches, [[secondID], [firstID]])
        XCTAssertTrue(results.isEmpty)

        try XCTUnwrap(publishIDs)(.list([]))
        _ = runtime.flush()
        XCTAssertEqual(requests.last, [.list([])])
        XCTAssertEqual(runtime.value(of: "apps"), .list([]))
        XCTAssertEqual(visibleIDs(elements(runtime.root)), ["header"])

        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(results, [[]])
        XCTAssertEqual(launches, [[secondID], [firstID]])
    }

    func testLegacyModalSizeHeaderAndPresenceFallbackOrder() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.app_examples.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let ids: Value = .list([.string("101"), .string("102"), .string("103")])
        let records: Value = .list([
            .record(["id": .string("101"), "title": .string("Alpha Bot"), "avatar": .string("peer:101"), "bot": .bool(true), "status": .string("42,000 monthly users"), "badge": .string(""), "mark": .string(""), "markWidth": .int(16), "leftMark": .string(""), "trust": .string("")]),
            .record(["id": .string("102"), "title": .string("Beta Bot"), "avatar": .string("peer:102"), "bot": .bool(true), "status": .string(""), "badge": .string(""), "mark": .string(""), "markWidth": .int(16), "leftMark": .string(""), "trust": .string("")]),
            .record(["id": .string("103"), "title": .string("Gamma User"), "avatar": .string("peer:103"), "bot": .bool(false), "status": .string("last seen recently"), "badge": .string(""), "mark": .string(""), "markWidth": .int(16), "leftMark": .string(""), "trust": .string("")]),
        ])
        libraries.implementSource("stars.recommendedApps") { _, _, update in
            update(ids)
            return {}
        }
        libraries.implementSource("peers.get") { _, _, update in
            update(records)
            return {}
        }
        libraries.implementAction("stars.openRecommendedApp") { _, _ in }
        libraries.implementAction("ui.done") { _, _ in }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "ExampleApps.Title")
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["height"], .int(300))

        let runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        var rowIds: [String] = []
        var texts: [String] = []
        var dividers = 0
        runtime.root.forEachDescendant { element in
            if !element.style.id.isEmpty { rowIds.append(element.style.id) }
            if element.kind == .text { texts.append(element.style.text) }
            if element.kind == .divider { dividers += 1 }
        }
        XCTAssertEqual(rowIds, ["header", "101", "102", "103"])
        XCTAssertEqual(texts, [
            "ExampleApps.Header",
            "Alpha Bot", "42,000 monthly users",
            "Beta Bot", "Presence.bot",
            "Gamma User", "Presence.bot",
        ])
        XCTAssertEqual(dividers, 2)
    }
}
