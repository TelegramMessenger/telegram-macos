// Legacy behaviour (ChannelVisibilityController, EmptyComposeController), each asserted below:
// 1. The type header and the Public/Private rows: checked from the edited choice, else from whether the chat has a username; picking one records select_public/select_private and swaps the info footer (type rows).
// 2. Public without a username: nil revoke list shows "Checking..."; a full list shows the premium limit card (free accounts) or the red limit error, then the chats to revoke (limit).
// 3. Removing a listed chat asks ChannelVisibility.Confirm.Revoke and then calls revokePeer(peerId); success hides the list and shows the username field (limit).
// 4. The username field starts with the current username; editing runs the check with the edited name; non-checking statuses show their text, and the [fragment] link opens fragment(name) (username).
// 5. Collectible usernames list: a non-editable username asks to show/hide it (channel or group strings) and then calls setActive and flips the row; the editable one does nothing (usernames).
// 6. Only the leading run of active usernames reorders, and a drop saves every name in the new order (usernames).
// 7. Manage Links shows for a public chat with a username and for a private chat (with the empty description for channels) and calls manageLinks (private link).
// 8. Private: the permanent link copies (with the Copied toast), shares, opens its menu (Copy, Revoke) whose Revoke confirms and calls revokeLink, and its usage opens the link details with open_link; a just-created chat shows only the link field (private link).
// 9. Supergroups that are public or a discussion group show who can send messages (discussion only) and Approve New Members; Everyone also turns approval off; toggling approval records the step unless Everyone was chosen (write).
// 10. Restrict Saving Content shows the inverse of the forwarding flag, records toggle_restrict_forwarding and swaps the channel/group footer (forwarding).
// 11. Done is enabled unless Public is chosen and the name is not available (or nothing was typed while the revoke list is loaded) (done).
// 12. Done records save and calls save(event, selected, edited name or nil, forwarding, joinToSend, approve) (done).
// 13. Title Done button, doneState, analytics peer_info.visibility (meta).
import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChannelVisibilityFlowTests: XCTestCase {
    private final class Stub {
        var update: ((Value) -> Void)?
        var checked: [Value] = []
        var check: ((Value) -> Void)?
        var calls: [String: [[Value]]] = [:]

        func record(_ name: String, _ args: [Value]) {
            calls[name, default: []].append(args)
        }
    }

    private let editable: Value = ["id": "lab_channel", "username": "lab_channel", "active": true, "editable": true]
    private let collectible: Value = ["id": "lab_collectible", "username": "lab_collectible", "active": true, "editable": false]
    private let hidden: Value = ["id": "lab_hidden", "username": "lab_hidden", "active": false, "editable": false]

    private func data(kind: String = "channel", isGroup: Bool = false, broadcast: Bool = true, supergroup: Bool = false, addressName: Value = "lab_channel", isNew: Bool = false, link: Value = .null, revoke: Value = .list([]), limitShow: Bool = true, usernames: [Value] = [], discussion: Bool = false, joinToSend: Bool = false, requestToJoin: Bool = false, copyProtected: Bool = false) -> Value {
        .record([
            "ready": true, "kind": .string(kind), "isGroup": .bool(isGroup), "broadcast": .bool(broadcast), "supergroup": .bool(supergroup),
            "addressName": addressName, "prefix": "https://t.me/", "isNew": .bool(isNew), "link": link, "joined": .list([]), "canOpenLink": true,
            "revoke": revoke, "limit": ["show": .bool(limitShow), "free": "10", "premium": "20", "ratio": 0.5],
            "usernames": .list(usernames), "discussion": .bool(discussion), "joinToSend": .bool(joinToSend),
            "requestToJoin": .bool(requestToJoin), "copyProtected": .bool(copyProtected),
        ])
    }

    private func screen(_ stub: Stub, data: Value? = nil, strings: [String: String] = [:]) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = root.appendingPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/channel.visibility.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("channelVisibility.state") { _, _, update in
            stub.update = update
            if let data { update(data) }
            return { stub.update = nil }
        }
        libraries.implementSource("channelVisibility.check") { args, _, update in
            stub.checked.append(args.first ?? .null)
            stub.check = update
            update(.null)
            return {}
        }
        for name in ["step", "copy", "share", "revokeLink", "manageLinks", "openLink", "revokePeer", "setActive", "reorder", "fragment", "premium", "save"] {
            libraries.implementAction("channelVisibility.\(name)") { args, _ in stub.record(name, args) }
        }
        for name in ["confirm", "toast", "menu"] {
            libraries.implementAction("ui.\(name)") { args, _ in stub.record("ui.\(name)", args) }
        }
        let compiled = try LoomCompiler.compile(String(contentsOf: source, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        XCTAssertEqual(document.meta["done"], .string("Navigation.Done"))
        XCTAssertEqual(document.meta["doneState"], .string("bar"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.visibility"))
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ element: Element) -> [Element] {
        [element] + element.children.flatMap(elements)
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime.root).map { $0.style.id }.filter { !$0.isEmpty }
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime.root).map { $0.style.text }.filter { !$0.isEmpty }
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(elements(runtime.root).first { $0.style.id == id && $0.style.onTap != nil }, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func steps(_ stub: Stub) -> [Value] {
        (stub.calls["step"] ?? []).map { $0[0] }
    }

    private func field(_ value: Value?, _ key: String) -> Value? {
        if case let .record(record)? = value { return record[key] }
        return nil
    }

    private func item(_ value: Value?, _ index: Int) -> Value? {
        if case let .list(list)? = value, index < list.count { return list[index] }
        return nil
    }

    private func enabled(_ runtime: LoomRuntime) -> Bool {
        field(runtime.value(of: "bar"), "enabled")?.isTruthy ?? false
    }

    func testTypeRowsFollowUsernameAndSelection() throws {
        let stub = Stub()
        let runtime = try screen(stub, data: data())
        XCTAssertTrue(texts(runtime).contains("Channel.TypeHeaderChannel"))
        XCTAssertTrue(texts(runtime).contains("Channel.PublicAboutChannel"))
        XCTAssertTrue(ids(runtime).contains("username"))
        XCTAssertEqual(runtime.value(of: "username"), "lab_channel")
        try tap("private", in: runtime)
        XCTAssertEqual(runtime.value(of: "selected"), "private")
        XCTAssertTrue(texts(runtime).contains("Channel.PrivateAboutChannel"))
        XCTAssertTrue(texts(runtime).contains("ChannelVisibiltiy.PermanentLink"))
        try tap("public", in: runtime)
        XCTAssertEqual(steps(stub), ["select_private", "select_public"])

        let group = Stub()
        let groupRuntime = try screen(group, data: data(kind: "group", isGroup: true, broadcast: false, addressName: .null))
        XCTAssertTrue(texts(groupRuntime).contains("Channel.TypeHeaderGroup"))
        XCTAssertTrue(texts(groupRuntime).contains("Channel.PrivateAboutGroup"))
        XCTAssertTrue(texts(groupRuntime).contains("ChannelVisibility.Forwarding.GroupInfo1"))
        XCTAssertFalse(texts(groupRuntime).contains("ManageLinks.EmptyDesc"))
    }

    func testLimitListRevokesAChatAfterConfirmation() throws {
        let stub = Stub()
        let peer: Value = ["id": "42", "avatar": "peer:42", "title": "Old", "status": "t.me/old"]
        let runtime = try screen(stub, data: data(addressName: .null, revoke: .null))
        runtime.set("selected", "public")
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime).contains("ChannelVisibility.Checking"))

        try XCTUnwrap(stub.update)(data(addressName: .null, revoke: .list([peer])))
        _ = runtime.flush()
        XCTAssertTrue(ids(runtime).contains("increaseLimit"))
        XCTAssertTrue(ids(runtime).contains("42"))
        XCTAssertFalse(ids(runtime).contains("username"))
        XCTAssertFalse(enabled(runtime))
        try tap("increaseLimit", in: runtime)
        XCTAssertEqual(stub.calls["premium"]?.count, 1)

        try XCTUnwrap(stub.update)(data(addressName: .null, revoke: .list([peer]), limitShow: false))
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime).contains("Channel.PublicNamesLimitError"))

        XCTAssertTrue(runtime.handle("remove", ["42"]))
        XCTAssertEqual(stub.calls["ui.confirm"]?.last, ["revokePeerConfirmed", .null, "ChannelVisibility.Confirm.Revoke"])
        XCTAssertTrue(runtime.handle("revokePeerConfirmed"))
        XCTAssertEqual(stub.calls["revokePeer"]?.last, ["revokePeerFinished", "42"])
        XCTAssertTrue(runtime.handle("revokePeerFinished", [true]))
        _ = runtime.flush()
        XCTAssertFalse(ids(runtime).contains("42"))
        XCTAssertTrue(ids(runtime).contains("username"))
    }

    func testUsernameCheckStatusAndFragment() throws {
        let stub = Stub()
        let runtime = try screen(stub, data: data(), strings: [
            "Channel.Username.UsernamePurchaseAvailable": "[Purchase on Fragment](fragment)",
        ])
        XCTAssertEqual(stub.checked.last, .null)
        XCTAssertTrue(enabled(runtime))
        try tap("public", in: runtime)
        XCTAssertFalse(enabled(runtime))

        XCTAssertTrue(runtime.handle("typed", ["new_name"]))
        runtime.set("username", "new_name")
        _ = runtime.flush()
        XCTAssertEqual(stub.checked.last, "new_name")
        try XCTUnwrap(stub.check)(["name": "new_name", "status": "checking", "format": "", "color": "text"])
        _ = runtime.flush()
        XCTAssertFalse(ids(runtime).contains("status"))
        XCTAssertFalse(enabled(runtime))
        try XCTUnwrap(stub.check)(["name": "new_name", "status": "purchaseAvailable", "format": "", "color": "secondary"])
        _ = runtime.flush()
        let message = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "status" })
        XCTAssertEqual(message.style.text, "[Purchase on Fragment](fragment)")
        XCTAssertFalse(enabled(runtime))
        runtime.perform(action: try XCTUnwrap(message.style.onLink), on: message, arguments: ["fragment"])
        XCTAssertEqual(stub.calls["fragment"]?.last, ["new_name"])
        try XCTUnwrap(stub.check)(["name": "new_name", "status": "available", "format": "", "color": "accent"])
        _ = runtime.flush()
        XCTAssertTrue(enabled(runtime))
    }

    func testRenderedUsernameValidationMessages() throws {
        let stub = Stub()
        let runtime = try screen(stub, data: data(), strings: englishScreenStrings())
        let check = try XCTUnwrap(stub.check)
        let cases = [
            ("checking", "new_name", "", ""),
            ("available", "new_name", "", "new_name is available"),
            ("available", "another_name", "", "another_name is available"),
            ("purchaseAvailable", "purchasable", "", "This link is already taken."),
            ("taken", "taken_name", "", "This username is already taken."),
            ("invalid", "invalid", "", "This username is invalid."),
            ("invalid", "_first", "underscoreStart", "A username can't start with an underscore."),
            ("invalid", "last_", "underscoreEnd", "A username can't end with an underscore."),
            ("invalid", "1first", "digitStart", "Usernames can't start with a number."),
            ("invalid", "bad.name", "invalidCharacters", "This username is invalid."),
            ("invalid", "tiny", "tooShort", "Usernames must have at least 5 characters."),
        ]
        for (status, name, format, expected) in cases {
            check(["status": .string(status), "name": .string(name), "format": .string(format)])
            _ = runtime.flush()
            let messages = elements(runtime.root).filter { $0.style.id == "status" }.map { $0.style.text }
            XCTAssertEqual(messages, expected.isEmpty ? [] : [expected], name)
        }
    }

    func testCollectibleUsernamesToggleAndReorder() throws {
        let stub = Stub()
        let runtime = try screen(stub, data: data(usernames: [editable, collectible, hidden]))
        XCTAssertTrue(texts(runtime).contains("Channel.Username.List.Info.Channel"))
        try tap("username_lab_channel", in: runtime)
        XCTAssertNil(stub.calls["ui.confirm"])
        try tap("username_lab_hidden", in: runtime)
        XCTAssertEqual(stub.calls["ui.confirm"]?.last, ["toggleUsernameConfirmed", "Channel.Username.Activate.Title.Channel", "Channel.Username.Activate.Info.Channel", "Channel.Username.Activate.Ok.Channel"])
        XCTAssertTrue(runtime.handle("toggleUsernameConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(stub.calls["setActive"]?.last, ["lab_hidden", true])
        XCTAssertEqual(field(item(runtime.value(of: "items"), 2), "active"), true)

        try tap("username_lab_collectible", in: runtime)
        XCTAssertEqual(stub.calls["ui.confirm"]?.last?[1], "Channel.Username.Deactivate.Title.Channel")

        XCTAssertTrue(runtime.handle("reordered", [0, 1]))
        _ = runtime.flush()
        XCTAssertEqual(stub.calls["reorder"]?.last, [["lab_collectible", "lab_channel", "lab_hidden"]])
        XCTAssertTrue(runtime.handle("reordered", [0, 5]))
        XCTAssertEqual(stub.calls["reorder"]?.count, 1)

        try tap("manageLinks", in: runtime)
        XCTAssertEqual(stub.calls["manageLinks"]?.count, 1)
    }

    func testPermanentLinkActions() throws {
        let stub = Stub()
        let link: Value = ["url": "https://t.me/+abc", "label": "t.me/+abc", "joined": 3]
        let runtime = try screen(stub, data: data(addressName: .null, link: link))
        XCTAssertTrue(texts(runtime).contains("ManageLinks.EmptyDesc"))
        try tap("linkCopy", in: runtime)
        XCTAssertEqual(stub.calls["copy"]?.last, ["https://t.me/+abc"])
        XCTAssertEqual(stub.calls["ui.toast"]?.last, ["Share.Link.Copied"])
        try tap("linkShare", in: runtime)
        XCTAssertEqual(stub.calls["share"]?.last, ["https://t.me/+abc"])
        try tap("linkMore", in: runtime)
        XCTAssertEqual(stub.calls["ui.menu"]?.last?[0], "linkAction")
        XCTAssertTrue(runtime.handle("linkAction", ["revoke"]))
        XCTAssertEqual(stub.calls["ui.confirm"]?.last, ["revokeLinkConfirmed", "Channel.RevokeLink.Confirm.Header", "Channel.RevokeLink.Confirm.Text", "Channel.RevokeLink.Confirm.OK", false, "Modal.Cancel"])
        XCTAssertTrue(runtime.handle("revokeLinkConfirmed"))
        XCTAssertEqual(stub.calls["revokeLink"]?.count, 1)
        XCTAssertTrue(runtime.handle("linkAction", ["copy"]))
        XCTAssertEqual(stub.calls["copy"]?.count, 2)
        try tap("linkUsage", in: runtime)
        XCTAssertEqual(stub.calls["openLink"]?.last, ["linkUsage"])
        XCTAssertEqual(steps(stub), ["open_link"])
        try tap("manageLinks", in: runtime)
        XCTAssertEqual(stub.calls["manageLinks"]?.count, 1)

        let created = Stub()
        let createdRuntime = try screen(created, data: data(addressName: .null, isNew: true, link: link))
        XCTAssertTrue(ids(createdRuntime).contains("link"))
        XCTAssertFalse(ids(createdRuntime).contains("linkCopy"))
    }

    func testWhoCanSendAndApproval() throws {
        let stub = Stub()
        let runtime = try screen(stub, data: data(isGroup: true, broadcast: false, supergroup: true, addressName: .null, discussion: true, joinToSend: true, requestToJoin: true))
        XCTAssertTrue(texts(runtime).contains("ChannelVisibility.Messages.Who"))
        XCTAssertTrue(ids(runtime).contains("approve"))
        try tap("approve", in: runtime)
        XCTAssertEqual(runtime.value(of: "approve"), false)
        try tap("everyone", in: runtime)
        XCTAssertEqual(runtime.value(of: "joinToSend"), "everyone")
        XCTAssertEqual(runtime.value(of: "approve"), false)
        XCTAssertFalse(ids(runtime).contains("approve"))
        try tap("members", in: runtime)
        try tap("approve", in: runtime)
        XCTAssertEqual(runtime.value(of: "approve"), true)
        XCTAssertEqual(steps(stub), ["toggle_approve_members", "set_write_everyone", "set_write_members", "toggle_approve_members"])

        let plain = Stub()
        let plainRuntime = try screen(plain, data: data(isGroup: true, broadcast: false, supergroup: true, addressName: .null))
        XCTAssertFalse(ids(plainRuntime).contains("approve"))
        try tap("public", in: plainRuntime)
        XCTAssertTrue(ids(plainRuntime).contains("approve"))
        XCTAssertFalse(texts(plainRuntime).contains("ChannelVisibility.Messages.Who"))
    }

    func testForwardingAndSave() throws {
        let stub = Stub()
        let runtime = try screen(stub, data: data())
        XCTAssertTrue(texts(runtime).contains("ChannelVisibility.Forwarding.ChannelInfo1"))
        try tap("forwarding", in: runtime)
        XCTAssertEqual(runtime.value(of: "forwarding"), false)
        XCTAssertTrue(texts(runtime).contains("ChannelVisibility.Forwarding.ChannelInfo1.Restrict"))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(steps(stub), ["toggle_restrict_forwarding", "save"])
        XCTAssertEqual(stub.calls["save"]?.last, ["saveFailed", .null, .null, false, .null, .null])

        try tap("private", in: runtime)
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(stub.calls["save"]?.last, ["saveFailed", "private", .null, false, .null, .null])

        try tap("public", in: runtime)
        XCTAssertFalse(enabled(runtime))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(stub.calls["save"]?.count, 2)

        let loading = Stub()
        let loadingRuntime = try screen(loading)
        XCTAssertTrue(loadingRuntime.handle("done"))
        XCTAssertNil(loading.calls["save"])
    }
}
