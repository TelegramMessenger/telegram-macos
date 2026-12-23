@testable import ClientApp
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientEditingTests: SampleProfileTests {
    private let own = SamplePeers.id(1), club = ClientSampleChannels.club.id, diary = ClientSampleChannels.diary.id

    private func page(_ run: SampleProfile, _ slot: String) throws -> Screen {
        XCTAssertTrue(run.wait { run.page.map { $0.value(slot) != .null } == true }, slot)
        return try XCTUnwrap(run.page)
    }

    private func edit(_ run: SampleProfile, _ id: PeerId, _ slot: String = "data") throws -> (profile: Screen, editor: Screen) {
        let profile = try run.open(id)
        XCTAssertTrue(run.wait { profile.value("bar") != .null })
        try run.act("Navigation.Edit")
        XCTAssertTrue(run.wait { run.page !== profile })
        return (profile, try page(run, slot))
    }

    private func follow(_ run: SampleProfile, _ editor: Screen, _ link: String, _ slot: String) throws -> Screen {
        editor.send("open", [.string(link)])
        XCTAssertTrue(run.wait { run.page !== editor })
        return try page(run, slot)
    }

    private func fill(_ run: SampleProfile, _ page: Screen, _ values: [String: Value]) {
        page.show(values)
        XCTAssertTrue(run.wait { values.allSatisfy { page.value($0.key) == $0.value } })
    }

    private func name(_ run: SampleProfile, _ page: Screen, _ name: String) {
        fill(run, page, ["name": .string(name)])
        page.send("input", ["name", .string(name)])
    }

    private func text(_ page: Screen, _ slot: String, _ field: String) -> String? { page.value(slot).fields?[field]?.asString }

    func testTheOwnProfileIsSavedAndClosed() throws {
        let run = try sample(), (profile, editor) = try edit(run, own)
        XCTAssertEqual(run.button, ["title": .string(run.labels.text("Navigation.Done")), "enabled": true, "loading": false])
        XCTAssertEqual([editor.value("firstName"), editor.value("lastName"), editor.value("about")], ["Alex", "Sample", "Made up for screenshots and tests"])
        fill(run, editor, ["lastName": "Example", "about": "New text"])
        try run.act()
        XCTAssertTrue(run.wait { run.page === profile })
        XCTAssertTrue(run.wait { text(profile, "person", "title") == "Alex Example" && text(profile, "person", "about") == "New text" })
    }

    func testAnEmptyNameOrALongBioIsNotSaved() throws {
        let run = try sample(), (_, editor) = try edit(run, own), limit = try XCTUnwrap(editor.value("data").fields?["aboutLimit"]?.asInt)
        let title = run.labels.person(run.peer(own))
        fill(run, editor, ["firstName": " "])
        try run.act()
        XCTAssertFalse(run.wait(0.6) { run.page !== editor })
        fill(run, editor, ["firstName": "Somebody", "about": .string(String(repeating: "x", count: limit + 1))])
        try run.act()
        XCTAssertEqual(try run.dialog()["text"].map { $0.contains(" \(limit) ") && $0.contains(" \(limit * 2) ") }, true)
        XCTAssertTrue(run.page === editor)
        XCTAssertEqual(run.labels.person(run.peer(own)), title)
    }

    func testSettingsOfferToEditTheProfile() throws {
        let run = try sample()
        _ = try run.open(club)
        run.pages?.section("headerEdit")
        XCTAssertTrue(run.wait { run.window.value("menu").asList?.first?.fields?["title"]?.asString == run.labels.text("EditAccount.Title") })
        _ = run.window.emitted?("menuPick", [0])
        XCTAssertEqual(try page(run, "data").value("lastName").asString, (run.peer(own) as? TelegramUser)?.lastName)
        try run.tap("page-close")
        XCTAssertTrue(run.wait { run.page == nil })
    }

    func testAUsernameIsCheckedBeforeItIsSaved() throws {
        let run = try sample(), (profile, editor) = try edit(run, own), names = try follow(run, editor, "username", "usernames")
        XCTAssertTrue(run.wait { names.value("seeded") == true })
        XCTAssertEqual(run.shown("page")?["title"]?.asString, run.labels.text("Telegram.UsernameSettingsViewController"))
        XCTAssertEqual(run.button, ["title": .string(run.labels.text("Navigation.Done")), "enabled": false, "loading": false])
        for (wrong, reason) in [("abc", "tooShort"), ("1abcdef", "digitStart"), ("mira", "taken"), ("sample", "purchaseAvailable")] {
            name(run, names, wrong)
            XCTAssertTrue(run.wait { text(names, "check", "format") == reason || text(names, "check", "availability") == reason }, wrong)
            XCTAssertEqual(run.button["enabled"], false, wrong)
            try run.act()
            XCTAssertTrue(run.page === names)
        }
        name(run, names, "alex_made_up")
        XCTAssertTrue(run.wait { text(names, "check", "availability") == "available" })
        XCTAssertTrue(run.wait { run.button["enabled"] == true })
        try run.act()
        XCTAssertTrue(run.wait { run.page === editor && run.peer(own)?.addressName == "alex_made_up" })
        XCTAssertEqual(run.button["title"], .string(run.labels.text("Navigation.Done")))
        try run.tap("page-close")
        XCTAssertTrue(run.wait { run.page === profile && text(profile, "person", "username") == "alex_made_up" })
    }

    func testAGroupKeepsItsNewTitleAndDescription() throws {
        let run = try sample(), (profile, editor) = try edit(run, club)
        XCTAssertEqual(run.shown("page")?["title"]?.asString, run.labels.text("PeerInfo.EditGroupTitle"))
        XCTAssertEqual(editor.value("link"), false)
        fill(run, editor, ["title": "  "])
        try run.act()
        XCTAssertFalse(run.wait(0.6) { run.page !== editor })
        fill(run, editor, ["title": " Kite Friends ", "about": ""])
        try run.act()
        XCTAssertTrue(run.wait { run.page === profile })
        XCTAssertTrue(run.wait { text(profile, "person", "title") == "Kite Friends" && text(profile, "person", "about") == "" })
    }

    func testAChannelLinkIsCheckedAndSaved() throws {
        let run = try sample(), (_, editor) = try edit(run, diary)
        XCTAssertEqual(run.shown("page")?["title"]?.asString, run.labels.text("PeerInfo.EditChannelTitle"))
        XCTAssertEqual(editor.value("link"), true)
        XCTAssertEqual(text(editor, "peer", "username"), "cloud_diary_sample")
        let link = try follow(run, editor, "link", "data")
        XCTAssertTrue(run.wait { text(link, "data", "addressName") == "cloud_diary_sample" })
        link.send("typed", ["mira"])
        XCTAssertTrue(run.wait { text(link, "rawCheck", "availability") == "taken" })
        XCTAssertEqual(run.button["enabled"], false)
        try run.act()
        XCTAssertFalse(run.wait(0.6) { run.page !== link })
        link.send("typed", ["cloud_diary_new"])
        XCTAssertTrue(run.wait { run.button["enabled"] == true })
        try run.act()
        XCTAssertTrue(run.wait { run.page === editor && run.peer(diary)?.addressName == "cloud_diary_new" })
    }

    private final class SlowProfiles: ClientProfiles {
        var asked: [(title: String?, about: String?, answer: Subscriber<Never, ClientFailure>)] = [], saves: [Subscriber<Never, ClientFailure>] = []

        func check(_ name: String, _ domain: AddressNameDomain) -> Signal<AddressNameValidationStatus, NoError> { .single(.availability(.available)) }
        func setName(_ name: String?, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { .fail(.text("UnknownError")) }
        func setActive(_ name: String, _ active: Bool, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { .never() }
        func reorder(_ names: [TelegramPeerUsername], _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { .never() }
        func setBirthday(_ birthday: TelegramBirthday?) -> Signal<Never, ClientFailure> { .fail(.text("Login.FloodWait")) }
        func setAccess(_ id: PeerId, _ access: ClientAccess) -> Signal<Never, ClientFailure> { .never() }
        func revokeLink(_ id: PeerId) -> Signal<Never, ClientFailure> { .never() }
        func published() -> Signal<[Peer], NoError> { .never() }

        func setProfile(first: String?, last: String?, about: String?) -> Signal<Never, ClientFailure> {
            Signal { subscriber in
                self.saves.append(subscriber)
                return EmptyDisposable
            }
        }

        func setInfo(_ id: PeerId, title: String?, about: String?) -> Signal<Never, ClientFailure> {
            Signal { subscriber in
                self.asked.append((title, about, subscriber))
                return EmptyDisposable
            }
        }
    }

    private func slowed(_ run: SampleProfile) throws -> SlowProfiles {
        let slow = SlowProfiles(), backend = try XCTUnwrap(run.backend)
        backend.editing = ClientEditing(run.account, engine: backend.engine, labels: run.labels, avatars: run.avatars, profiles: slow, birthdayRule: .single(nil))
        return slow
    }

    func testARefusedUsernameIsReported() throws {
        let run = try sample(), (_, editor) = try edit(run, own), names = try follow(run, editor, "username", "usernames")
        _ = try slowed(run)
        name(run, names, "alex_refused")
        XCTAssertTrue(run.wait { run.button["enabled"] == true })
        try run.act()
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("UnknownError"))
        XCTAssertNotEqual(run.peer(own)?.addressName, "alex_refused")
    }

    func testAnUpdateFromElsewhereKeepsTheDraft() throws {
        let run = try sample(), (_, editor) = try edit(run, club), id = club
        fill(run, editor, ["title": "My Draft"])
        let _ = run.account.postbox.transaction { transaction in transaction.updatePeerCachedData(peerIds: [id]) { ($1 as? CachedChannelData)?.withUpdatedAbout("Changed by another admin") ?? $1 } }.start()
        XCTAssertTrue(run.wait { editor.value("about") == "Changed by another admin" })
        XCTAssertEqual(editor.value("title"), "My Draft")
        try run.act()
        XCTAssertTrue(run.wait { run.page !== editor && run.labels.person(run.peer(id)) == "My Draft" })
    }

    func testAFailedSaveKeepsTheTextAndALateOneClosesNothing() throws {
        let run = try sample(), (profile, editor) = try edit(run, club), slow = try slowed(run), about = editor.value("about")
        fill(run, editor, ["title": "Another Name"])
        try run.act()
        XCTAssertTrue(run.wait { slow.asked.count == 1 })
        XCTAssertEqual([run.button["enabled"], run.button["loading"]], [false, true])
        try run.act()
        XCTAssertEqual(slow.asked.map(\.title), ["Another Name"])
        XCTAssertEqual(slow.asked.map(\.about), [nil])
        try XCTUnwrap(slow.asked.first).answer.putError(.text("UnknownError"))
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("UnknownError"))
        XCTAssertTrue(run.page === editor)
        XCTAssertEqual([editor.value("title"), editor.value("about")], ["Another Name", about])
        try run.act()
        XCTAssertTrue(run.wait { slow.asked.count == 2 })
        try run.tap("page-close")
        XCTAssertTrue(run.wait { run.page === profile })
        try XCTUnwrap(slow.asked.last).answer.putCompletion()
        XCTAssertFalse(run.wait(0.3) { run.page !== profile })
    }

    func testASaveThatEndsUnderAnotherPageLeavesBothUsable() throws {
        let run = try sample(), (_, editor) = try edit(run, own), slow = try slowed(run)
        fill(run, editor, ["lastName": "Later"])
        try run.act()
        XCTAssertTrue(run.wait { slow.saves.count == 1 && run.button["loading"] == true })
        let names = try follow(run, editor, "username", "usernames")
        try XCTUnwrap(slow.saves.first).putCompletion()
        XCTAssertFalse(run.wait(0.3) { run.page !== names })
        try run.tap("page-close")
        XCTAssertTrue(run.wait { run.page === editor })
        XCTAssertEqual([run.button["enabled"], run.button["loading"]], [true, false])
    }

    func testOnlyWebAddressesAreOpened() {
        let links = ["fragment.com/username/a", "https://example.org", "http://example.org", "file:///etc/passwd"]
        XCTAssertEqual(links.map(ClientLibraries.address), ["https://fragment.com/username/a", "https://example.org", nil, nil])
    }

    func testEveryWriteBecomesTheRightRequest() throws {
        final class Recorder: ClientProfiles {
            var asked: [String] = []

            private func note(_ text: String) -> Signal<Never, ClientFailure> {
                asked.append(text)
                return .complete()
            }

            private func place(_ domain: AddressNameDomain) -> String {
                if case let .peer(id) = domain { return String(id.id._internalGetInt64Value()) }
                return "own"
            }

            func check(_ name: String, _ domain: AddressNameDomain) -> Signal<AddressNameValidationStatus, NoError> { .never() }
            func setName(_ name: String?, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { note("name \(name ?? "-") \(place(domain))") }
            func setActive(_ name: String, _ active: Bool, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { note("active \(name) \(active) \(place(domain))") }
            func reorder(_ names: [TelegramPeerUsername], _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { note("order \(names.count) \(place(domain))") }
            func setProfile(first: String?, last: String?, about: String?) -> Signal<Never, ClientFailure> { note("profile \(first ?? "-") \(last ?? "-") \(about ?? "-")") }
            func setBirthday(_ birthday: TelegramBirthday?) -> Signal<Never, ClientFailure> { note("birthday " + (birthday.map { "\($0.day) \($0.month) \($0.year ?? 0)" } ?? "-")) }
            func setInfo(_ id: PeerId, title: String?, about: String?) -> Signal<Never, ClientFailure> { note("info") }
            func setAccess(_ id: PeerId, _ access: ClientAccess) -> Signal<Never, ClientFailure> { note("access " + [access.forwarding, access.joinToSend, access.approve].map { $0.map { $0 ? "1" : "0" } ?? "-" }.joined()) }
            func revokeLink(_ id: PeerId) -> Signal<Never, ClientFailure> { note("link \(id.id._internalGetInt64Value())") }
            func published() -> Signal<[Peer], NoError> { .never() }
        }
        let run = try sample(), recorder = Recorder(), editing = ClientEditing(run.account, engine: TelegramEngine(account: run.account), labels: run.labels, avatars: run.avatars, profiles: recorder, birthdayRule: .single(nil))
        let me = String(own.toInt64()), channel = String(diary.toInt64())
        func write(_ fields: LoomWriteRequest.Fields) -> [String] {
            recorder.asked = []
            var answers: [String] = []
            let _ = editing.write(fields)?.start(next: { answers.append($0 == .null ? "null" : $0.text) }, error: { _ in answers.append("failed") }, completed: { answers.append("done") })
            return recorder.asked + answers
        }
        XCTAssertEqual(write(.updateProfile(firstName: "A", lastName: nil, about: nil)), ["profile A - -", "null", "done"])
        XCTAssertEqual(write(.setBirthday(date: nil)), ["birthday -", "null", "done"])
        XCTAssertEqual(write(.setBirthday(date: 978_350_400)), ["birthday 1 1 2001", "null", "done"])
        XCTAssertEqual(write(.setUsernameActive(id: me, name: "a", active: true)) + write(.setUsernameActive(id: channel, name: "a", active: false)), ["active a true own", "null", "done", "active a false 10", "null", "done"])
        XCTAssertEqual(write(.reorderUsernames(id: channel, names: ["unknown"])), ["failed"])
        XCTAssertEqual(write(.setVisibility(id: channel, settings: LoomRecord(["address": "free_name", "forwarding": .null, "joinToSend": .null, "approve": .null]))), ["name free_name 10", "access ---", "null", "done"])
        XCTAssertEqual(write(.setVisibility(id: channel, settings: LoomRecord(["address": "", "forwarding": false, "joinToSend": "members", "approve": true]))), ["name - 10", "access 011", "null", "done"])
        XCTAssertEqual(write(.setVisibility(id: channel, settings: LoomRecord(["address": .null, "forwarding": true, "joinToSend": "everyone", "approve": false]))), ["access 100", "null", "done"])
        XCTAssertEqual(write(.revokePublicName(peerId: channel)), ["name - 10", "true", "done"])
        XCTAssertEqual(write(.revokeInviteLink(id: channel, link: "")), ["link 10", "null", "done"])
    }

    func testAProfileWithoutRightsHasNoEditButton() throws {
        let run = try sample(), profile = try run.open(SamplePeers.id(8, Namespaces.Peer.CloudChannel))
        XCTAssertTrue(run.wait { profile.value("person") != .null })
        XCTAssertEqual(run.button, [:])
        XCTAssertEqual(profile.value("bar"), .null)
    }

    func testChangePhoneIntroShowsFormattedPhoneAndMobileNotice() throws {
        let run = try sample(), (_, editor) = try edit(run, own)
        let phone = try XCTUnwrap((run.peer(own) as? TelegramUser)?.phone)
        editor.send("open", ["phone"])
        XCTAssertTrue(run.wait { run.modal?.value("ready") == true && run.shown("modal")?["title"]?.asString == ClientPhone.format("+" + phone) })
        let modal = try XCTUnwrap(run.modal)
        XCTAssertEqual(run.shown("modal")?["button"]?.asString, "")
        modal.send("button", ["next"])
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("ChangePhone.UseMobile"))
        run.pages?.closeModal()
        XCTAssertTrue(run.wait { run.modal == nil })
    }

    private func calendar(_ run: SampleProfile, _ editor: Screen) throws -> Screen {
        editor.send("open", ["birthday"])
        XCTAssertTrue(run.wait { run.modal.map { $0.value("displayYear") != .null } == true })
        return try XCTUnwrap(run.modal)
    }

    private func hasBirthday(_ editor: Screen, _ year: Int?) -> Bool {
        guard let shown = editor.value("data").fields?["birthday"] else { return false }
        let text = shown.asString ?? ""
        return year.map { text.contains(String($0)) } ?? text.isEmpty
    }

    func testABirthdayIsPickedAndRemoved() throws {
        let run = try sample(), (_, editor) = try edit(run, own)
        try calendar(run, editor).send("yearPicked", [2001])
        try run.tap("next")
        try run.tap("day.3")
        XCTAssertTrue(run.wait { run.modal == nil })
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("Birthday.Alert.Added"))
        XCTAssertTrue(run.wait { hasBirthday(editor, 2001) })
        XCTAssertEqual(try calendar(run, editor).value("displayYear"), 2001)
        run.pages?.closeModal()
        XCTAssertTrue(run.wait { run.modal == nil })
        XCTAssertTrue(hasBirthday(editor, 2001))
        editor.send("open", ["birthday_remove"])
        XCTAssertTrue(run.wait { hasBirthday(editor, nil) })
    }

    func testARefusedBirthdayIsReported() throws {
        let run = try sample(), (_, editor) = try edit(run, own)
        _ = try slowed(run)
        editor.send("birthdayPicked", [978_350_400])
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("Login.FloodWait"))
    }

    func testABirthdayKeepsItsDayWithAndWithoutAYear() throws {
        for birthday in [TelegramBirthday(day: 29, month: 2, year: nil), TelegramBirthday(day: 31, month: 12, year: 1960), TelegramBirthday(day: 1, month: 1, year: 2001)] {
            XCTAssertEqual(TelegramBirthday(picked: Int(try XCTUnwrap(birthday.start).timeIntervalSince1970)), birthday)
        }
    }

    func testLoggingOutOffersToChangeTheNumber() throws {
        let run = try sample()
        _ = try run.open(own)
        run.pages?.section("headerLogout")
        XCTAssertTrue(run.wait { run.modal != nil })
        let logout = try XCTUnwrap(run.modal)
        try run.tap("changePhoneNumber")
        XCTAssertTrue(run.wait { run.modal !== logout && run.modal?.value("ready") == true })
        run.pages?.closeModal()
        XCTAssertTrue(run.wait { run.modal == nil })
    }

    func testEveryAnswerAboutANameIsPassedOn() {
        let formats: [(AddressNameFormatError, String)] = [(.startsWithUnderscore, "underscoreStart"), (.endsWithUnderscore, "underscoreEnd"), (.startsWithDigit, "digitStart"), (.tooShort, "tooShort"), (.invalidCharacters, "invalidCharacters")]
        for (error, name) in formats { XCTAssertEqual(ClientEditing.check(.invalidFormat(error), "a"), ["username": "a", "kind": "invalidFormat", "format": .string(name)]) }
        for (answer, name) in [(.available, "available"), (.invalid, "invalid"), (.taken, "taken"), (.purchaseAvailable, "purchaseAvailable")] as [(AddressNameAvailability, String)] {
            XCTAssertEqual(ClientEditing.check(.availability(answer), "a"), ["username": "a", "kind": "availability", "availability": .string(name)])
        }
        XCTAssertEqual(ClientEditing.check(.checking, "a"), ["username": "a", "kind": "checking"])
    }
}
