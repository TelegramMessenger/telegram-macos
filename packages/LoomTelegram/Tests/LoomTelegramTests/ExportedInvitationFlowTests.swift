import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ExportedInvitationFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the link card: copy (Share.Link.Copied toast + clipboard), share, QR code modal, and the menu with Edit (closes, opens the edit modal) and Revoke (confirm, revoke behind progress, close)",
        "revoked or expired links offer fewer actions (copy only when revoked; no share/QR when expired)",
        "header title (the link's title or Exported Invitation) with the subtitle: Revoked, Expired, or the time left (a live h:m:s clock within a day)",
        "the usage limit row while the link is active",
        "the admin who created the link, joined and requested importers (paid links with their price); clicking a peer closes the modal and opens their profile",
        "scrolling to the end loads more requested importers first, then joined ones",
        "Done closes the modal; analytics peer_info.invite_links.link",
    ]

    private final class Calls {
        var data: ((Value) -> Void)?
        var clock: ((Value) -> Void)?
        var now = 1000
        var clockRunning: [Bool] = []
        var menu: [LoomMenuItem] = []
        var menuEvent = ""
        var confirmation: [Value] = []
        var effects: [String] = []
        var revenueInput: [Value] = []
    }

    private func make(_ calls: Calls) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("inviteDetails.data") { _, _, update in
            calls.data = update
            return {}
        }
        libraries.implementSource("time.now") { args, _, update in
            calls.clockRunning.append(args[1].isTruthy)
            calls.clock = update
            update(.int(calls.now))
            return {}
        }
        libraries.implement("inviteDetails.dateTime") { .string("Date \($0[0].text)") }
        libraries.implement("inviteDetails.monthlyRevenue") { args in
            calls.revenueInput = args
            return .string("~$6.5")
        }
        for action in ["loadMore", "copy", "share", "showQR", "edit", "openProfile", "revoke"] {
            libraries.implementAction("inviteDetails." + action) { args, _ in
                calls.effects.append(([action] + args.map(\.text)).joined(separator: " "))
            }
        }
        libraries.implementAction("ui.toast") { args, _ in calls.effects.append("toast " + args[0].text) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmation = args }
        libraries.implementAction("ui.done") { _, _ in calls.effects.append("done") }
        libraries.implementAction("ui.menu") { args, _ in
            calls.menuEvent = args[0].text
            calls.menu = LoomMenuItem.parse(args[1])
        }
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("InviteLinksUI/Sources/InviteLinksUI/Loom/invite.details.loom"), encoding: .utf8)
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("peer_info.invite_links.link"))
        XCTAssertEqual(doc.meta["button"], .string("ExportedInvitation.Done"))
        XCTAssertEqual(doc.meta["ready"], .string("details"))
        let environment = DefaultEnvironment(strings: [
            "ExportedInvitation.JoinedViaFolder": "joined via folder invite link",
            "ExportedInvitation.PeopleRequested_other": "%d JOIN REQUESTS",
            "ExportedInvitation.PeopleJoined_other": "%d PEOPLE JOINED",
            "Share.Link.Copied": "Copied to Clipboard",
            "InviteLink.SubFee.Monthly": "%1$@ / month x %2$d",
            "InviteLink.SubFee.Revenue": "You get approximately %@ monthly",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func details(_ changes: [String: Value] = [:]) -> Value {
        .record([
            "ready": .bool(true), "link": .string("https://t.me/+example"), "revoked": .bool(false),
            "permanent": .bool(false), "expiresAt": .null, "usageLimit": .null, "usedCount": .null,
            "admin": .null, "adminIsBot": .bool(false), "price": .null, "wholeStars": .null,
            "joinedCount": .int(0), "requestedCount": .int(0), "joined": .list([]), "requested": .list([]),
            "moreJoined": .bool(false), "moreRequested": .bool(false),
        ].merging(changes) { _, value in value })
    }

    private func peer(_ id: String, viaFolder: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string("Peer " + id), "avatar": .string("peer:" + id), "date": .int(123), "viaFolder": .bool(viaFolder)])
    }

    private func element(_ root: Element, id: String) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element($0, id: id) }.first
    }

    private func texts(_ root: Element) -> [String] {
        (root.kind == .text ? [root.style.text] : []) + root.children.flatMap(texts)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let element = try XCTUnwrap(element(runtime.root, id: id), id)
        runtime.perform(action: try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap, id), on: element)
    }

    func testLinkActionsAndConfirmation() throws {
        let calls = Calls()
        let runtime = try make(calls)
        XCTAssertNil(element(runtime.root, id: "link"))
        calls.data?(details())
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime.root).contains("t.me/+example"))

        try tap(runtime, "link")
        try tap(runtime, "linkMenu", menu: true)
        let contextMenu = calls.menu
        try tap(runtime, "link", menu: true)
        XCTAssertEqual(calls.menu, contextMenu)
        try tap(runtime, "more")
        XCTAssertEqual(calls.menu, contextMenu)
        XCTAssertEqual(calls.menuEvent, "linkAction")
        XCTAssertEqual(calls.menu.filter { !$0.separator }.map { $0.reply.text }, ["copy", "share", "qr", "edit", "revoke"])
        XCTAssertEqual(calls.menu.dropFirst(4).first?.separator, true)
        XCTAssertEqual(calls.menu.last?.destructive, true)
        for pick in ["copy", "share", "qr", "edit", "revoke"] {
            XCTAssertTrue(runtime.handle(calls.menuEvent, [.string(pick)]))
        }
        XCTAssertEqual(calls.effects, ["toast Copied to Clipboard", "copy", "toast Copied to Clipboard", "copy", "share", "showQR", "done", "edit"])
        XCTAssertEqual(calls.confirmation, [
            .string("revokeConfirmed"), .string("Channel.RevokeLink.Confirm.Header"), .string("Channel.RevokeLink.Confirm.Text"),
            .string("Channel.RevokeLink.Confirm.OK"), .bool(false), .string("Modal.Cancel"),
        ])
        XCTAssertTrue(runtime.handle(try XCTUnwrap(calls.confirmation.first).text))
        XCTAssertEqual(calls.effects.last, "revoke revoking")
        XCTAssertTrue(runtime.handle("revoking"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(Array(calls.effects.suffix(3)), ["revoke revoking", "done", "done"])
        XCTAssertEqual(runtime.value(of: "details"), details())
    }

    func testExpiryAndMenuRestrictions() throws {
        let calls = Calls()
        let runtime = try make(calls)
        let active = details(["expiresAt": .int(1001), "usageLimit": .int(12)])
        calls.data?(active)
        _ = runtime.flush()
        XCTAssertEqual(calls.clockRunning.last, true)
        XCTAssertNotNil(element(runtime.root, id: "usageLimit"))

        calls.now = 1001
        calls.clock?(.int(calls.now))
        _ = runtime.flush()
        XCTAssertEqual(calls.clockRunning.last, false)
        XCTAssertNil(element(runtime.root, id: "usageLimit"))
        try tap(runtime, "more")
        XCTAssertEqual(calls.menu.filter { !$0.separator }.map { $0.reply.text }, ["copy", "edit", "revoke"])
        XCTAssertTrue(runtime.handle("linkAction", [.string("share")]))
        XCTAssertTrue(runtime.handle("linkAction", [.string("qr")]))
        XCTAssertTrue(calls.effects.isEmpty)

        calls.data?(details(["adminIsBot": .bool(true), "permanent": .bool(true), "usageLimit": .int(12), "usedCount": .int(0)]))
        _ = runtime.flush()
        XCTAssertNil(element(runtime.root, id: "usageLimit"))
        try tap(runtime, "more")
        XCTAssertEqual(calls.menu.map { $0.reply.text }, ["copy", "share", "qr"])

        calls.data?(details(["revoked": .bool(true)]))
        _ = runtime.flush()
        try tap(runtime, "more")
        XCTAssertEqual(calls.menu.map { $0.reply.text }, ["copy"])
        try tap(runtime, "link")
        XCTAssertEqual(calls.effects, ["toast Copied to Clipboard", "copy"])
        XCTAssertEqual(runtime.value(of: "details"), details(["revoked": .bool(true)]))
    }

    func testLiveImporterRowsPricingAndPagination() throws {
        let calls = Calls()
        let runtime = try make(calls)
        let populated: [String: Value] = [
            "admin": peer("10"), "requested": .list([peer("11")]), "requestedCount": .int(7),
            "joined": .list([peer("11", viaFolder: true)]), "joinedCount": .int(1),
            "price": .string("500"), "wholeStars": .int(500), "moreJoined": .bool(true), "moreRequested": .bool(true),
        ]
        calls.data?(details(populated))
        _ = runtime.flush()
        let shown = texts(runtime.root)
        for text in ["Date 123", "7 JOIN REQUESTS", "1 PEOPLE JOINED", "joined via folder invite link", "500 / month x 1", "You get approximately ~$6.5 monthly"] {
            XCTAssertTrue(shown.contains(text), "\(shown)")
        }
        XCTAssertEqual(calls.revenueInput, [.int(1), .int(500)])
        XCTAssertNotNil(element(runtime.root, id: "admin"))

        XCTAssertTrue(runtime.handle("scrollEnd"))
        var next = populated
        next["moreRequested"] = .bool(false)
        calls.data?(details(next))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("scrollEnd"))
        next["moreJoined"] = .bool(false)
        calls.data?(details(next))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("scrollEnd"))

        try tap(runtime, "requested.11", menu: true)
        XCTAssertEqual(calls.menuEvent, "openProfile")
        XCTAssertEqual(calls.menu.map(\.reply), [.string("11")])
        XCTAssertTrue(runtime.handle(calls.menuEvent, [try XCTUnwrap(calls.menu.first).reply]))
        try tap(runtime, "joined.11")
        XCTAssertEqual(calls.effects, ["loadMore requested", "loadMore joined", "done", "openProfile 11", "done", "openProfile 11"])
        XCTAssertEqual(runtime.value(of: "details"), details(next))
    }
}
