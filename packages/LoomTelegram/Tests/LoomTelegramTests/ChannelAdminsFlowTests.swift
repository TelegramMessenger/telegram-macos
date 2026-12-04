import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (ChannelAdminsViewController):
// - title "Admins"; nothing but the background until the chat is known
// - supergroups and channels start with Recent Actions (opens the event log); large forum groups add the Aggressive Anti-Spam switch with its footer
// - header GROUP ADMINS or CHANNEL ADMINS; Add Admin (accent, arrow) with the description footer only when the account may add admins
// - one row per admin with Owner, "promoted by X" or Admin; tapping opens the admin rights editor
// - the Edit bar button shows only for the chat's owner; Edit/Done toggles delete buttons, which are enabled only for admins the account may dismiss; taps don't open admins while editing
// - channels the account may edit get Sign Messages, then Show Authors' Profile while signing, with the matching footer; the switches are saved when the screen closes
final class ChannelAdminsFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ChannelAdminUI/Sources/ChannelAdminUI/Loom/channel.admins.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { $0.kind == .text }.map { $0.style.text }.filter { !$0.isEmpty }
    }

    private func admin(_ id: String, _ title: String, isOwner: Bool = false, promotedBy: String? = nil, editable: Bool) -> Value {
        .record(["id": .string(id), "avatar": .string("peer:" + id), "title": .string(title), "isOwner": .bool(isOwner), "promotedBy": promotedBy.map(Value.string) ?? .null, "editable": .bool(editable)])
    }

    private func state(group: Bool = true, events: Bool = true, antispam: Bool = false, canAdd: Bool = true, creator: Bool = true, canSign: Bool = false, sign: Bool = false, show: Bool = false, editing: Bool = false) -> Value {
        .record([
            "ready": .bool(true), "group": .bool(group), "events": .bool(events), "antispam": .bool(antispam), "antispamOn": .bool(false),
            "canAdd": .bool(canAdd), "canSign": .bool(canSign), "sign": .bool(sign), "show": .bool(show), "editing": .bool(editing),
            "title": .string(editing ? "Navigation.Done" : "Navigation.Edit"), "enabled": .bool(true), "hidden": .bool(!creator),
            "admins": .list([
                admin("1", "Alice", isOwner: true, editable: false),
                admin("2", "Bob", promotedBy: "Alice", editable: true),
                admin("3", "Cara", editable: false),
                admin("4", "Dee", promotedBy: "", editable: false),
            ]),
        ])
    }

    private func make(_ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("channelAdmins.state") { _, _, update in
            push = update
            return {}
        }
        for name in ["toggleEditing", "setSignatures", "toggleAntispam", "eventLog", "add", "open", "remove"] {
            libraries.implementAction("channelAdmins." + name) { args, _ in calls(([name] + args.map(\.text)).joined(separator: ":")) }
        }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "channelAdmins needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Telegram.ChannelAdminsViewController")
        XCTAssertEqual(doc.meta["done"]?.asString, "Navigation.Edit")
        XCTAssertEqual(doc.meta["doneState"]?.asString, "data")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "peer_info.admins")
        let environment = DefaultEnvironment(strings: [
            "ChannelAdmins.RecentActions": "Recent Actions",
            "ChannelAdmins.AggressiveAntiSpam": "Aggressive Anti-Spam",
            "ChannelAdmins.AggressiveAntiSpam.Info": "Anti-spam info",
            "Admins.Owner": "Owner",
            "Admins.Admin": "Admin",
            "Channel.Admins.PromotedBy": "promoted by %@",
            "Admins.GroupAdmins": "GROUP ADMINS",
            "Admins.ChannelAdmins": "CHANNEL ADMINS",
            "Admins.AddAdmin": "Add Admin",
            "Admins.GroupDescription": "Group description",
            "Admins.ChannelDescription": "Channel description",
            "PeerInfo.SignMessages": "Sign Messages",
            "PeerInfo.ShowAuthorProfiles": "Show Authors' Profile",
            "PeerInfo.SignMessages.Desc": "Sign desc",
            "PeerInfo.SignMessagesAndShowAuthor.Desc": "Sign and show desc",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { push?($0); _ = runtime.flush() })
    }

    private func field(_ runtime: LoomRuntime, _ key: String) -> Value? {
        guard case let .record(data)? = runtime.value(of: "data") else { return nil }
        return data[key]
    }

    private func handle(_ runtime: LoomRuntime, _ name: String, _ args: [Value] = []) {
        _ = runtime.handle(name, args)
        _ = runtime.flush()
    }

    func testEmptyUntilTheChatIsKnown() throws {
        let (runtime, push) = try make { _ in }
        XCTAssertFalse(texts(runtime).contains("Recent Actions"))
        push(state())
        XCTAssertEqual(Array(texts(runtime).prefix(6)), ["Recent Actions", "GROUP ADMINS", "Add Admin", "Group description", "Alice", "Owner"])
        XCTAssertEqual(Array(texts(runtime).suffix(6)), ["Bob", "promoted by Alice", "Cara", "Admin", "Dee", "promoted by "])
    }

    func testBasicGroupWithoutAddRights() throws {
        let (runtime, push) = try make { _ in }
        push(state(events: false, canAdd: false, creator: false))
        XCTAssertEqual(Array(texts(runtime).prefix(2)), ["GROUP ADMINS", "Alice"])
        XCTAssertFalse(texts(runtime).contains("Add Admin"))
        XCTAssertEqual(field(runtime, "hidden"), .bool(true))
    }

    func testAntispamSwitch() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state(antispam: true))
        XCTAssertTrue(texts(runtime).contains("Aggressive Anti-Spam"))
        XCTAssertTrue(texts(runtime).contains("Anti-spam info"))
        handle(runtime, "toggle", [.string("antispam")])
        XCTAssertEqual(calls, ["toggleAntispam:true"])
    }

    func testRowsOpenTheirTargets() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state())
        handle(runtime, "open", [.string("events")])
        handle(runtime, "open", [.string("add")])
        handle(runtime, "open", [.string("2")])
        XCTAssertEqual(calls, ["eventLog", "add", "open:2"])
    }

    func testEditingTogglesDeleteAndBlocksOpening() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state())
        handle(runtime, "done")
        XCTAssertEqual(calls, ["toggleEditing"])
        push(state(editing: true))
        XCTAssertEqual(field(runtime, "title"), .string("Navigation.Done"))
        handle(runtime, "open", [.string("1")])
        handle(runtime, "remove", [.string("2")])
        XCTAssertEqual(calls, ["toggleEditing", "remove:2"])
    }

    func testChannelSignatures() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state(group: false, canSign: true))
        XCTAssertTrue(texts(runtime).contains("CHANNEL ADMINS"))
        XCTAssertTrue(texts(runtime).contains("Channel description"))
        XCTAssertTrue(texts(runtime).contains("Sign desc"))
        XCTAssertFalse(texts(runtime).contains("Show Authors' Profile"))
        handle(runtime, "toggle", [.string("sign")])
        push(state(group: false, canSign: true, sign: true))
        XCTAssertTrue(texts(runtime).contains("Show Authors' Profile"))
        XCTAssertTrue(texts(runtime).contains("Sign and show desc"))
        handle(runtime, "toggle", [.string("show")])
        XCTAssertEqual(calls, ["setSignatures:true:false", "setSignatures:true:true"])
    }
}
