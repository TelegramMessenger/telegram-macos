// Legacy behaviour (SelectivePrivacySettingsController, TableViewController), each asserted below or kept in SelectivePrivacyLoomLibrary:
// 1. The title is the setting's name and analytics the setting's screen (host); app trust; the flow rule is set per kind (library).
// 2. Everybody / My Contacts / Nobody select the rule and record the select_* analytics step; Voice Messages without Premium shows the Premium error with Learn More instead, draws the lock and hides the exceptions.
// 3. Gifts with every gift type except channels disallowed disables the rule rows and the exception rows.
// 4. The exception rows follow the rule: everybody shows Never, contacts Never and Always, nobody Always; their value is the count text; a tap opens that list (library: the picked chats leave the opposite list, categories set Premium and Mini Apps).
// 5. Phone Number with Nobody hides the help text and shows Who Can Find Me By My Number (everybody unless discovery is false).
// 6. Calls show the peer-to-peer rule with its own exception rows.
// 7. Profile Photo with contacts, nobody or never exceptions shows Set/Update Public Photo (a menu: Photo or Video, Sticker or Emoji; a loading row while uploading) and Remove Public Photo after a confirmation.
// 8. Last Seen shows Hide Read Time, and Subscribe to Telegram Premium (Premium page, lastSeen, features) without Premium.
// 9. Gifts show Show Gift Icon and the accepted gift type switches; without Premium they are locked and open the Premium page (settings).
// 10. Birthday without a birthday shows the Add my birthday link, which opens the birthday picker; the Voice Messages help link opens Premium (lastSeen, features).
// 11. Leaving the screen saves once with the rule, peer-to-peer rule, discovery, read time, gifts and gift icon (library: sends only what changed and reports it).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SelectivePrivacySettingsFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.privacy.selective.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func texts(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let row = elements(runtime, { $0.style.id == id }).first else { return [] }
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(row)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        if let action = row.style.onTap {
            runtime.perform(action: action, on: row)
        } else {
            XCTAssertTrue(runtime.handle("open", [.string(id)]), id)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    private final class Harness {
        var calls: [String] = []
        var saved: [Value] = []
        var menuReply: String?
        var confirm = false
        var push: ((Value) -> Void)?
        var data: [String: Value]
        let libraries = LoomTelegramLibraries.registry()

        init(kind: String, premium: Bool = true, setting: String = "everybody", p2p: Value = .null, discovery: Value = .null, hideReadTime: Value = .null, gifts: [String: Bool] = [:], hasBirthday: Bool = true, photo: Bool = false, uploading: Bool = false, disablePeerCount: Int = 0) {
            let giftFlags = ["unlimited", "limited", "unique", "premium", "channel"].reduce(into: [String: Value]()) { $0[$1] = .bool(gifts[$1] ?? false) }
            data = [
                "kind": .string(kind),
                "premium": .bool(premium),
                "counts": .record(["disable": .int(0), "enable": .int(2), "p2pDisable": .int(1), "p2pEnable": .int(0)]),
                "enableForPremium": .bool(false),
                "enableForBots": .bool(false),
                "disablePeerCount": .int(disablePeerCount),
                "hasBirthday": .bool(hasBirthday),
                "hasFallbackPhoto": .bool(photo),
                "fallbackAvatar": photo ? .string("peer:42") : .null,
                "uploading": .bool(uploading),
                "initial": .record(["setting": .string(setting), "p2p": p2p, "discovery": discovery, "hideReadTime": hideReadTime, "gifts": .record(giftFlags), "showGiftButton": .bool(false)]),
            ]
            libraries.implementSource("selectivePrivacy.state") { [unowned self] _, _, update in
                self.push = update
                update(.record(self.data))
                return {}
            }
            for name in ["select", "exceptions", "photo", "removePhoto", "birthday"] {
                libraries.implementAction("selectivePrivacy." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("selectivePrivacy.save") { [unowned self] args, _ in
                self.saved.append(args[0])
            }
            libraries.implementAction("navigate.premium") { [unowned self] args, _ in
                self.calls.append((["premium"] + args.map { $0.text }).joined(separator: " "))
            }
            libraries.implementAction("ui.alert") { [unowned self] args, call in
                self.calls.append("alert " + args[0].text + " " + args[1].text)
                if args.count > 2 { call.send(args[2].text, []) }
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                let items = (args[1].asList ?? []).map { item -> String in
                    guard case let .record(r) = item else { return "" }
                    return (r["id"]?.text ?? "") + ":" + (r["title"]?.text ?? "") + ":" + (r["icon"]?.text ?? "")
                }
                self.calls.append("menu " + items.joined(separator: ","))
                if let reply = self.menuReply { call.send(args[0].text, [.string(reply)]) }
            }
            libraries.implementAction("ui.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + args[2].text)
                if self.confirm { call.send(args[0].text, []) }
            }
        }
    }

    private func runtime(_ h: Harness, environment: LoomEnvironment? = nil) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: [:], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func saved(_ h: Harness, _ key: String) -> Value? {
        guard case let .record(r)? = h.saved.last else { return nil }
        return r[key]
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        XCTAssertEqual(doc.meta["commandBackKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
    }

    func testRuleSelectsAndExceptionsFollowIt() throws {
        let h = Harness(kind: "presence", premium: false, hideReadTime: .bool(false))
        let runtime = try runtime(h, environment: EnglishFlowEnvironment())
        XCTAssertEqual(ids(runtime), ["setting", "info", "disable", "hideReadTime", "premium"])
        XCTAssertEqual(texts(runtime, "disable"), ["Never Share With", "Add Users"])
        h.menuReply = "contacts"
        try tap(runtime, "setting")
        XCTAssertEqual(ids(runtime), ["setting", "info", "disable", "enable", "hideReadTime", "premium"])
        XCTAssertEqual(texts(runtime, "enable"), ["Always Share With…", "2 users"])
        h.menuReply = "nobody"
        try tap(runtime, "setting")
        XCTAssertEqual(ids(runtime), ["setting", "info", "enable", "hideReadTime", "premium"])
        h.menuReply = nil
        try tap(runtime, "enable")
        try tap(runtime, "hideReadTime")
        try tap(runtime, "premium")
        XCTAssertEqual(h.calls.filter { !$0.hasPrefix("menu ") }, ["select contacts", "select nobody", "exceptions enable", "premium lastSeen true"])
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertEqual(h.saved.count, 1)
        XCTAssertEqual(saved(h, "setting"), .string("nobody"))
        XCTAssertEqual(saved(h, "hideReadTime"), .bool(true))
        XCTAssertEqual(saved(h, "p2p"), .null)
    }

    func testExceptionUpdatesPreserveTheEditedRule() throws {
        let h = Harness(kind: "groupInvitations")
        let runtime = try runtime(h, environment: EnglishFlowEnvironment())
        try tap(runtime, "nobody")
        h.data["enableForPremium"] = .bool(true)
        h.push?(.record(h.data))
        XCTAssertEqual(texts(runtime, "enable"), ["Always Allow", "2 users, Premium"])
        XCTAssertEqual(runtime.value(of: "setting"), .string("nobody"))
        XCTAssertFalse(ids(runtime).contains("disable"))
    }

    func testVoiceMessagesWithoutPremiumIsLocked() throws {
        let h = Harness(kind: "voiceMessages", premium: false)
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["setting", "info"])
        h.menuReply = "contacts"
        try tap(runtime, "setting")
        XCTAssertTrue(runtime.handle("link", [.string("")]))
        XCTAssertEqual(h.calls, [
            "menu everybody:PrivacySettingsController.Everbody:,contacts:PrivacySettingsController.MyContacts:menu_lock,nobody:PrivacySettingsController.Nobody:menu_lock",
            "alert PrivacySettings.Voice.PremiumError Alert.LearnMore",
            "premium settings false",
            "premium lastSeen true",
        ])
        XCTAssertEqual(runtime.value(of: "setting"), .string("everybody"))
    }

    func testPhoneNumberDiscovery() throws {
        let h = Harness(kind: "phoneNumber", setting: "nobody", discovery: .bool(true))
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["setting", "discovery", "enable"])
        h.menuReply = "discovery.contacts"
        try tap(runtime, "discovery")
        h.menuReply = "everybody"
        try tap(runtime, "setting")
        XCTAssertEqual(ids(runtime), ["setting", "info", "disable"])
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertEqual(saved(h, "discovery"), .bool(false))
        XCTAssertEqual(saved(h, "setting"), .string("everybody"))
    }

    func testCallsPeerToPeer() throws {
        let h = Harness(kind: "voiceCalls", p2p: .string("contacts"))
        let runtime = try runtime(h, environment: EnglishFlowEnvironment())
        XCTAssertEqual(ids(runtime), ["setting", "info", "disable", "p2p", "p2p.disable", "p2p.enable"])
        XCTAssertEqual(texts(runtime, "p2p.disable"), ["Never Allow", "1 users"])
        h.menuReply = "p2p.nobody"
        try tap(runtime, "p2p")
        XCTAssertEqual(ids(runtime).suffix(2), ["p2p", "p2p.enable"])
        h.menuReply = nil
        try tap(runtime, "p2p.enable")
        try tap(runtime, "disable")
        XCTAssertEqual(h.calls.filter { !$0.hasPrefix("menu ") }, ["exceptions p2p.enable", "exceptions disable"])
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertEqual(saved(h, "p2p"), .string("nobody"))
    }

    func testProfilePhoto() throws {
        let h = Harness(kind: "profilePhoto", photo: true)
        var runtime = try self.runtime(h)
        XCTAssertFalse(ids(runtime).contains("publicPhoto"))
        h.menuReply = "contacts"
        try tap(runtime, "setting")
        XCTAssertEqual(ids(runtime).suffix(2), ["publicPhoto", "removePhoto"])
        XCTAssertEqual(texts(runtime, "publicPhoto"), ["PrivacySettingsController.UpdatePublicPhoto"])
        let removeRow = try XCTUnwrap(elements(runtime) { $0.style.id == "removePhoto" }.first)
        XCTAssertEqual(removeRow.style.minHeight, 42)
        var avatar: Element?
        removeRow.forEachDescendant { node in
            if node.kind == .image { avatar = node }
        }
        XCTAssertEqual(avatar?.style.image, "peer:42")
        XCTAssertEqual(avatar?.style.width, 30)
        XCTAssertEqual(avatar?.style.height, 30)
        h.menuReply = "file"
        try tap(runtime, "publicPhoto")
        try tap(runtime, "removePhoto")
        h.confirm = true
        try tap(runtime, "removePhoto")
        XCTAssertEqual(h.calls.dropFirst(), ["select contacts", "menu file:EditAvatar.PhotoOrVideo:menu_shared_media,customize:EditAvatar.Customize:menu_view_sticker_set", "photo file", "confirm Privacy.ResetPhoto.Confirm", "confirm Privacy.ResetPhoto.Confirm", "removePhoto"])

        let uploading = Harness(kind: "profilePhoto", uploading: true, disablePeerCount: 1)
        runtime = try self.runtime(uploading)
        XCTAssertEqual(ids(runtime).suffix(1), ["publicPhoto"])
        XCTAssertEqual(texts(runtime, "publicPhoto"), ["PrivacySettingsController.SetPublicPhoto"])
        try tap(runtime, "publicPhoto")
        XCTAssertEqual(uploading.calls, [])
    }

    func testGifts() throws {
        let h = Harness(kind: "gifts", gifts: ["limited": true])
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["showGiftButton", "setting", "info", "disable", "gift.unlimited", "gift.limited", "gift.unique", "gift.channel", "gift.premium"])
        try tap(runtime, "showGiftButton")
        try tap(runtime, "gift.unlimited")
        try tap(runtime, "gift.unique")
        try tap(runtime, "gift.premium")
        h.menuReply = "everybody"
        try tap(runtime, "setting")
        try tap(runtime, "disable")
        try tap(runtime, "gift.channel")
        try tap(runtime, "setting")
        XCTAssertEqual(h.calls.filter { !$0.hasPrefix("menu ") }, ["select everybody"])
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertEqual(saved(h, "showGiftButton"), .bool(true))
        XCTAssertEqual(saved(h, "gifts"), .record(["unlimited": .bool(true), "limited": .bool(true), "unique": .bool(true), "premium": .bool(true), "channel": .bool(true)]))

        let locked = Harness(kind: "gifts", premium: false)
        let lockedRuntime = try self.runtime(locked)
        let lockedSwitches = elements(lockedRuntime) { $0.kind == .toggle && $0.style.disabled && $0.style.accessibilityRole == "none" }
        XCTAssertEqual(lockedSwitches.count, 5)
        XCTAssertEqual(elements(lockedRuntime) { $0.kind == .image && $0.style.image == "icon.premiumLockGray" }.count, 5)
        try tap(lockedRuntime, "gift.unique")
        try tap(lockedRuntime, "showGiftButton")
        XCTAssertEqual(locked.calls, ["premium settings false", "premium settings false"])
        XCTAssertTrue(lockedRuntime.handle("removed"))
        XCTAssertEqual(saved(locked, "showGiftButton"), .bool(false))
    }

    func testBirthdayLink() throws {
        let h = Harness(kind: "birthday", hasBirthday: false)
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime).first, "birthday")
        let intro = try XCTUnwrap(elements(runtime, { $0.style.id == "birthday" }).first)
        XCTAssertEqual(intro.style.font.size, 11)
        XCTAssertNotNil(intro.style.onLink)
        XCTAssertTrue(runtime.handle("link", [.string("")]))
        XCTAssertEqual(h.calls, ["birthday"])
        h.data["hasBirthday"] = .bool(true)
        h.push?(.record(h.data))
        XCTAssertEqual(ids(runtime).first, "setting")
    }
}
