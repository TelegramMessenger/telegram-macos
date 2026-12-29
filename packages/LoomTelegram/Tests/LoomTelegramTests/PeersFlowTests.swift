import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class PeersFlowTests: XCTestCase {
    private let source = """
    import peers
    state ids = []
    state opened = ""
    state peers = [] from peers.get(ids)
    on open(id) { opened = id }
    Screen {
        Card {
            for p, i in peers {
                if i > 0 { RowSeparator(inset: 46) }
                PeerRow(id: p.id, avatar: p.avatar, title: p.title, status: p.status, statusColor: p.statusColor)
            }
        }
    }
    """

    private func find(_ runtime: LoomRustSession, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    func testPeerRowsFollowThePeersSource() throws {
        let libraries = LoomTelegramLibraries.registry()
        var args: [Value] = []
        var push: ((Value) -> Void)?
        libraries.implementSource("peers.get") { a, _, update in
            args = a
            push = update
            return {}
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRustSession(document: doc, initialState: ["ids": .list([.string("101"), .int(202)])], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(args, [.list([.string("101"), .int(202)])])
        XCTAssertTrue(find(runtime) { $0.style.id == "101" }.isEmpty, "no rows before the first value")

        func record(_ id: String, _ title: String, _ status: String, _ color: String) -> Value {
            .record(["id": .string(id), "title": .string(title), "status": .string(status), "statusColor": .string(color), "avatar": .string("peer:" + id)])
        }
        push?(.list([record("101", "Alice", "online", "accent"), record("202", "Bob", "last seen recently", "secondary")]))
        _ = runtime.flush()
        XCTAssertEqual(find(runtime) { $0.kind == .image && $0.style.image.hasPrefix("peer:") }.map { $0.style.image }, ["peer:101", "peer:202"])
        XCTAssertEqual(find(runtime) { $0.kind == .text }.map { $0.style.text }, ["Alice", "online", "Bob", "last seen recently"])

        let bob = try XCTUnwrap(find(runtime) { $0.style.id == "202" }.first)
        runtime.perform(action: try XCTUnwrap(bob.style.onTap), on: bob)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "opened"), .string("202"))

        push?(.list([record("202", "Bob", "online", "accent")]))
        _ = runtime.flush()
        XCTAssertEqual(find(runtime) { $0.kind == .text }.map { $0.style.text }, ["Bob", "online"])
    }

    func testPeersGetIsReservedForAppScreens() {
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user)) { error in
            XCTAssertTrue("\(error)".contains("peers.get"), "\(error)")
        }
    }
}
