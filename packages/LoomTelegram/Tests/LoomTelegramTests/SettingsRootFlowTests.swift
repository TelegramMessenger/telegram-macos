import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour of AccountViewController's section list (S-407):
// 2. Premium users get Change/Update Emoji Status (title depends on whether a status is set); everyone with a user gets Set Profile Color.
// 3. Without 2FA (and with SETUP_PASSWORD) the Protect Your Account card shows with Set Additional Password.
// 4. Other accounts are listed (support accounts list none) with their unread count as an accent pill (prettyNumber, hidden at 0, updated live); a tap switches account, right click opens Open in Window / Remove Account.
// 5. Add Account shows only while under the limit, and never for support.
// 6. My Profile; the wallet row (Money) with balance when the wallet is available.
// 7. Attach-menu bots shown in settings, with the New badge instead of the arrow when not activated.
// 8. Proxy only with servers, with its connection status.
// 9. General, Notifications (warning icon and no arrow when denied), Privacy (lockdown shield or "On"), Data, Active Sessions (count and arrow only when > 0), Appearance, Language (current name), Stickers, Folders (when available), Update (when available).
// 10. Passport when visible.
// 11. Premium, Stars, Ton, Business and Gift unless Premium is blocked.
// 12. FAQ, Ask a Question, Dictator (when it reports a status) and the version line (tap copies it).
// 13. The row of the open section is highlighted (accent pill, no value, no arrow): Loom and legacy sections alike (fix a18e7afe2b).
// 14. Every row tap goes through settingsRoot.open(id), which SettingsUI resolves to a SettingsRootAction and performs directly.
final class SettingsRootFlowTests: XCTestCase {
    private final class Localization: LoomEnvironment {
        func localized(_ key: String) -> String {
            ["VoiceOver.Common.Scam": "Scam", "VoiceOver.Common.Fake": "Fake", "VoiceOver.Common.Verified": "Verified",
             "Account.ViewController.Money": "Money", "Account.ViewController.On": "On"][key] ?? key
        }
    }

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            let lines = element.style.text.split(separator: "\n")
            let width = CGFloat(lines.map(\.count).max() ?? 0) * 7
            return CGSize(width: min(maxWidth, width), height: CGFloat(lines.count * 17))
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 16, height: 16) }
    }

    private func frame(_ element: Element) -> CGRect {
        var result = element.frame
        var parent = element.parent
        while let current = parent {
            if !current.kind.isTransparent {
                result = result.offsetBy(dx: current.frame.minX, dy: current.frame.minY)
            }
            parent = current.parent
        }
        return result
    }

    private func data(_ overrides: [String: Value] = [:]) -> Value {
        var record: [String: Value] = [
            "ready": true, "g": 1, "rounded": true, "header": header(), "isPremium": false,
            "support": false, "accounts": [], "addAccountCount": 1, "show2Fa": false, "wallet": false,
            "bots": [], "notificationsDenied": false, "lockdown": false, "decimalSeparator": ".",
            "sessions": 3, "language": "English", "passport": false, "showsPremium": true, "version": "Telegram 12.0",
        ]
        for (key, value) in overrides { record[key] = value }
        return .record(LoomRecord(record))
    }

    private func header(premium: Bool = false, mark: String = "", story: Value = .null, markWidth: Int = 20, title: String = "Ada Lovelace", phone: String = "+1 555 0100", username: String = "ada", emojiStatus: Bool = false, video: String = "") -> Value {
        .record([
            "user": ["firstName": .string(title)], "formattedPhone": .string(phone), "username": .string(username), "emojiStatus": .bool(emojiStatus),
            "avatar": .string("avatar"),
            "video": .string(video), "premium": .bool(premium), "mark": .string(mark),
            "markWidth": .int(mark.isEmpty ? 0 : markWidth), "story": story,
        ])
    }

    private func make(_ value: Value, destination: ((@escaping (Value) -> Void) -> Void)? = nil, calls: @escaping (String, [Value]) -> Void = { _, _ in }) throws -> LoomRuntime {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { directory.deleteLastPathComponent() }
        let source = try String(contentsOf: directory.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.root.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("settingsRoot.state") { _, _, update in update(value); return {} }
        libraries.implementSource("settingsRoot.destination") { _, _, update in destination?(update); return {} }
        for name in ["open", "menu"] {
            libraries.implementAction("settingsRoot.\(name)") { args, _ in calls(name, args) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("settings"))
        let runtime = LoomRuntime(document: document, environment: Localization(), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ e: Element) -> [Element] { [e] + e.children.flatMap(elements) }

    private let headerIds = ["account-edit", "account-qr-code"]

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime.root).filter { $0.style.onTap != nil }.map { $0.style.id }.filter { !$0.isEmpty && !headerIds.contains($0) }
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime.root).first { $0.style.id == id && $0.style.onTap != nil }
    }

    private func texts(_ e: Element) -> [String] {
        elements(e).filter { $0.kind == .text }.map { $0.style.text }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try XCTUnwrap(element(runtime, id), "no tappable \(id)")
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = runtime.flush()
    }

    func testDefaultOrderMatchesLegacy() throws {
        let runtime = try make(data(["loomPlugins": .bool(true)]))
        XCTAssertEqual(ids(runtime), ["info", "info-avatar-button", "setProfileColor", "addAccount", "stories", "general", "notifications", "privacy", "data", "sessions", "appearance", "language", "stickers", "filters", "premium", "business", "gift", "faq", "ask", "about"])
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "info" })
    }

    func testEveryRowOpensThroughTheLibrary() throws {
        var log: [String] = []
        let runtime = try make(data(["isPremium": .bool(true), "show2Fa": .bool(true), "wallet": .bool(true), "proxy": ["enabled": true, "online": false], "update": ["status": "idle"], "passport": .bool(true), "stars": ["units": 1, "nanos": 0], "nanotons": 0, "dictator": ["installed": true],
                                     "accounts": .list([.record(["id": .string("42"), "avatar": .string("a"), "title": .string("Second")])]),
                                     "bots": .list([.record(["id": .string("bot:7"), "title": .string("Bot"), "icon": .string("bot:7"), "notActivated": .bool(true)])])])) { name, args in
            log.append(name + ":" + args.map(\.text).joined(separator: ","))
        }
        let all = ids(runtime)
        XCTAssertEqual(all, ["info", "info-avatar-button", "setStatus", "setProfileColor", "set2Fa", "account:42", "addAccount", "stories", "wallet", "bot:7", "proxy", "general", "notifications", "privacy", "data", "sessions", "appearance", "language", "stickers", "filters", "update", "passport", "premium", "stars", "ton", "business", "gift", "faq", "ask", "dictator", "about"])
        for id in all { try tap(runtime, id) }
        XCTAssertEqual(log, all.map { "open:\($0 == "info-avatar-button" ? "info-avatar" : $0)" })
    }

    func testHeaderDrawsProfileAndRoutesItsActions() throws {
        var log: [String] = []
        let story = Value.record(["count": .int(2), "unseen": .int(1), "hasUnseen": .bool(false), "close": .bool(true), "live": .bool(false)])
        let runtime = try make(data(["header": header(premium: true, mark: "peerStatus:1", story: story)])) { name, args in
            log.append(name + ":" + args.map(\.text).joined(separator: ","))
        }
        let info = try XCTUnwrap(element(runtime, "info"))
        XCTAssertEqual(info.style.height, 90)
        XCTAssertEqual(texts(info), ["Ada Lovelace", "+1 555 0100\n@ada"])
        let avatar = try XCTUnwrap(elements(info).first { $0.style.id == "info-avatar" })
        XCTAssertEqual(avatar.kind, .image)
        XCTAssertEqual(avatar.style.width, 54)
        let ring = try XCTUnwrap(elements(info).first { $0.style.id == "info-story-ring" })
        XCTAssertEqual(ring.kind, .storyRing)
        XCTAssertEqual(ring.style.width, 60)
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 1000))
        XCTAssertEqual(frame(avatar), CGRect(x: 31, y: 108, width: 54, height: 54))
        XCTAssertEqual(frame(ring), CGRect(x: 28, y: 105, width: 60, height: 60))
        let name = try XCTUnwrap(elements(info).first { $0.style.id == "info-name" })
        XCTAssertEqual(frame(info).minX, 12)
        XCTAssertEqual(frame(name).minX, 94)
        let details = try XCTUnwrap(elements(info).first { $0.style.id == "info-details" })
        XCTAssertEqual(frame(details).minX, 94)
        let status = try XCTUnwrap(element(runtime, "info-status"))
        XCTAssertEqual(status.style.image, "peerStatus:1")
        XCTAssertEqual(frame(status).minX, frame(name).maxX + 3)
        XCTAssertEqual(frame(status).minY, frame(name).minY - 3)
        try tap(runtime, "info")
        try tap(runtime, "info-status")
        try tap(runtime, "info-avatar-button")
        let avatarButton = try XCTUnwrap(element(runtime, "info-avatar-button"))
        runtime.perform(action: try XCTUnwrap(avatarButton.style.onMenu), on: avatarButton)
        XCTAssertEqual(log, ["open:info", "open:info-status", "open:info-avatar", "menu:info-avatar"])
    }

    func testHeaderWithoutStoryUsesFullSizeAvatarAndOnlyPremiumStatusIsTappable() throws {
        let longText = String(repeating: "A", count: 60)
        let runtime = try make(data(["header": header(mark: "peerStatus:verified", markWidth: 58, title: longText, phone: longText, username: "")]))
        let info = try XCTUnwrap(element(runtime, "info"))
        XCTAssertEqual(elements(info).first { $0.style.id == "info-avatar" }?.style.width, 60)
        XCTAssertFalse(elements(info).contains { $0.kind == .storyRing })
        let status = try XCTUnwrap(elements(info).first { $0.style.id == "info-status" })
        XCTAssertNil(element(runtime, "info-status"))
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 1000))
        let name = try XCTUnwrap(elements(info).first { $0.style.id == "info-name" })
        let details = try XCTUnwrap(elements(info).first { $0.style.id == "info-details" })
        XCTAssertEqual(frame(name).minX, 97)
        XCTAssertEqual(frame(details).minX, 97)
        XCTAssertEqual(frame(name).width, 380 - 185)
        XCTAssertEqual(frame(details).width, 380 - 140)
        XCTAssertEqual(frame(status).minX, frame(name).maxX + 3)
        XCTAssertEqual(frame(status).width, 58)
    }

    func testAvatarVideoKeepsItsElementUntilTheResourceChanges() throws {
        let first = "settingsRootVideo:first"
        let second = "settingsRootVideo:second"
        let runtime = try make(data(["header": header(video: first)]))
        let initial = try XCTUnwrap(elements(runtime.root).first { $0.kind == .media && $0.style.image == first })

        runtime.set("data", data(["header": header(title: "Updated", video: first)]))
        _ = runtime.flush()
        XCTAssertTrue(elements(runtime.root).first { $0.kind == .media && $0.style.image == first } === initial)

        runtime.set("data", data(["header": header(video: second)]))
        _ = runtime.flush()
        let replacement = try XCTUnwrap(elements(runtime.root).first { $0.kind == .media && $0.style.image == second })
        XCTAssertFalse(replacement === initial)

        runtime.set("data", data())
        _ = runtime.flush()
        XCTAssertFalse(elements(runtime.root).contains { $0.kind == .media && $0.style.image.hasPrefix("settingsRootVideo:") })
    }

    func testAccountMenu() throws {
        var log: [String] = []
        let runtime = try make(data(["accounts": .list([.record(["id": .string("42"), "avatar": .string("a"), "title": .string("Second")])])])) { name, args in
            log.append(name + ":" + args.map(\.text).joined(separator: ","))
        }
        XCTAssertTrue(runtime.handle("menu", [.string("account:42")]))
        XCTAssertEqual(log, ["menu:account:42"])
    }

    func testAccountAccessibilityLabelsAppendTrustStatus() throws {
        let runtime = try make(data(["accounts": [
            ["id": "42", "title": "Alice", "scam": true],
            ["id": "43", "title": "Bob", "fake": true],
            ["id": "44", "title": "Charlie", "verified": true],
            ["id": "45", "title": "Diana"],
        ]]))
        for (id, title, label) in [
            ("42", "Alice", "Alice, Scam"),
            ("43", "Bob", "Bob, Fake"),
            ("44", "Charlie", "Charlie, Verified"),
            ("45", "Diana", "Diana"),
        ] {
            let row = try XCTUnwrap(element(runtime, "account:\(id)"))
            XCTAssertEqual(row.style.accessibilityLabel, label)
            XCTAssertEqual(row.style.accessibilityRole, "button")
            XCTAssertEqual(texts(row), [title])
        }
    }

    func testAccountUnreadBadge() throws {
        let runtime = try make(data(["decimalSeparator": ",", "accounts": .list([
            .record(["id": .string("42"), "avatar": .string("a"), "title": .string("Second"), "unread": 1500, "mark": .string("peerStatus:42"), "markWidth": .int(16)]),
            .record(["id": .string("43"), "avatar": .string("b"), "title": .string("Third"), "unread": 0]),
        ])]))
        let second = try XCTUnwrap(element(runtime, "account:42"))
        XCTAssertEqual(texts(second), ["Second", "1,5K"])
        XCTAssertEqual(second.style.cornerRadius, 20)
        let pill = try XCTUnwrap(elements(second).first { $0.style.background == .token("accent") })
        XCTAssertEqual(texts(pill), ["1,5K"])
        XCTAssertEqual(second.style.pressOpacity, 1)
        XCTAssertNil(second.style.hoverColor)
        let mark = try XCTUnwrap(elements(second).first { $0.style.id == "account-status:42" })
        XCTAssertEqual(mark.style.image, "peerStatus:42")
        XCTAssertEqual(mark.style.width, 16)
        let third = try XCTUnwrap(element(runtime, "account:43"))
        XCTAssertEqual(texts(third), ["Third"])
        XCTAssertFalse(elements(third).contains { $0.style.background == .token("accent") })
    }

    func testWideAccountMarkReservesOnly25Points() throws {
        let runtime = try make(data(["accounts": .list([
            .record(["id": .string("42"), "avatar": .string("a"), "title": .string(String(repeating: "A", count: 60)), "unread": 0, "mark": .string("peerStatus:42"), "markWidth": .int(36)]),
        ])]))
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 1000))
        let account = try XCTUnwrap(element(runtime, "account:42"))
        let name = try XCTUnwrap(elements(account).first { $0.kind == .text })
        let mark = try XCTUnwrap(elements(account).first { $0.style.id == "account-status:42" })
        XCTAssertEqual(frame(name).width, frame(account).width - 28 - 28 - 10 - 25)
        XCTAssertEqual(frame(mark).minX, frame(name).maxX + 2)
        XCTAssertEqual(frame(mark).width, 36)
    }

    func testHeaderKeepsTitleEditQrAndSearchBesideTheList() throws {
        let runtime = try make(data())
        let all = elements(runtime.root).filter { $0.style.onTap != nil }.map { $0.style.id }
        XCTAssertEqual(Array(all.prefix(2)), headerIds)
        XCTAssertNotNil(element(runtime, "account-edit"))
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "search" && $0.kind == .searchField })
        XCTAssertEqual(try XCTUnwrap(elements(runtime.root).first { $0.style.id == "header" }).style.height, 90)
        runtime.set("folders", ["sidebar": true, "count": 2, "firstIsAllChats": true])
        _ = runtime.flush()
        XCTAssertEqual(elements(runtime.root).filter { $0.style.id == "account-qr-code" }.count, 1)
        let list = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "list" })
        XCTAssertEqual(list.style.opacity, 1)
        runtime.set("searching", .bool(true))
        _ = runtime.flush()
        XCTAssertFalse(list.style.hidden)
        XCTAssertEqual(list.style.opacity, 0)
        XCTAssertEqual(list.style.animation, 0.2)
        runtime.set("searching", .bool(false))
        _ = runtime.flush()
        runtime.set("searchAnimated", .bool(false))
        runtime.set("searching", .bool(true))
        _ = runtime.flush()
        XCTAssertEqual(list.style.opacity, 0)
        XCTAssertEqual(list.style.animation, 0)
    }

    func testHeaderTitleOffsetAndEditButtonPaddingFollowLayoutEdits() throws {
        let runtime = try make(data())
        runtime.set("titleOffsetX", 7)
        runtime.set("titleOffsetY", 4)
        runtime.set("editButtonPadding", 10)
        runtime.set("editButtonGlass", true)
        _ = runtime.flush()
        let title = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "title" })
        XCTAssertEqual(title.style.offsetX, 7)
        XCTAssertEqual(title.style.offsetY, 4)
        let edit = try XCTUnwrap(element(runtime, "account-edit"))
        XCTAssertEqual(edit.style.padding.leading, 10)
        XCTAssertNotEqual(edit.style.backdrop, .null)
    }

    func testHeaderButtonsOpenThroughTheLibrary() throws {
        var log: [String] = []
        let runtime = try make(data()) { name, args in
            log.append(name + ":" + args.map(\.text).joined(separator: ","))
        }
        try tap(runtime, "account-edit")
        try tap(runtime, "account-qr-code")
        XCTAssertEqual(log, ["open:headerEdit", "open:headerQr"])
    }

    func testSearchOverlayExistsOnlyWhileSearching() throws {
        let runtime = try make(data())
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "search-results" })
        runtime.set("searching", .bool(true))
        _ = runtime.flush()
        let overlay = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "search-results" })
        XCTAssertEqual(overlay.style.transition, "fade/0.25/easeOut|fade/0.25/spring")
        XCTAssertEqual(overlay.style.animation, 0.25, accuracy: 0.0001)
        let list = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "list" })
        XCTAssertEqual(list.style.opacity, 0)
        runtime.set("searching", .bool(false))
        _ = runtime.flush()
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "search-results" })
        XCTAssertEqual(list.style.opacity, 1)
    }

    func testSearchOverlayDoesNotFadeWhenTheFieldReportsNoAnimation() throws {
        let runtime = try make(data())
        runtime.set("searchFade", .bool(false))
        runtime.set("searching", .bool(true))
        _ = runtime.flush()
        let overlay = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "search-results" })
        XCTAssertEqual(overlay.style.transition, "none")
        XCTAssertEqual(overlay.style.animation, 0)
    }

    func testNothingShowsBeforeTheFirstState() throws {
        let runtime = try make(data(["ready": .bool(false)]))
        XCTAssertEqual(ids(runtime), [])
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "info" })
    }

    func testVisibilityRules() throws {
        var runtime = try make(data(["support": .bool(true), "accounts": .list([.record(["id": .string("42"), "avatar": .string("a"), "title": .string("Second")])])]))
        XCTAssertFalse(ids(runtime).contains("account:42"))
        XCTAssertFalse(ids(runtime).contains("addAccount"))
        runtime = try make(data(["showsPremium": false, "addAccountCount": .null, "filters": .bool(false)]))
        for id in ["premium", "business", "gift", "addAccount", "filters"] { XCTAssertFalse(ids(runtime).contains(id), id) }
        runtime = try make(data(["header": .null]))
        XCTAssertFalse(ids(runtime).contains("setProfileColor"))
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "info" })
    }

    func testStatusTitleAndValues() throws {
        var runtime = try make(data(["isPremium": .bool(true), "header": header(emojiStatus: true)]))
        XCTAssertEqual(texts(try XCTUnwrap(element(runtime, "setStatus"))), ["AccountSettings.ChangeStatus"])
        runtime = try make(data(["isPremium": .bool(true)]))
        XCTAssertEqual(texts(try XCTUnwrap(element(runtime, "setStatus"))), ["AccountSettings.UpdateStatus"])
        XCTAssertEqual(texts(try XCTUnwrap(element(runtime, "sessions"))), ["PrivacySettings.ActiveSessions", "3"])
        XCTAssertEqual(texts(try XCTUnwrap(element(runtime, "language"))), ["AccountSettings.Language", "English"])
        runtime = try make(data(["sessions": .int(0)]))
        let sessions = try XCTUnwrap(element(runtime, "sessions"))
        XCTAssertEqual(texts(sessions), ["PrivacySettings.ActiveSessions"])
        XCTAssertFalse(elements(sessions).contains { $0.kind == .image && $0.style.image == "next" })
        let notifications = try XCTUnwrap(element(try make(data(["notificationsDenied": .bool(true)])), "notifications"))
        XCTAssertFalse(elements(notifications).contains { $0.kind == .image && $0.style.image == "next" })
        XCTAssertTrue(elements(notifications).contains { $0.kind == .image && $0.style.image == "settingsRoot:1:notificationsDenied" })
        let privacy = try XCTUnwrap(element(try make(data(["lockdown": .bool(true), "shieldAvailable": false])), "privacy"))
        XCTAssertEqual(texts(privacy), ["AccountSettings.PrivacyAndSecurity", "On"])
    }

    func testOpenSectionIsHighlighted() throws {
        var navigate: ((Value) -> Void)?
        let runtime = try make(data(), destination: { navigate = $0 })
        let publish = try XCTUnwrap(navigate)
        publish(["screen": "settings.sessions"])
        _ = runtime.flush()
        let sessions = try XCTUnwrap(element(runtime, "sessions"))
        XCTAssertEqual(sessions.style.background, .token("accent"))
        XCTAssertEqual(sessions.style.cornerRadius, 20)
        XCTAssertEqual(texts(sessions), ["PrivacySettings.ActiveSessions"])
        XCTAssertFalse(elements(sessions).contains { $0.kind == .image && $0.style.image == "next" })
        XCTAssertTrue(elements(sessions).contains { $0.kind == .image && $0.style.image == "settingsRoot:1:settingsSessionsActive" })
        XCTAssertNotEqual(try XCTUnwrap(element(runtime, "general")).style.background, .token("accent"))
        XCTAssertEqual(sessions.style.accessibilitySelected, true)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "general")).style.accessibilitySelected, false)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "info")).style.accessibilitySelected, false)

        publish(["screen": "settings.editAccountInfo"])
        _ = runtime.flush()
        XCTAssertNotEqual(try XCTUnwrap(element(runtime, "sessions")).style.background, .token("accent"))
        XCTAssertEqual(try XCTUnwrap(element(runtime, "sessions")).style.accessibilitySelected, false)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "info")).style.accessibilitySelected, true)

        publish(["screen": "unknown.screen"])
        _ = runtime.flush()
        XCTAssertNotEqual(try XCTUnwrap(element(runtime, "sessions")).style.background, .token("accent"))
        XCTAssertEqual(try XCTUnwrap(element(runtime, "info")).style.accessibilitySelected, false)
    }

    func testTheNewBadgeCapsuleHugsItsLabelAndKeepsASixPointGap() throws {
        let runtime = try make(data(["bots": .list([.record(["id": .string("bot:7"), "title": .string("Bot"), "icon": .string("bot:7"), "notActivated": .bool(true)])])]))
        let row = try XCTUnwrap(element(runtime, "bot:7"))
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 1350))
        let badge = try XCTUnwrap(elements(row).first { $0.style.margin?.leading == 6 })
        let capsule = try XCTUnwrap(elements(badge).first { $0.style.background == .token("accent") })
        let label = try XCTUnwrap(elements(capsule).first { $0.kind == .text })
        XCTAssertEqual(label.style.text, "Badge.New")
        XCTAssertEqual(frame(capsule).width, frame(label).width + 6)
        XCTAssertEqual(frame(capsule).height, frame(label).height + 4)
        XCTAssertEqual(frame(label).midX, frame(capsule).midX)
    }

    func testAccountActionsAndMoneyBadgeUseLegacySpacing() throws {
        let runtime = try make(data(["isPremium": .bool(true), "show2Fa": .bool(true), "wallet": .bool(true)]))
        for id in ["setStatus", "setProfileColor", "set2Fa", "addAccount"] {
            let row = try XCTUnwrap(element(runtime, id))
            let icon = try XCTUnwrap(elements(row).first { $0.kind == .image })
            XCTAssertEqual(icon.parent?.style.width, 35, id)
        }
        let wallet = try XCTUnwrap(element(runtime, "wallet"))
        let badge = try XCTUnwrap(elements(wallet).first { $0.style.id == "wallet-badge" })
        XCTAssertEqual(badge.style.margin?.leading, 8)
        XCTAssertEqual(badge.style.height, 0)
        XCTAssertFalse(elements(wallet).contains { $0.style.image.hasSuffix("newBadge") })
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 1350))
        let walletTitle = try XCTUnwrap(elements(wallet).first { $0.style.text == "Money" })
        XCTAssertEqual(frame(badge).minY, frame(walletTitle).minY)
        XCTAssertEqual(frame(badge).minX, frame(walletTitle).maxX + 8)
        let capsule = try XCTUnwrap(elements(badge).first { $0.style.background == .token("accent") })
        XCTAssertEqual(capsule.style.cornerRadius, 5)
        let label = try XCTUnwrap(elements(capsule).first { $0.kind == .text })
        XCTAssertEqual(label.style.text, "Badge.New")
        XCTAssertEqual(label.style.font.size, 11)
        XCTAssertEqual(label.style.font.weight, "bold")
        XCTAssertEqual(label.style.font.designName, "rounded")
        XCTAssertGreaterThan(frame(capsule).width, 0)
        XCTAssertGreaterThan(frame(capsule).height, 0)
        XCTAssertEqual(frame(capsule).height, frame(label).height + 4)
        XCTAssertEqual(frame(capsule).width, frame(label).width + 6)
        let warning = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "protect-account" })
        XCTAssertTrue(elements(warning).contains { $0.style.image == "icon.messageSentFailed" })
        XCTAssertTrue(elements(warning).contains { $0.style.background == .token("card") })
        XCTAssertTrue(elements(warning).contains { $0.kind == .divider })
        let about = try XCTUnwrap(element(runtime, "about"))
        XCTAssertNil(about.style.height)
        XCTAssertEqual(about.style.pressOpacity, 1)
    }
}
