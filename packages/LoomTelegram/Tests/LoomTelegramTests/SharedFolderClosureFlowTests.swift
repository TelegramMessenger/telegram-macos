import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class SharedFolderClosureFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "invite: the folder's chats to join with select/deselect all; Join (submit) adds the folder and joins the selected chats, one request at a time until it finishes",
        "an existing folder keeps its joined chats selected and can close without joining",
        "updates: join the new chats or dismiss them; the title follows the selection",
        "remove: the chats to leave with defaults; confirmation only when the folder has shared links",
        "links: open, copy and delete (confirmed, rolled back on failure)",
        "create link: the limit alert, the no-eligible-chats notice, and the exported link opening its editor",
    ]

    private struct Invocation: Equatable {
        let name: String
        let args: [Value]
    }

    private final class Calls {
        var invocations: [Invocation] = []
        var replies: [String: LoomCall] = [:]
        var updateLinks: ((Value) -> Void)?

        func args(_ name: String) -> [[Value]] {
            invocations.filter { $0.name == name }.map(\.args)
        }

        func reply(_ action: String, _ event: String, _ values: [Value] = []) throws {
            try XCTUnwrap(replies[action], action).send(event, values)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func peer(_ id: String, joined: Bool = false, kind: String = "group") -> Value {
        .record(["id": .string(id), "title": .string("Chat " + id), "joined": .bool(joined), "isChannel": .bool(kind == "channel"), "isForum": .bool(kind == "forum")])
    }

    private func link(_ id: String, title: String = "", revoked: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string(title), "url": .string("https://t.me/addlist/" + id), "peerIds": .list([.int(1), .int(2)]), "revoked": .bool(revoked)])
    }

    private func screen(_ calls: Calls, mode: String = "join", existing: Bool = false, peers: [Value] = [], defaults: Value = .null, hasSharedLinks: Bool = false, links: [Value] = []) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("FolderSharingUI/Sources/FolderSharingUI/Loom/folder.sharing.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("folderSharing.memberCounts") { _, _, update in
            update(.record(["1": .int(125)]))
            return {}
        }
        libraries.implementSource("folderSharing.links") { _, _, update in
            calls.updateLinks = update
            update(.list(links))
            return { calls.updateLinks = nil }
        }
        for name in [
            "ui.toast", "ui.done", "ui.confirm", "ui.info", "ui.menu",
            "folderSharing.join", "folderSharing.dismissUpdates", "folderSharing.remove",
            "folderSharing.createLink", "folderSharing.openLink", "folderSharing.deleteLink",
            "folderSharing.copyLink", "folderSharing.showLimit", "folderSharing.notify", "folderSharing.showFolder",
        ] {
            libraries.implementAction(name) { args, call in
                calls.invocations.append(Invocation(name: name, args: args))
                calls.replies[name] = call
            }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["titleState"], .string("modalTitle"))
        let folder: Value = .record([
            "name": .string("Work"),
            "nameSpans": .list([.record(["text": .string("Work")])]),
            "mode": .string(mode),
            "localFilterId": existing ? .int(10) : .null,
            "hasSharedLinks": .bool(hasSharedLinks),
            "defaultSelection": defaults,
            "peers": .list(peers),
        ])
        let environment = DefaultEnvironment(strings: ["SharedFolder.Title.AddChats_other": "Add %d chats"])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["folder": folder], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func findElement(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let row = try XCTUnwrap(findElement(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(menu ? row.style.onMenu : row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func button(_ runtime: LoomRuntime, title: String, enabled: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string(title), "enabled": .bool(enabled)]), file: file, line: line)
    }

    func testJoinSelectionAndSubmitReserveOneRequestUntilItFinishes() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1"), peer("2")])
        XCTAssertEqual(runtime.value(of: "counts"), .record(["1": .int(125)]))
        XCTAssertEqual(runtime.value(of: "selected"), .list([.string("1"), .string("2")]))
        try tap(runtime, "selectAll")
        button(runtime, title: "SharedFolder.Done.AddFolder", enabled: false)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.invocations.isEmpty)

        try tap(runtime, "1")
        button(runtime, title: "SharedFolder.Done.AddFolder")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        try tap(runtime, "2")
        XCTAssertEqual(calls.args("folderSharing.join"), [[.string("joined"), .list([.string("1")])]])
        XCTAssertEqual(runtime.value(of: "selected"), .list([.string("1")]))
        XCTAssertEqual(runtime.value(of: "joining"), .bool(true))

        try calls.reply("folderSharing.join", "joined", [.string("cancelled")])
        XCTAssertEqual(runtime.value(of: "joining"), .bool(false))
        button(runtime, title: "SharedFolder.Done.AddFolder")
        XCTAssertTrue(runtime.handle("primary"))
        try calls.reply("folderSharing.join", "joined", [.string("sharedFolders")])
        XCTAssertEqual(calls.args("folderSharing.showLimit"), [[.string("sharedFolders")]])
        XCTAssertTrue(runtime.handle("primary"))
        try calls.reply("folderSharing.join", "joined", [.string(""), .int(10), .string("Work"), .int(1)])
        XCTAssertEqual(calls.invocations.suffix(3).map(\.name), ["ui.done", "folderSharing.notify", "folderSharing.showFolder"])
        XCTAssertEqual(calls.args("folderSharing.showFolder"), [[.int(10)]])
    }

    func testExistingFolderKeepsJoinedRowsSelectedAndCanCloseWithoutJoining() throws {
        let calls = Calls()
        let runtime = try screen(calls, existing: true, peers: [peer("1"), peer("2", joined: true, kind: "channel"), peer("3", joined: true)])
        try tap(runtime, "2")
        try tap(runtime, "3")
        XCTAssertEqual(calls.args("ui.toast").map { $0[0] }, [
            .string("SharedFolder.Alert.AlreadyMember.Channel"), .string("SharedFolder.Alert.AlreadyMember.Group"),
        ])
        try tap(runtime, "1")
        XCTAssertEqual(runtime.value(of: "selected"), .list([.string("2"), .string("3")]))
        button(runtime, title: "Modal.OK")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.invocations.last?.name, "ui.done")
        XCTAssertTrue(calls.args("folderSharing.join").isEmpty)
    }

    func testUpdatesCanJoinOrDismissAndTitleFollowsSelection() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "updates", existing: true, peers: [peer("1"), peer("2")])
        button(runtime, title: "SharedFolder.Done.JoinChats")
        let initialTitle = runtime.value(of: "modalTitle")
        try tap(runtime, "selectAll")
        button(runtime, title: "SharedFolder.Done.DonNotJoinChats")
        XCTAssertNotEqual(runtime.value(of: "modalTitle"), initialTitle)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.invocations.map(\.name), ["folderSharing.dismissUpdates", "ui.done"])

        let joining = Calls()
        let update = try screen(joining, mode: "updates", existing: true, peers: [peer("1"), peer("2")])
        try tap(update, "2")
        XCTAssertTrue(update.handle("primary"))
        try joining.reply("folderSharing.join", "joined", [.string(""), .null, .string("Work"), .int(1)])
        XCTAssertEqual(joining.invocations.map(\.name), ["folderSharing.join", "ui.done", "folderSharing.notify"])
    }

    func testRemoveUsesDefaultsAndConfirmsOnlyWhenThereAreSharedLinks() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "remove", existing: true, peers: [peer("1"), peer("2")], defaults: .list([.string("2"), .string("missing")]), hasSharedLinks: true)
        XCTAssertEqual(runtime.value(of: "selected"), .list([.string("2")]))
        button(runtime, title: "SharedFolder.Done.RemoveFolderAndChats")
        try tap(runtime, "selectAll")
        try tap(runtime, "selectAll")
        button(runtime, title: "SharedFolder.Done.RemoveFolder")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.invocations.map(\.name), ["ui.confirm"])
        try calls.reply("ui.confirm", "removeConfirmed")
        XCTAssertEqual(calls.invocations.map(\.name), ["ui.confirm", "folderSharing.remove", "ui.done"])
        XCTAssertEqual(calls.args("folderSharing.remove"), [[.list([])]])

        let immediate = Calls()
        let unshared = try screen(immediate, mode: "remove", existing: true, peers: [peer("1")], defaults: .list([.string("1")]))
        XCTAssertTrue(unshared.handle("primary"))
        XCTAssertEqual(immediate.invocations.map(\.name), ["folderSharing.remove", "ui.done"])
        XCTAssertEqual(immediate.args("folderSharing.remove"), [[.list([.string("1")])]])
    }

    func testLinksOpenCopyAndConfirmDeletionWithRollback() throws {
        let calls = Calls()
        let first = link("one", title: "Invite")
        let second = link("two", revoked: true)
        let runtime = try screen(calls, mode: "links", links: [first, second])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.invocations.isEmpty)
        try tap(runtime, "one")
        XCTAssertEqual(calls.args("folderSharing.openLink"), [[.string("one")]])
        try tap(runtime, "two", menu: true)
        let menu = LoomMenuItem.parse(try XCTUnwrap(calls.args("ui.menu").last)[1])
        XCTAssertEqual(menu.count, 3)
        XCTAssertTrue(menu[1].separator)
        XCTAssertTrue(menu[2].destructive)

        try calls.reply("ui.menu", "linkMenu", [menu[0].reply])
        XCTAssertEqual(calls.invocations.suffix(2).map(\.name), ["ui.toast", "folderSharing.copyLink"])
        XCTAssertEqual(calls.args("folderSharing.copyLink"), [[.string("two")]])
        try calls.reply("ui.menu", "linkMenu", [menu[2].reply])
        XCTAssertEqual(calls.invocations.last?.name, "ui.confirm")
        try calls.reply("ui.confirm", "deleteConfirmed")
        XCTAssertEqual(calls.args("folderSharing.deleteLink"), [[.string("two"), .string("deleted")]])
        XCTAssertEqual(runtime.value(of: "linkToDelete"), .null)
        calls.updateLinks?(.list([first]))
        XCTAssertNil(findElement(runtime, "two"))
        calls.updateLinks?(.list([first, second]))
        try calls.reply("folderSharing.deleteLink", "deleted", [.bool(false)])
        XCTAssertEqual(calls.args("ui.info"), [[.string("UnknownError")]])
        XCTAssertNotNil(findElement(runtime, "two"))
    }

    func testCreateLinkHandlesLimitMissingEligiblePeerAndExportedLink() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "links")
        try tap(runtime, "createLink")
        try tap(runtime, "createLink")
        XCTAssertEqual(calls.args("folderSharing.createLink"), [[.string("created")]])
        XCTAssertEqual(runtime.value(of: "creating"), .bool(true))
        try calls.reply("folderSharing.createLink", "created", [.string("someUserTooManyChannels")])
        XCTAssertEqual(calls.args("ui.info"), [[.string("SharedFolder.Error.SomeUserTooMany")]])
        XCTAssertEqual(runtime.value(of: "creating"), .bool(false))

        try tap(runtime, "createLink")
        try calls.reply("folderSharing.createLink", "created", [.string(""), .null])
        XCTAssertEqual(calls.args("folderSharing.openLink"), [[.null]])
        try tap(runtime, "createLink")
        calls.updateLinks?(.list([link("new")]))
        try calls.reply("folderSharing.createLink", "created", [.string(""), .string("new")])
        XCTAssertEqual(calls.args("folderSharing.openLink"), [[.null], [.string("new")]])
        XCTAssertNotNil(findElement(runtime, "new"))
        XCTAssertEqual(runtime.value(of: "creating"), .bool(false))
    }
}
