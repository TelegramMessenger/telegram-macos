@testable import ClientApp
import Foundation
@testable import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientContactsTests: XCTestCase {
    private let mira = SamplePeers.id(2), tomas = SamplePeers.id(3), ada = SamplePeers.id(4), oskar = SamplePeers.id(6), sam = SamplePeers.id(9)
    private let sampleOrder = ["Mira Lindqvist", "Noor Haddad", "Ada Park", "Oskar Holm", "Tomas Berg"]

    override func tearDown() { LoomStandardLibrary.clockFactory = nil }

    private func opened() throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try show(sample) { !row(sample, mira).isEmpty }
        return sample
    }

    private func show(_ sample: SampleApp, _ done: () -> Bool) throws {
        try sample.tap("contacts-open")
        try sample.settle("contacts", done)
    }

    private func names(_ sample: SampleApp) -> [String] { sample.app.screens["contacts"]?.value("data").fields?["items"]?.asList?.compactMap { $0.fields?["title"]?.asString } ?? [] }

    private func row(_ sample: SampleApp, _ id: PeerId) -> [String] { sample.texts(String(id.toInt64())) }

    private func change(_ sample: SampleApp, _ work: @escaping (Transaction) -> Void) { let _ = sample.account.postbox.transaction(work).start() }

    private func fill(_ sample: SampleApp, _ fields: [(String, String)]) throws {
        for (field, text) in fields {
            try sample.tap(field)
            sample.type(text)
        }
    }

    func testTheListShowsContactsByWhoWasHereLastAndFollowsTheirPresence() throws {
        let sample = try opened()
        XCTAssertEqual(names(sample), sampleOrder)
        XCTAssertEqual(row(sample, mira), ["Mira Lindqvist", "online"])
        XCTAssertEqual(row(sample, ada), ["Ada Park", "last seen 5 minutes ago"])
        XCTAssertEqual(row(sample, oskar).last?.hasPrefix("last seen yesterday at "), true)
        XCTAssertEqual(row(sample, tomas), ["Tomas Berg", "last seen recently"])
        change(sample) { [tomas] in $0.updatePeerPresencesInternal(presences: [tomas: TelegramUserPresence(status: .present(until: .max), lastActivity: 0)], merge: { $1 }) }
        try sample.settle("Tomas first") { names(sample).first == "Tomas Berg" && row(sample, tomas) == ["Tomas Berg", "online"] }
    }

    func testContactsOpenBesideSettingsAndHideWithThem() throws {
        let sample = try SampleApp(self, opensSettings: false), buttons = ["contacts-open", "settings-open"]
        try sample.settle("both buttons") { buttons.allSatisfy(sample.shows) }
        try sample.tap("search")
        try sample.settle("search") { !buttons.contains(where: sample.shows) }
        try sample.tap("search-close")
        try show(sample) { !row(sample, mira).isEmpty && !buttons.contains(where: sample.shows) }
        try sample.tap("contacts-close")
        try sample.settle("the chats again") { buttons.allSatisfy(sample.shows) && sample.shows("chats") }
    }

    func testTheMinutesPassWhileTheListIsOpen() throws {
        var minutes: [UUID: () -> Bool] = [:]
        LoomStandardLibrary.clockFactory = { interval, _, fire in
            let id = UUID()
            if interval == 60_000 { minutes[id] = fire }
            return { minutes[id] = nil }
        }
        let sample = try opened()
        XCTAssertEqual(minutes.count, 1)
        minutes.values.forEach { _ = $0() }
        try sample.settle("a minute later") { row(sample, ada).last == "last seen 6 minutes ago" }
        try sample.tap("contacts-close")
        try sample.settle("no clock behind the chat list") { minutes.isEmpty && sample.shows("top") }
    }

    func testAPressOpensTheChatAndComesBackToItFromAPage() throws {
        let sample = try opened()
        try sample.tap(String(ada.toInt64()))
        try sample.settle("chat") { sample.app.window?.value("chat").fields?["title"] == "Ada Park" }
        XCTAssertEqual(sample.app.screens["contacts"]?.value("selection").asString, String(ada.toInt64()))
        try sample.open("chat-info", "Info")
        try sample.tap(String(ada.toInt64()))
        try sample.settle("chat below the page") { sample.page == nil }
        XCTAssertTrue(try XCTUnwrap(sample.app.screens["chats"]).send("open", [.string("chat-\(mira.toInt64())")]))
        try sample.settle("the row follows the chat") { sample.app.screens["contacts"]?.value("selection").asString == String(mira.toInt64()) }
    }

    func testAGroupWithTopicsTakesThePlaceOfTheContacts() throws {
        let sample = try opened(), forum = ClientSample.forum
        sample.app.main?.open(forum.id)
        try sample.settle("topics") { sample.place == forum.title && !sample.shows("contacts") }
        try sample.tap("topic-\(forum.id.toInt64())-3")
        try sample.settle("topic") { sample.history?.place.peerId == forum.id }
        try sample.tap("place-back")
        try show(sample) { sample.shows("chat-topics") && !row(sample, mira).isEmpty }
        try sample.tap("chat-topics")
        try sample.settle("topics again") { sample.place == forum.title && !sample.shows("contacts") }
    }

    func testAddContactNamesWhatIsWrongAndOpensTheNewChat() throws {
        let sample = try opened()
        try sample.tap("contact-add")
        try sample.settle("form") { sample.sheet == "Add Contact" && sample.app.screens["modal"]?.editing == true }
        sample.type("Sam")
        try sample.tap("modal-primary")
        try sample.settle("no number") { sample.shows("phone number can't be empty") }
        try fill(sample, [("phone", "+1 555 010 0999")])
        try sample.settle("no complaint while typing") { !sample.shows("phone number can't be empty") }
        try sample.tap("modal-primary")
        try sample.settle("unknown number") { sample.shows("The person with this phone number is not registered on Telegram yet.") }
        XCTAssertEqual(names(sample), sampleOrder)
        try fill(sample, [("note", "Met at the fair")])
        XCTAssertEqual(sample.app.screens["modal"]?.value("note"), "Met at the fair")
        XCTAssertEqual(sample.app.screens["modal"]?.value("noteEntities"), [])
        sample.app.screens["modal"]?.show(["phone": ""])
        try fill(sample, [("phone", "+1 555 010 0124")])
        try sample.tap("modal-primary")
        try sample.settle("new chat") { sample.sheet.isEmpty && sample.app.window?.value("chat").fields?["title"] == "Sam Sample" }
        try sample.settle("new row") { names(sample).contains("Sam Sample") }
    }

    func testAnEmptyListOffersToAddAContact() throws {
        let sample = try opened()
        XCTAssertFalse(sample.shows("contacts-empty"))
        change(sample) { $0.replaceContactPeerIds([]) }
        try sample.settle("no contacts") { sample.shows("contacts-empty") }
        try sample.tap("contacts-empty")
        try sample.settle("form") { sample.sheet == "Add Contact" }
        change(sample) { [mira] in $0.replaceContactPeerIds([mira]) }
        try sample.settle("one contact") { names(sample) == ["Mira Lindqvist"] && !sample.shows("contacts-empty") }
    }

    func testAnotherAccountShowsItsOwnContacts() throws {
        let sample = try SampleApp(self)
        change(sample) { $0.replaceContactPeerIds([]) }
        try sample.tap("settings-close")
        try show(sample) { sample.shows("contacts-empty") }
        XCTAssertEqual(sample.app.window?.emitted?("settings", []), true)
        try sample.tap("addAccount")
        try sample.settle("second account") { sample.app.window?.value("settings") == false && sample.app.screens["chats"] != nil }
        XCTAssertNil(sample.app.screens["contacts"])
        XCTAssertEqual(sample.app.window?.value("contacts"), .null)
        try show(sample) { !names(sample).isEmpty }
        XCTAssertEqual(names(sample), sampleOrder)
        XCTAssertFalse(sample.shows("contacts-empty"))
    }

    func testAMarkFollowsThePersonAndTheSelectedRow() throws {
        let sample = try opened(), avatars = ClientAvatars(try SamplePeers.labels(), pictures: ClientPictures(sample.account))
        func mark(_ flags: UserInfoFlags) throws -> [String?] {
            let user = SamplePeers.user(20, flags: flags), name = "peerStatus:\(user.id.toInt64())"
            _ = avatars.name(user)
            change(sample) {
                $0.updatePeersInternal([user]) { $1 }
                $0.replaceContactPeerIds([user.id])
            }
            try sample.settle("marked row") { sample.shows(name) }
            return [avatars.mark(name)?.name, avatars.mark(name + ":selected")?.name]
        }
        XCTAssertEqual(try mark(.isPremium), ["icon.peerPremium", "icon.peerPremiumActive"])
        XCTAssertEqual(try mark([.isPremium, .isVerified]), ["icon.peerVerified", "icon.peerVerifiedActive"])
        XCTAssertEqual(try mark([.isPremium, .isScam]), ["Mark.Scam", "Mark.Scam"])
        XCTAssertEqual(try mark(.isFake), ["Mark.Fake", "Mark.Fake"])
    }

    func testEveryPresenceKeepsItsTime() {
        func record(_ status: UserPresenceStatus) -> Value { ClientContacts.presence(EnginePeer.Presence(TelegramUserPresence(status: status, lastActivity: 70))) }
        XCTAssertEqual(record(.present(until: 90)), ["status": "online", "at": 90])
        XCTAssertEqual(record(.recently(isHidden: false)), ["status": "recently", "at": 70])
        XCTAssertEqual(record(.lastWeek(isHidden: false)), ["status": "lastWeek", "at": 70])
        XCTAssertEqual(record(.lastMonth(isHidden: true)), ["status": "lastMonth", "at": 0])
        XCTAssertEqual(record(.none).fields?["status"], "longAgo")
    }
}
