import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

// Legacy behaviour (S-071), InviteLinksController.swift before this commit:
// 1. Title ManageLinks.TitleNew; for another administrator's links the admin's name and ManageLinks.TitleCount_other(totalCount) as the bar status (testCreatorPushAndBotAdminMenuRestrictions).
// 2. The primary (permanent) link with copy and share buttons, its joiners opening the invite details; a public chat shows its t.me address instead unless it is an admin's list (testPermanentCopyShareUsageAndMenu, testPublicLinkCopiesTheFullURLFromBothEntryPoints).
// 3. Primary menu: Copy, QR code, Revoke (not for a bot admin); public address menu: Copy (testPermanentCopyShareUsageAndMenu, testPublicLinkCopiesTheFullURLFromBothEntryPoints, testCreatorPushAndBotAdminMenuRestrictions).
// 4. Active link menu: Copy; Share and QR code while not expired; Edit unless permanent; Revoke unless the admin is a bot; expiry follows the clock (testActiveMenuTracksExpiryAndConfirmsRevocation).
// 5. Revoke asks Channel.RevokeLink.Confirm, then revokes with progress and the success check (testActiveMenuTracksExpiryAndConfirmsRevocation).
// 6. Edit opens the invite editor and saves with progress and the success check (testActiveMenuTracksExpiryAndConfirmsRevocation; editor and progress: swift inviteLinks.edit).
// 7. Create Link (not in an admin's list) opens the editor, creates the link with progress, copies it and shows InviteLink.Create.Copied (testLoadingAndCreatingThenOpeningAnInvite).
// 8. Copy shows Share.Link.Copied (testPermanentCopyShareUsageAndMenu).
// 9. Tapping a link opens ExportedInvitationController from its row (testLoadingAndCreatingThenOpeningAnInvite).
// 10. Revoked links: menu Delete (no confirmation); Delete All asks ManageLinks.DeleteAll.Confirm, then deletes with progress and the success check (testRevokedListUsesTheDeleteMenuAndConfirmsBulkDeletion).
// 11. Other administrators' links open their own list (testCreatorPushAndBotAdminMenuRestrictions).
// 12. Scrolling to the bottom loads the next page; a loading row until the first page (testLoadingAndCreatingThenOpeningAnInvite).
// 13. Link rows (InviteLinkRowItem): a 36 pt disc in the state colour, accent.lighter permanent, grayIcon.darker revoked, red.darker expired or at its usage limit, otherwise blended green.darker -> peerAvatarOrangeBottom -> red.darker by the elapsed share of expireDate - (startDate ?? date); the FireTimer ring around it while the link has an expiry and is neither expired nor revoked; the ring goes and the disc turns red when the clock passes the expiry (testRowsDrawTheExpiryRingInTheStateColour).
// 14. The primary box (ExportedInvitationRowItem): 158 pt with a usable link or while loading, 106 pt when the permanent link expired or was revoked (no Copy/Share room), 118 pt for a public address; Copy and Share are inert without a copyable link; the usage line shows up to three joined peers as a 30 pt stack, 24 pt apart, the first unclipped and on top; like legacy the count starts where the stack-and-count group would start if centred on the row width rather than the card's, with the stack 5 pt left of it (57 pt left of centre at 600 pt) (testPrimaryBoxHeightsAndTheJoinedStack).
// 15. The active, revoked and other-admin lists are TableView rows: Loom Lists, realised as they scroll in (testRowsDrawTheExpiryRingInTheStateColour).
// Legacy bug not copied: the public address menu's Copy copied the bare username; it copies the t.me URL like the copy button.

final class InviteLinksFlowTests: XCTestCase {
    private let primary = "https://t.me/+primary"
    private let active = "https://t.me/+active"
    private let revoked = "https://t.me/+revoked"
    private let address = "https://t.me/lab"

    private final class Calls {
        var actions: [(name: String, args: [Value])] = []
        var update: ((Value) -> Void)?
        var setTime: ((Value) -> Void)?

        var names: [String] { actions.map(\.name) }

        func arguments(_ name: String) -> [Value]? {
            actions.last { $0.name == name }?.args
        }

        func menuIDs() -> [String] {
            LoomMenuItem.parse(arguments("ui.menu")?[1] ?? .null).compactMap { $0.separator ? nil : $0.reply.asString }
        }
    }

    private func invite(_ url: String, permanent: Bool = false, revoked: Bool = false, expires: Int? = nil, start: Int = 0, limit: Int? = nil, joined: Int = 3) -> Value {
        .record([
            "url": .string(url), "title": .null, "permanent": .bool(permanent), "revoked": .bool(revoked),
            "joined": .int(joined), "expires": expires.map(Value.int) ?? .null, "start": .int(start), "limit": limit.map(Value.int) ?? .null,
        ])
    }

    private func snapshot(primary: Value = .null, active: Value = .list([]), revoked: [Value] = [], publicAddress: Bool = false, isAdmin: Bool = false, bot: Bool = false, creators: [Value] = [], joined: [Value] = [], more: Bool = false) -> Value {
        .record([
            "ready": .bool(true), "isAdmin": .bool(isAdmin), "adminIsBot": .bool(bot), "isChannel": .bool(publicAddress),
            "peerTitle": .string("Lab Group"), "adminTitle": isAdmin ? .string("Alice") : .null, "totalCount": .int(6),
            "active": active, "revoked": .list(revoked), "primary": primary,
            "publicURL": publicAddress ? .string(address) : .null, "publicLabel": publicAddress ? .string("t.me/lab") : .null,
            "joined": .list(joined), "creators": .list(creators), "canLoadMore": .bool(more),
        ])
    }

    private func screen(_ data: Value, confirm: Bool = true, environment: LoomEnvironment = DefaultEnvironment()) throws -> (LoomRuntime, Calls) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = root.appendingPathComponent("InviteLinksUI/Sources/InviteLinksUI/Loom/invite.links.loom")
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implementSource("inviteLinks.state") { _, _, update in
            calls.update = update
            update(data)
            return {}
        }
        libraries.implementSource("time.now") { _, call, update in
            calls.setTime = update
            update(call.previous == nil ? .int(100) : call.current)
            return {}
        }
        let actions = ["navigationLabel", "loadMore", "copy", "share", "showQR", "open", "openAdmin", "create", "edit", "revoke", "delete", "deleteAll"]
        for name in actions.map({ "inviteLinks." + $0 }) + ["ui.menu", "ui.confirm", "ui.toast", "ui.success"] {
            libraries.implementAction(name) { args, call in
                calls.actions.append((name, args))
                if name == "ui.confirm" && confirm { call.send(args[0].text, []) }
                if name == "inviteLinks.create" { call.send(args[0].text, ["https://t.me/+new"]) }
                if ["inviteLinks.edit", "inviteLinks.revoke", "inviteLinks.delete"].contains(name) { call.send(args[1].text, []) }
                if name == "inviteLinks.deleteAll" { call.send(args[0].text, []) }
            }
        }
        let document = try LoomCompiler.compile(String(contentsOf: source, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: source.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.invite_links"))
        let runtime = try LoomRuntime(document: Document(data: document.encoded()), environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func find(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        if let found = find(runtime.root) { return found }
        for list in runtime.lazyForEaches {
            for row in 0 ..< list.rowCount { _ = runtime.realize(list, row: row) }
        }
        return find(runtime.root)
    }

    private func descendants(of id: String, kind: NodeKind, in runtime: LoomRuntime) -> [Element] {
        guard let root = find(id, in: runtime) else { return [] }
        func collect(_ element: Element) -> [Element] {
            (element.kind == kind ? [element] : []) + element.children.flatMap(collect)
        }
        return collect(root)
    }

    private func timer(_ id: String, in runtime: LoomRuntime) throws -> (deadline: Double, timeout: Double, colors: Value, disc: CGFloat) {
        let timer = try XCTUnwrap(descendants(of: id, kind: .fireTimer, in: runtime).first, id)
        return (timer.style.value, timer.style.maxValue, timer.style.steps, timer.style.inset)
    }

    private func tap(_ id: String, in runtime: LoomRuntime, menu: Bool = false) throws {
        let row = try XCTUnwrap(find(id, in: runtime), id)
        runtime.perform(action: try XCTUnwrap(menu ? row.style.onMenu : row.style.onTap, id), on: row)
        drainActions(in: runtime)
    }

    private func choose(_ id: String, in runtime: LoomRuntime) {
        XCTAssertTrue(runtime.handle("linkAction", [.string(id)]))
        drainActions(in: runtime)
    }

    private func drainActions(in runtime: LoomRuntime) {
        let drained = expectation(description: "Capability replies are handled")
        DispatchQueue.main.async {
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 2)
        _ = runtime.flush()
    }

    func testPrimaryButtonsKeepTheLegacySizeAndGap() throws {
        let (runtime, _) = try screen(snapshot(primary: invite(primary, permanent: true)))
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 700, height: 800))
        let copy = try XCTUnwrap(find("primaryCopy", in: runtime))
        let share = try XCTUnwrap(find("primaryShare", in: runtime))
        XCTAssertEqual(copy.frame.height, 40)
        XCTAssertEqual(copy.frame.width, 281)
        XCTAssertEqual(share.frame.size, copy.frame.size)
        XCTAssertEqual(share.frame.minX - copy.frame.maxX, 10)
    }

    func testRowsDrawTheExpiryRingInTheStateColour() throws {
        let timed = "https://t.me/+timed", limited = "https://t.me/+limited", expired = "https://t.me/+expired", plain = "https://t.me/+plain"
        let (runtime, calls) = try screen(snapshot(active: .list([
            invite(timed, expires: 1_000, start: 400),
            invite(limited, expires: 1_000, start: 400, limit: 3),
            invite(expired, expires: 50, start: 10),
            invite(plain),
        ]), revoked: [invite(revoked, revoked: true, expires: 1_000, start: 400)]))
        for id in ["active:\(timed)", "revoked:\(revoked)"] {
            var node = find(id, in: runtime)?.parent
            while let current = node, current.kind != .list { node = current.parent }
            XCTAssertNotNil(node, id)
        }
        let blend: Value = .list(["green.darker", "avatarOrange", "red.darker"])
        let red: Value = .list(["red.darker"])
        let ringTimed = try timer("active:\(timed)", in: runtime)
        XCTAssertEqual(ringTimed.deadline, 1_000)
        XCTAssertEqual(ringTimed.timeout, 600)
        XCTAssertEqual(ringTimed.colors, blend)
        XCTAssertEqual(ringTimed.disc, 36)
        let ringLimited = try timer("active:\(limited)", in: runtime)
        XCTAssertEqual(ringLimited.deadline, 1_000)
        XCTAssertEqual(ringLimited.colors, red)
        let discExpired = try timer("active:\(expired)", in: runtime)
        XCTAssertEqual(discExpired.deadline, 0)
        XCTAssertEqual(discExpired.colors, red)
        let discPlain = try timer("active:\(plain)", in: runtime)
        XCTAssertEqual(discPlain.deadline, 0)
        XCTAssertEqual(discPlain.colors, .list(["accent.lighter"]))
        let discRevoked = try timer("revoked:\(revoked)", in: runtime)
        XCTAssertEqual(discRevoked.deadline, 0)
        XCTAssertEqual(discRevoked.colors, .list(["grayIcon.darker"]))
        XCTAssertNotNil(find("more:active:\(timed)", in: runtime))

        calls.setTime?(.int(1_001))
        let ended = try timer("active:\(timed)", in: runtime)
        XCTAssertEqual(ended.deadline, 0)
        XCTAssertEqual(ended.colors, red)
    }

    func testUsageAtFractionalSecondsAroundExpiry() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let catalog = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
        let strings = try XCTUnwrap(PropertyListSerialization.propertyList(from: catalog, format: nil) as? [String: String])
        let link = invite(active, expires: 0, start: -86400, limit: 7, joined: 2)
        let (runtime, calls) = try screen(snapshot(active: .list([link])), environment: DefaultEnvironment(strings: strings))
        for (now, status) in [
            (-86400.5, "2 joined • 5 remaining • expires in 24:00:00"),
            (-1.5, "2 joined • 5 remaining • expires in 00:00:01"),
            (0.75, "2 joined • 5 remaining • expires in 00:00:00"),
            (1.0, "2 joined • 5 remaining  • expired"),
        ] {
            calls.setTime?(.double(now))
            let row = try XCTUnwrap(find("active:\(active)", in: runtime))
            XCTAssertEqual(row.style.accessibilityValue, .string(status))
            XCTAssertTrue(descendants(of: row.style.id, kind: .text, in: runtime).contains { $0.style.text == status })
        }
    }

    func testPrimaryBoxHeightsAndTheJoinedStack() throws {
        func height(_ data: Value) throws -> CGFloat {
            let (runtime, _) = try screen(data)
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 600, height: 900))
            return try XCTUnwrap(find("primary", in: runtime)?.parent).frame.height
        }
        XCTAssertEqual(try height(snapshot(primary: invite(primary, permanent: true))), 158)
        let (placed, _) = try screen(snapshot(primary: invite(primary, permanent: true)))
        LayoutEngine(measurer: FixedMeasurer()).layout(placed.root, in: CGSize(width: 600, height: 900))
        let box = try XCTUnwrap(find("primary", in: placed))
        let copy = try XCTUnwrap(find("primaryCopy", in: placed))
        XCTAssertEqual(box.frame.minY, 12)
        XCTAssertEqual(box.frame.height, 40)
        XCTAssertEqual(copy.frame.minY + (copy.parent?.frame.minY ?? 0), 64)
        XCTAssertEqual(try height(snapshot(primary: invite(primary, permanent: true, expires: 50))), 106)
        XCTAssertEqual(try height(snapshot(primary: invite(primary, permanent: true, revoked: true))), 106)
        XCTAssertEqual(try height(snapshot(publicAddress: true)), 118)
        XCTAssertEqual(try height(snapshot()), 158)

        let (loading, loadingCalls) = try screen(snapshot())
        try tap("primary", in: loading)
        try tap("primaryCopy", in: loading)
        try tap("primaryShare", in: loading)
        try tap("primaryUsage", in: loading)
        XCTAssertEqual(loadingCalls.names, [])

        let (expiredRuntime, expiredCalls) = try screen(snapshot(primary: invite(primary, permanent: true, expires: 50)))
        try tap("primaryCopy", in: expiredRuntime)
        try tap("primaryShare", in: expiredRuntime)
        try tap("primary", in: expiredRuntime)
        XCTAssertEqual(expiredCalls.names, ["inviteLinks.copy", "ui.toast"])

        let people: [Value] = ["1", "2", "3"].enumerated().map { index, key in
            .record(["key": .string(key), "image": .string("peerContent:38:6:\(index > 0 ? 1 : 0):\(key)")])
        }
        let (runtime, _) = try screen(snapshot(primary: invite(primary, permanent: true), joined: people))
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 600, height: 900))
        let avatars = descendants(of: "primaryUsage", kind: .image, in: runtime)
        XCTAssertEqual(avatars.map(\.style.image), ["peerContent:38:6:0:1", "peerContent:38:6:1:2", "peerContent:38:6:1:3"])
        XCTAssertEqual(avatars.map(\.frame.size), Array(repeating: CGSize(width: 30, height: 30), count: 3))
        XCTAssertEqual(avatars[1].frame.minX - avatars[0].frame.minX, 24)
        XCTAssertEqual(avatars[2].frame.minX - avatars[1].frame.minX, 24)
        XCTAssertGreaterThan(avatars[0].style.zIndex, avatars[1].style.zIndex)
        XCTAssertGreaterThan(avatars[1].style.zIndex, avatars[2].style.zIndex)
        func shift(_ element: Element?) -> CGFloat {
            var current = element?.parent
            while let node = current, node.style.id != "primaryUsage" {
                if node.style.offsetX != 0 { return node.style.offsetX }
                current = node.parent
            }
            return 0
        }
        XCTAssertEqual(shift(avatars[0]), -57)
        runtime.set("width", .int(800))
        _ = runtime.flush()
        XCTAssertEqual(shift(descendants(of: "primaryUsage", kind: .image, in: runtime).first), 23)
        XCTAssertTrue(descendants(of: "primaryUsage", kind: .image, in: loading).isEmpty)
    }

    func testLoadingAndCreatingThenOpeningAnInvite() throws {
        let (runtime, calls) = try screen(snapshot(active: .null, more: true))
        XCTAssertNotNil(find("loading", in: runtime))
        XCTAssertNil(find("active:\(active)", in: runtime))
        XCTAssertTrue(runtime.handle("scrollEnd"))
        try tap("add_link", in: runtime)
        XCTAssertEqual(calls.names, ["inviteLinks.loadMore", "inviteLinks.create", "inviteLinks.copy", "ui.toast"])
        XCTAssertEqual(calls.arguments("inviteLinks.copy"), ["https://t.me/+new"])

        let loaded = snapshot(primary: invite(primary, permanent: true), active: .list([invite(active)]))
        calls.update?(loaded)
        XCTAssertNil(find("loading", in: runtime))
        try tap("active:\(active)", in: runtime)
        XCTAssertEqual(calls.arguments("inviteLinks.open"), [.string(active), .string("active:\(active)")])
        XCTAssertEqual(runtime.value(of: "data"), loaded)
    }

    func testPermanentCopyShareUsageAndMenu() throws {
        let (runtime, calls) = try screen(snapshot(primary: invite(primary, permanent: true)))
        try tap("primary", in: runtime)
        try tap("primaryCopy", in: runtime)
        try tap("primaryShare", in: runtime)
        try tap("primaryUsage", in: runtime)
        try tap("primaryMore", in: runtime)
        XCTAssertEqual(calls.menuIDs(), ["copy", "qr", "revoke"])
        choose("qr", in: runtime)
        XCTAssertEqual(calls.names, ["inviteLinks.copy", "ui.toast", "inviteLinks.copy", "ui.toast", "inviteLinks.share", "inviteLinks.open", "ui.menu", "inviteLinks.showQR"])
        XCTAssertEqual(calls.arguments("inviteLinks.share"), [.string(primary)])
        XCTAssertEqual(calls.arguments("inviteLinks.open"), [.string(primary), "primaryUsage"])
        XCTAssertEqual(calls.arguments("inviteLinks.showQR"), [.string(primary)])
        XCTAssertEqual(runtime.value(of: "menuURL"), Value.null)
    }

    func testPublicLinkCopiesTheFullURLFromBothEntryPoints() throws {
        let (runtime, calls) = try screen(snapshot(publicAddress: true))
        try tap("primary", in: runtime)
        XCTAssertTrue(calls.names.isEmpty)
        try tap("primaryCopy", in: runtime)
        try tap("primary", in: runtime, menu: true)
        XCTAssertEqual(calls.menuIDs(), ["copy"])
        choose("copy", in: runtime)
        try tap("primaryShare", in: runtime)
        let copies = calls.actions.filter { $0.name == "inviteLinks.copy" }.map(\.args)
        XCTAssertEqual(copies, [[.string(address)], [.string(address)]])
        XCTAssertEqual(calls.arguments("inviteLinks.share"), [.string(address)])
    }

    func testActiveMenuTracksExpiryAndConfirmsRevocation() throws {
        let (runtime, calls) = try screen(snapshot(active: .list([invite(active, expires: 130)])))
        try tap("more:active:\(active)", in: runtime)
        XCTAssertEqual(calls.menuIDs(), ["copy", "share", "qr", "edit", "revoke"])
        choose("edit", in: runtime)
        XCTAssertEqual(calls.arguments("inviteLinks.edit"), [.string(active), "saved"])

        calls.setTime?(.int(131))
        try tap("active:\(active)", in: runtime, menu: true)
        XCTAssertEqual(calls.menuIDs(), ["copy", "edit", "revoke"])
        choose("revoke", in: runtime)
        XCTAssertEqual(Array(calls.names.suffix(3)), ["ui.confirm", "inviteLinks.revoke", "ui.success"])
        XCTAssertEqual(calls.arguments("inviteLinks.revoke"), [.string(active), "saved"])
        XCTAssertEqual(runtime.value(of: "revokeURL"), Value.null)
    }

    func testRevokedListUsesTheDeleteMenuAndConfirmsBulkDeletion() throws {
        let data = snapshot(revoked: [invite(revoked, revoked: true)], isAdmin: true)
        let (runtime, calls) = try screen(data)
        XCTAssertNil(find("add_link", in: runtime))
        try tap("more:revoked:\(revoked)", in: runtime)
        XCTAssertEqual(calls.menuIDs(), ["delete"])
        choose("delete", in: runtime)
        try tap("delete_all", in: runtime)
        XCTAssertEqual(calls.arguments("inviteLinks.delete"), [.string(revoked), "saved"])
        XCTAssertEqual(Array(calls.names.suffix(3)), ["ui.confirm", "inviteLinks.deleteAll", "ui.success"])
        calls.update?(snapshot(isAdmin: true))
        XCTAssertNil(find("delete_all", in: runtime))

        let (cancelledRuntime, cancelledCalls) = try screen(data, confirm: false)
        try tap("delete_all", in: cancelledRuntime)
        XCTAssertEqual(cancelledCalls.names.filter { $0 != "inviteLinks.navigationLabel" }, ["ui.confirm"])
    }

    func testCreatorPushAndBotAdminMenuRestrictions() throws {
        let creator: Value = .record(["id": "17", "title": "Alice", "avatar": "peer:17", "count": .int(6)])
        let (runtime, calls) = try screen(snapshot(creators: [creator]))
        try tap("creator:17", in: runtime)
        XCTAssertEqual(calls.arguments("inviteLinks.openAdmin"), ["17"])

        let (adminRuntime, adminCalls) = try screen(snapshot(primary: invite(primary, permanent: true), isAdmin: true, bot: true))
        try tap("primaryMore", in: adminRuntime)
        XCTAssertEqual(adminCalls.menuIDs(), ["copy", "qr"])
        XCTAssertEqual(adminCalls.arguments("inviteLinks.navigationLabel")?.first, "Alice")
        XCTAssertNil(find("add_link", in: adminRuntime))
    }
}
