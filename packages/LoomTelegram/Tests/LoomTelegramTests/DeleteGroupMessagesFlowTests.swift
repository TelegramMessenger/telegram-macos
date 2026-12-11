import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DeleteGroupMessagesFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "options: report spam, delete all from the author(s), ban, delete reactions; each can be revealed per author and picked per peer (toggleReveal, toggleSelected, togglePeerSelected)",
        "spam has its own button; multiple authors are picked independently",
        "deleting reactions and all of an author's reactions are independent",
        "ban fully or partially: the restriction rights with media dependencies; rights the admin can't grant are disabled (toggleBan, toggleRight, toggleMedia)",
        "ban from the whole community (toggleBanFromCommunity) needs the DeleteGroupMessages.WarningTitle confirmation listing the chats",
        "Proceed requires authorization (Lockdown can still block it), applies the picked actions once and completes",
    ]

    private final class Calls {
        var authorize: [[Value]] = []
        var confirm: [[Value]] = []
        var apply: [[Value]] = []
        var results: [[Value]] = []
        var info: [[Value]] = []
        var updateCommunity: ((Value) -> Void)?
    }

    private func screen(_ calls: Calls, authors: [String] = ["alice"], reaction: Bool = false, canBan: Bool = true, canDeleteReactions: Bool = true, messageCount: Int? = nil, defaultBanMask: Value = 16) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.delete_group_messages.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("groupMessageModeration.options") { _, _, update in
            update(.record([
                "ready": .bool(true), "reactionAuthor": reaction ? .string("alice") : .null, "messageCount": .int(messageCount ?? authors.count),
                "groupTitle": .string("Lab Group"),
                "peerIds": .list(authors.map(Value.string)),
                "peers": .list(authors.map { .record(["id": .string($0), "title": .string($0), "compactTitle": .string($0.capitalized)]) }),
                "canBan": .bool(canBan), "canDeleteReactions": .bool(canDeleteReactions), "defaultBanMask": defaultBanMask, "textRight": 1, "mediaRight": 2,
                "rights": .list([
                    self.right(1, "Send text"),
                    self.right(2, "Send media", dependencyMask: 12),
                    self.right(16, "Change info"),
                ]),
                "mediaRights": .list([self.right(4, "Photos"), self.right(8, "Links", dependencyMask: 1)]),
            ]))
            return {}
        }
        libraries.implementSource("groupMessageModeration.community") { [weak calls] _, _, update in
            calls?.updateCommunity = update
            return { calls?.updateCommunity = nil }
        }
        libraries.implementAction("groupMessageModeration.authorize") { args, _ in calls.authorize.append(args) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirm.append(args) }
        libraries.implementAction("groupMessageModeration.apply") { args, _ in calls.apply.append(args) }
        libraries.implementAction("ui.info") { args, _ in calls.info.append(args) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("chat.delete_options"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func right(_ id: Int, _ title: String, dependencyMask: Int = 0) -> Value {
        .record(["id": .int(id), "titleKey": .string(title), "dependencyMask": .int(dependencyMask)])
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    private func button(_ runtime: LoomRuntime) -> LoomRecord {
        guard case let .record(value)? = runtime.value(of: "button") else { return [:] }
        return value
    }

    private func selection(_ calls: Calls) throws -> LoomRecord {
        let args = try XCTUnwrap(calls.apply.last)
        guard case let .record(value) = args[1] else { throw CocoaError(.coderInvalidValue) }
        return value
    }

    func testDefaultDeleteRequiresAuthorizationAndCompletesOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(button(runtime)["title"], .string("Supergroup.DeleteRestriction.Delete"))
        XCTAssertEqual(button(runtime)["enabled"], .bool(true))
        try tap(runtime, "delete")
        XCTAssertEqual(button(runtime)["enabled"], .bool(false))
        runtime.handle("primary")
        XCTAssertTrue(calls.authorize.isEmpty)
        try tap(runtime, "delete")
        runtime.handle("primary")
        runtime.handle("primary")
        XCTAssertEqual(calls.authorize.count, 1)
        XCTAssertEqual(button(runtime)["enabled"], .bool(false))
        XCTAssertTrue(calls.apply.isEmpty)
        runtime.handle("authorized", [.string("allowed")])
        XCTAssertEqual(try selection(calls)["delete"], .bool(true))
        XCTAssertEqual(try selection(calls)["history"], .list([]))
        runtime.handle("applied", [.string("applied")])
        XCTAssertEqual(calls.results, [[]])
        runtime.handle("primary")
        XCTAssertEqual(calls.apply.count, 1)
        XCTAssertEqual(runtime.value(of: "pending"), .null)
    }

    func testDeleteOnlyAdminCanConfirmOneOrMoreMessagesWithoutDefaultBans() throws {
        for count in [1, 2] {
            let calls = Calls()
            let runtime = try screen(calls, authors: ["812"], canBan: false, messageCount: count, defaultBanMask: .null)
            XCTAssertNil(row(runtime, "ban"))
            XCTAssertEqual(button(runtime)["title"], .string("Supergroup.DeleteRestriction.Delete"))
            XCTAssertEqual(button(runtime)["enabled"], .bool(true))
            runtime.handle("primary")
            XCTAssertEqual(calls.authorize.count, 1)
            runtime.handle("authorized", [.string("allowed")])
            XCTAssertEqual(calls.apply.count, 1)
            let result = try selection(calls)
            XCTAssertEqual(result["delete"], .bool(true))
            XCTAssertEqual(result["history"], .list([]))
            XCTAssertEqual(result["ban"], .list([]))
        }
    }

    func testMultipleAuthorsCanBePickedIndependentlyAndSpamHasItsOwnButton() throws {
        let calls = Calls()
        let runtime = try screen(calls, authors: ["alice", "bob"])
        try tap(runtime, "delete")
        try tap(runtime, "spam")
        XCTAssertEqual(button(runtime)["title"], .string("Supergroup.DeleteRestriction.Report"))
        try tap(runtime, "expand.history")
        try tap(runtime, "history.alice")
        try tap(runtime, "expand.ban")
        try tap(runtime, "ban")
        try tap(runtime, "ban.alice")
        XCTAssertEqual(button(runtime)["title"], .string("Supergroup.DeleteRestriction.Proceed"))
        runtime.handle("primary")
        runtime.handle("authorized", [.string("allowed")])
        let result = try selection(calls)
        XCTAssertEqual(result["spam"], .bool(true))
        XCTAssertEqual(result["history"], .list([.string("alice")]))
        XCTAssertEqual(result["ban"], .list([.string("bob")]))
    }

    func testReactionDeletionAndAllAuthorReactionsAreIndependent() throws {
        let calls = Calls()
        let runtime = try screen(calls, reaction: true, canBan: false)
        XCTAssertNil(row(runtime, "ban"))
        XCTAssertEqual(runtime.value(of: "modalTitle"), .string("DeleteGroupMessages.ReactionTitle"))
        try tap(runtime, "delete")
        try tap(runtime, "expand.history")
        try tap(runtime, "allMessages")
        try tap(runtime, "allReactions")
        try tap(runtime, "allMessages")
        runtime.handle("primary")
        runtime.handle("authorized", [.string("allowed")])
        let result = try selection(calls)
        XCTAssertEqual(result["delete"], .bool(false))
        XCTAssertEqual(result["history"], .list([]))
        XCTAssertEqual(result["reactions"], .list([.string("alice")]))
    }

    func testPartialRestrictionEditsMediaDependenciesAndSkipsDisabledRights() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try tap(runtime, "delete")
        try tap(runtime, "ban")
        runtime.handle("link", [.string("part")])
        XCTAssertEqual(button(runtime)["title"], .string("Supergroup.DeleteRestriction.Restrict"))
        try tap(runtime, "permission.media")
        XCTAssertNotNil(row(runtime, "permission.8"))
        try tap(runtime, "permission.8")
        XCTAssertEqual(runtime.value(of: "allowedRights"), .list([.int(2), .int(16), .int(4)]))
        try tap(runtime, "permission.16")
        XCTAssertEqual(runtime.value(of: "allowedRights"), .list([.int(2), .int(16), .int(4)]))
        let mediaSwitch = try XCTUnwrap(row(runtime, "permission.media.switch"))
        runtime.perform(action: try XCTUnwrap(mediaSwitch.style.onChange), on: mediaSwitch, arguments: [.bool(false)])
        runtime.handle("primary")
        runtime.handle("authorized", [.string("allowed")])
        XCTAssertEqual(try selection(calls)["rights"], .list([.int(16)]))
        XCTAssertEqual(try selection(calls)["banFully"], .bool(false))
    }

    func testCommunityWarningMustBeConfirmedAndLockdownCanStillBlockApply() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertNil(row(runtime, "community"))
        calls.updateCommunity?(.record([
            "canBan": .bool(true), "joinedIds": ["b", "c"], "creatorIds": .list([.string("chat")]),
            "chats": ["chat": ["title": "Lab Channel", "members": 22]],
        ]))
        try tap(runtime, "community")
        runtime.handle("primary")
        runtime.handle("authorized", [.string("cancelled")])
        XCTAssertTrue(calls.confirm.isEmpty)
        XCTAssertEqual(runtime.value(of: "pending"), .null)
        runtime.handle("primary")
        runtime.handle("authorized", [.string("allowed")])
        XCTAssertEqual(calls.confirm.count, 1)
        XCTAssertEqual(calls.confirm.first?[1], .string("DeleteGroupMessages.WarningTitle"))
        XCTAssertTrue(calls.confirm.first?[2].text.contains("Lab Channel") == true)
        XCTAssertTrue(calls.apply.isEmpty)
        runtime.handle("communityConfirmed", [])
        runtime.handle("applied", [.string("blocked")])
        XCTAssertEqual(try selection(calls)["community"], .bool(true))
        XCTAssertEqual(calls.info.count, 1)
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertEqual(button(runtime)["enabled"], .bool(true))
        runtime.handle("primary")
        runtime.handle("authorized", [.string("blocked")])
        XCTAssertEqual(calls.info.count, 2)
        XCTAssertEqual(calls.apply.count, 1)
    }
}
