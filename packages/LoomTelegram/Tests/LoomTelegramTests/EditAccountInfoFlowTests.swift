import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (S-031):
// - Live profile: peerView + personal channel + privacy; names seed once, bio follows the server until edited; Done enabled once the profile loads (testLoadingFocusAndConditionalRows, testClearedBioSurvivesSourceUpdatesAndSavesAsEmptyString, testSaveBeforeLoadCancelledAndPremiumBio)
// - focusOnItemTag (bio / username) scrolls to and focuses the row (testLoadingFocusAndConditionalRows, testNavigationRowsAndBirthdayPrivacyLink)
// - Conditional rows: birthday remove only with a birthday, business hours/location only when set, Add Account only below 3 accounts (testLoadingFocusAndConditionalRows)
// - Avatar: menu Photo or Video (file panel -> image editor or video avatar) / Sticker or Emoji (avatar constructor); upload via updateAccountPhoto / updatePeerPhoto with progress; tap while uploading cancels (testAvatarMenuSelectionAndCancellation)
// - Avatar look (EditAccountInfoItem): the 60 pt avatar under a 40 % black camera cap (chatAttachCamera); while uploading the cap hides, the white 40 pt ring with the 60 % black RadialProgressContainerView fill shows the real progress and the picked image shows under it (testAvatarMenuSelectionAndCancellation)
// - Done: an over-limit bio stays editable and shakes on submission. Non-Premium users also see the Premium bio limit (testBioLimitsForInputAndSubmission, testSaveBeforeLoadCancelledAndPremiumBio). A blank first name shakes, no changes closes, and an edited draft sends only changed names/bio (testSaveValidationAndUnchangedCompletion, testClearedBioSurvivesSourceUpdatesAndSavesAsEmptyString, testFailedSaveKeepsDraftAndANewerEditPreventsClosing).
// - Save result: success shows the success check (1.5 s) and closes only if the draft did not change meanwhile; failure shows UnknownError; cancellation re-enables Done (testClearedBioSurvivesSourceUpdatesAndSavesAsEmptyString, testFailedSaveKeepsDraftAndANewerEditPreventsClosing, testSaveBeforeLoadCancelledAndPremiumBio)
// - Birthday: row opens the calendar, a pick calls updateBirthday; remove calls updateBirthday(nil); added -> Birthday.Alert.Added, flood -> Login.FloodWait, generic -> UnknownError, removed -> no text; no second request while one is running (testBirthdayPickSaveRemoveAndFailure, testBirthdayFailureRemovalAndBusyGuards)
// - Birthday privacy footer link opens the birthday privacy screen (testNavigationRowsAndBirthdayPrivacyLink)
// - Rows: username, phone (change number flow), name color, personal channel, chat automation, business hours, business location, add account (beginNewAuth), logout (testNavigationRowsAndBirthdayPrivacyLink)
// - Leaving the screen cancels pending saves and avatar selection (testAvatarMenuSelectionAndCancellation)
// - Analytics screen settings.account (Harness.init)

final class EditAccountInfoFlowTests: XCTestCase {
    private struct Invocation: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Harness {
        let runtime: LoomRuntime
        var calls: [Invocation] { log.calls }
        private let log = Log()

        private final class Log {
            var calls: [Invocation] = []
            var profile: ((Value) -> Void)?
            var canAdd: ((Value) -> Void)?
        }

        init(focus: String = "") throws {
            let libraries = LoomTelegramLibraries.registry()
            let log = self.log
            libraries.implementSource("editAccountInfo.state") { _, _, update in log.profile = update; return {} }
            libraries.implementSource("account.canAdd") { _, _, update in log.canAdd = update; return {} }
            for action in [
                "editAccountInfo.save", "editAccountInfo.open", "editAccountInfo.birthdayPicker", "editAccountInfo.setBirthday",
                "editAccountInfo.bioLimit", "editAccountInfo.pickPhoto", "editAccountInfo.cancelPhoto", "editAccountInfo.setActive", "editAccountInfo.cancelPending",
                "account.add", "ui.reveal", "ui.done", "ui.shake", "ui.success", "ui.alert", "ui.menu"
            ] {
                libraries.implementAction(action) { args, _ in log.calls.append(Invocation(action, args)) }
            }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.editAccountInfo.loom"), encoding: .utf8)
            XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["analytics"]?.asString, "settings.account")
            XCTAssertEqual(document.meta["backKeyPassThrough"], .bool(true))
            XCTAssertEqual(document.meta["swipeBackUsesDistanceThreshold"], .bool(true))
            let environment = DefaultEnvironment(strings: [
                "EditAvatar.PhotoOrVideo": "Photo or Video",
                "EditAvatar.Customize": "Sticker or Emoji",
                "EditAccount.Birthday.Info.OnlyContacts": "Only contacts. [Change >]()",
                "Birthday.Alert.Added": "Birthday added.",
                "Login.FloodWait": "Try again later.",
                "UnknownError": "Something went wrong."
            ])
            runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
            runtime.set("focus", .string(focus))
            runtime.activateSources()
            _ = runtime.flush()
        }

        func load(_ fields: [String: Value] = [:], cached: [String: Value]? = [:], canAdd: Bool = true) {
            let cachedDefaults: [String: Value] = ["about": .string("Writer")]
            let defaults: [String: Value] = [
                "firstName": .string("Ada"), "lastName": .string("Lovelace"),
                "cachedProfile": cached.map { .record(cachedDefaults.merging($0) { _, new in new }) } ?? .null,
                "defaultAboutLimit": .int(70), "premiumAboutLimit": .int(140), "premium": .bool(false),
                "birthdayPrivacy": .null, "username": .string("ada"), "usernames": .list([]),
                "phone": .string("15550100"), "formattedPhone": .string("+1 555 0100"),
                "nameColor": .string("swatch"), "nameColorWidth": .int(24), "channel": .null,
                "avatar": .string("peer:1"), "uploadProgress": .null, "uploadImage": .null,
            ]
            log.profile?(.record(defaults.merging(fields) { _, new in new }))
            log.canAdd?(.bool(canAdd))
            _ = runtime.flush()
        }

        func event(_ name: String, _ arguments: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, arguments), name)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func visit(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(visit).first
            }
            return visit(runtime.root)
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            _ = runtime.flush()
        }

        func type(_ name: String, id: String, _ text: String) {
            runtime.set(name, .string(text))
            event("input", [.string(id), .string(text)])
        }
    }

    func testLoadingFocusAndConditionalRows() throws {
        let h = try Harness(focus: "about")
        XCTAssertNil(h.element("about"))
        XCTAssertEqual(h.runtime.value(of: "canSave"), .bool(false))
        h.event("appear")
        h.load()
        XCTAssertEqual(h.calls, [Invocation("ui.reveal", [.string("about")])])
        XCTAssertNotNil(h.element("about"))
        XCTAssertNotNil(h.element("add_account"))
        XCTAssertNil(h.element("birthday_remove"))
        XCTAssertNil(h.element("business_hours"))
        XCTAssertNil(h.element("business_location"))
        h.load(cached: ["formattedBirthday": .string("12 May"), "businessLocationAddress": .string("")], canAdd: false)
        XCTAssertNil(h.element("add_account"))
        XCTAssertNotNil(h.element("birthday_remove"))
        XCTAssertNil(h.element("business_hours"))
        XCTAssertNotNil(h.element("business_location"))
        XCTAssertEqual(h.runtime.value(of: "firstName"), .string("Ada"))
        XCTAssertEqual(h.runtime.value(of: "about"), .string("Writer"))
        XCTAssertEqual(h.runtime.value(of: "canSave"), .bool(true))
    }

    func testNavigationRowsAndBirthdayPrivacyLink() throws {
        let h = try Harness(focus: "username")
        h.load(["birthdayPrivacy": .string("enableContacts")],
               cached: ["businessHoursTimeZoneId": .string("UTC"), "businessLocationAddress": .string("")])
        h.event("appear")
        let destinations = ["username", "name_color", "personal_channel", "chat_automation", "business_hours", "business_location", "logout"]
        for id in destinations { try h.tap(id) }
        try h.tap("phone")
        try h.tap("add_account")
        h.event("link", [.string("")])
        XCTAssertEqual(h.calls, [Invocation("ui.reveal", [.string("username")])]
            + destinations.map { Invocation("editAccountInfo.open", [.string($0)]) }
            + [Invocation("editAccountInfo.open", [.string("phone")]), Invocation("account.add"), Invocation("editAccountInfo.open", [.string("birthday_privacy")])])
    }

    func testSaveValidationAndUnchangedCompletion() throws {
        let h = try Harness()
        h.load()
        h.runtime.set("firstName", .string("  \n"))
        h.event("done")
        h.runtime.set("firstName", .string("Ada"))
        h.event("submit", [.string("first_name")])
        XCTAssertEqual(h.calls, [Invocation("ui.shake", [.string("first_name")]), Invocation("ui.done")])
    }

    func testClearedBioSurvivesSourceUpdatesAndSavesAsEmptyString() throws {
        let h = try Harness()
        h.load(cached: nil)
        h.load()
        XCTAssertEqual(h.runtime.value(of: "about"), .string("Writer"))
        h.load(cached: nil)
        XCTAssertEqual(h.runtime.value(of: "about"), .string("Writer"))
        h.type("about", id: "about", "")
        h.load(cached: ["formattedBirthday": .string("12 May")])
        XCTAssertEqual(h.runtime.value(of: "about"), .string(""))
        h.event("done")
        h.event("done")
        XCTAssertEqual(h.runtime.value(of: "canSave"), .bool(false))
        XCTAssertEqual(h.calls, [Invocation("editAccountInfo.save", [.null, .null, .string("")])])
        h.event("saveFinished", [.string("saved")])
        XCTAssertEqual(h.calls.suffix(2), [Invocation("ui.success", [.double(1.5)]), Invocation("ui.done")])
        XCTAssertEqual(h.runtime.value(of: "submitted"), .null)
    }

    func testFailedSaveKeepsDraftAndANewerEditPreventsClosing() throws {
        let h = try Harness()
        h.load()
        h.runtime.set("lastName", .string("Byron"))
        h.event("done")
        h.event("saveFinished", [.string("failed")])
        XCTAssertEqual(h.runtime.value(of: "lastName"), .string("Byron"))
        XCTAssertEqual(h.runtime.value(of: "canSave"), .bool(true))
        h.event("done")
        h.runtime.set("lastName", .string("King"))
        h.event("saveFinished", [.string("saved")])
        XCTAssertEqual(h.calls, [
            Invocation("editAccountInfo.save", [.string("Ada"), .string("Byron"), .null]),
            Invocation("ui.alert", [.string("Something went wrong.")]),
            Invocation("editAccountInfo.save", [.string("Ada"), .string("Byron"), .null]),
            Invocation("ui.success", [.double(1.5)]),
        ])
        XCTAssertEqual(h.runtime.value(of: "lastName"), .string("King"))
    }

    func testBioLimitsForInputAndSubmission() throws {
        let h = try Harness()
        h.load(["defaultAboutLimit": .int(32)])
        let overLimit = String(repeating: "x", count: 31) + "🙂"
        h.type("about", id: "about", overLimit)
        XCTAssertEqual(h.runtime.value(of: "about"), .string(overLimit))
        XCTAssertTrue(h.calls.isEmpty)
        h.event("done")
        XCTAssertEqual(h.calls, [
            Invocation("ui.shake", [.string("about")]),
            Invocation("editAccountInfo.bioLimit", [.string("about"), .int(33)]),
        ])
        h.type("about", id: "about", String(repeating: "x", count: 32))
        h.event("done")
        XCTAssertEqual(h.calls.last, Invocation("editAccountInfo.save", [.null, .null, .string(String(repeating: "x", count: 32))]))
    }

    func testBirthdayPickSaveRemoveAndFailure() throws {
        let h = try Harness()
        h.load(cached: ["formattedBirthday": .string("12 May")])
        try h.tap("birthday")
        h.event("birthdayPicked", [.int(12345)])
        try h.tap("birthday_remove")
        XCTAssertEqual(h.runtime.value(of: "savingBirthday"), .bool(true))
        h.event("birthdayFinished", [.string("saved")])
        try h.tap("birthday_remove")
        h.event("birthdayFinished", [.string("flood")])
        XCTAssertEqual(h.calls, [
            Invocation("editAccountInfo.birthdayPicker"),
            Invocation("editAccountInfo.setBirthday", [.int(12345)]),
            Invocation("ui.alert", [.string("Birthday added.")]),
            Invocation("editAccountInfo.setBirthday", [.null]),
            Invocation("ui.alert", [.string("Try again later.")]),
        ])
        XCTAssertEqual(h.runtime.value(of: "savingBirthday"), .bool(false))
    }

    func testBirthdayFailureRemovalAndBusyGuards() throws {
        let h = try Harness()
        h.load(cached: ["formattedBirthday": .string("12 May")])
        h.event("birthdayPicked", [.int(1)])
        try h.tap("birthday")
        try h.tap("birthday_remove")
        h.event("birthdayPicked", [.int(2)])
        h.event("birthdayFinished", [.string("failed")])
        try h.tap("birthday_remove")
        h.event("birthdayFinished", [.string("removed")])
        try h.tap("birthday_remove")
        h.event("birthdayFinished", [.string("cancelled")])
        XCTAssertEqual(h.calls, [
            Invocation("editAccountInfo.setBirthday", [.int(1)]),
            Invocation("ui.alert", [.string("Something went wrong.")]),
            Invocation("editAccountInfo.setBirthday", [.null]),
            Invocation("editAccountInfo.setBirthday", [.null]),
        ])
        XCTAssertEqual(h.runtime.value(of: "savingBirthday"), .bool(false))
    }

    func testSaveBeforeLoadCancelledAndPremiumBio() throws {
        let h = try Harness()
        h.event("done")
        XCTAssertTrue(h.calls.isEmpty)
        h.load(["premium": .bool(true), "premiumAboutLimit": .int(32)])
        let overLimit = String(repeating: "x", count: 33)
        h.type("about", id: "about", overLimit)
        XCTAssertEqual(h.runtime.value(of: "about"), .string(overLimit))
        h.event("done")
        XCTAssertEqual(h.calls, [Invocation("ui.shake", [.string("about")])])
        h.type("about", id: "about", "Poet")
        h.event("done")
        XCTAssertEqual(h.runtime.value(of: "canSave"), .bool(false))
        h.event("saveFinished", [.string("cancelled")])
        XCTAssertEqual(h.runtime.value(of: "canSave"), .bool(true))
        XCTAssertEqual(h.runtime.value(of: "submitted"), .null)
        XCTAssertEqual(h.calls, [
            Invocation("ui.shake", [.string("about")]),
            Invocation("editAccountInfo.save", [.null, .null, .string("Poet")]),
        ])
    }

    func testNavigationCoverCancelsPendingWorkAndReturnKeepsDraft() throws {
        let h = try Harness()
        h.load()
        h.runtime.set("lastName", .string("Byron"))
        h.event("done")
        h.event("willDisappear")
        h.event("saveFinished", [.string("cancelled")])
        h.event("willAppear")
        XCTAssertEqual(h.runtime.value(of: "lastName"), .string("Byron"))
        XCTAssertEqual(h.runtime.value(of: "canSave"), .bool(true))
        h.event("done")
        XCTAssertEqual(h.calls, [
            Invocation("editAccountInfo.save", [.string("Ada"), .string("Byron"), .null]),
            Invocation("editAccountInfo.setActive", [.bool(false)]),
            Invocation("editAccountInfo.setActive", [.bool(true)]),
            Invocation("editAccountInfo.save", [.string("Ada"), .string("Byron"), .null]),
        ])
    }

    func testAvatarMenuSelectionAndCancellation() throws {
        let h = try Harness()
        h.load()
        func all(_ match: (Element) -> Bool) -> [Element] {
            var out: [Element] = []
            h.runtime.root.forEachDescendant { if match($0) { out.append($0) } }
            return out
        }
        XCTAssertTrue(all { $0.kind == .radialProgress }.isEmpty)
        XCTAssertEqual(all { $0.kind == .image && $0.style.image == "icon.editAccountCamera" }.first?.style.opacity, 1)
        XCTAssertEqual(all { $0.kind == .image && $0.style.image == "peer:1" }.first?.style.width, 60)
        XCTAssertEqual(h.element("photo")?.style.cornerRadius, 30)
        try h.tap("photo")
        let menu = try XCTUnwrap(h.calls.first)
        XCTAssertEqual(menu.name, "ui.menu")
        XCTAssertEqual(menu.arguments.first, .string("photoOption"))
        XCTAssertEqual(menu.arguments.last?.asList?.count, 2)
        h.event("photoOption", [.string("file")])
        h.event("photoOption", [.string("customize")])
        h.load(["uploadProgress": .double(0.42), "uploadImage": .string("picked:7")])
        XCTAssertEqual(all { $0.kind == .radialProgress }.count, 1)
        XCTAssertEqual(all { $0.kind == .radialProgress }.first?.style.width, 40)
        XCTAssertEqual(all { $0.kind == .image && $0.style.image == "picked:7" }.count, 1)
        XCTAssertEqual(all { $0.kind == .image && $0.style.image == "icon.editAccountCamera" }.first?.style.opacity, 0)
        try h.tap("photo")
        h.event("removed")
        XCTAssertEqual(Array(h.calls.dropFirst()), [
            Invocation("editAccountInfo.pickPhoto", [.string("file")]),
            Invocation("editAccountInfo.pickPhoto", [.string("customize")]),
            Invocation("editAccountInfo.cancelPhoto"),
            Invocation("editAccountInfo.cancelPending"),
        ])
    }
}
