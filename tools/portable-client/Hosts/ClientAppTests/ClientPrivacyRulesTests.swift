@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientPrivacyRulesTests: XCTestCase {
    private typealias Draft = ClientRuleDraft
    private typealias Listed = [PeerId: SelectivePrivacyPeer]
    private let opened = ClientSample.privacy

    private func listed(_ numbers: Int64...) -> Listed { Dictionary(uniqueKeysWithValues: numbers.map { (SamplePeers.id($0), SelectivePrivacyPeer(peer: SamplePeers.user($0), participantCount: nil)) }) }

    private func draft(_ kind: String) throws -> Draft { try XCTUnwrap(Draft(kind, opened)) }

    private func contacts(_ allowed: Listed = [:], _ denied: Listed = [:], premium: Bool = false, bots: Bool = false) -> SelectivePrivacySettings {
        .enableContacts(enableFor: allowed, disableFor: denied, enableForPremium: premium, enableForBots: bots)
    }

    private func changes(_ draft: Draft, _ picked: [String: Value] = [:], now: GlobalPrivacySettings? = nil) throws -> [Draft.Change] {
        let initial = try XCTUnwrap(draft.record(premium: true, phone: nil, hasBirthday: false).fields?["initial"]?.fields)
        return draft.changes(LoomRecord(initial.merging(picked) { $1 }), now: now ?? opened.globalSettings)
    }

    func testEveryRuleReadsAndSendsItsOwnSetting() {
        func different(_ settings: AccountPrivacySettings) -> [String] {
            zip(Mirror(reflecting: opened).children, Mirror(reflecting: settings).children).compactMap { old, new in
                guard let old = old.value as? SelectivePrivacySettings, let now = new.value as? SelectivePrivacySettings else { return nil }
                return old == now ? nil : new.label
            }
        }
        for (kind, rule) in Draft.rules.merging(["voiceCallsP2P": Draft.direct]) { $1 } {
            var settings = opened
            settings.apply(.rule(rule, .enableEveryone(disableFor: listed(9))))
            XCTAssertEqual(different(settings), [kind == "gifts" ? "giftsAutoSave" : kind])
            XCTAssertEqual("\(rule.type)", kind == "gifts" ? "giftsAutoSave" : kind)
        }
        XCTAssertEqual(Draft.rules.count, 11)
    }

    func testAnUntouchedRuleSendsNothing() throws {
        for kind in Draft.rules.keys { XCTAssertEqual(try changes(draft(kind)), [], kind) }
    }

    func testAPersonIsInOneListOnlyAndTheModeDecidesWhatIsSent() throws {
        var draft = try draft("presence")
        let rule = try XCTUnwrap(Draft.rules["presence"])
        XCTAssertEqual([Set(draft.peers("enable").keys), Set(draft.peers("disable").keys)], [[SamplePeers.id(6)], [SamplePeers.id(3), SamplePeers.id(4)]])
        draft.set("disable", listed(4, 6), chosen: false)
        XCTAssertEqual(draft.peers("enable"), [:])
        XCTAssertEqual(try changes(draft), [.rule(rule, contacts([:], listed(4, 6)))])
        draft.set("enable", listed(4, 8), chosen: false)
        XCTAssertEqual(draft.peers("disable"), listed(6))
        XCTAssertEqual(try changes(draft), [.rule(rule, contacts(listed(4, 8), listed(6)))])
        XCTAssertEqual(try changes(draft, ["setting": "everybody"]), [.rule(rule, .enableEveryone(disableFor: listed(6)))])
        XCTAssertEqual(try changes(draft, ["setting": "nobody"]), [.rule(rule, .disableEveryone(enableFor: listed(4, 8), enableForCloseFriends: false, enableForPremium: false, enableForBots: false))])
    }

    func testCallsHaveListsOfTheirOwnForDirectConnections() throws {
        var draft = try draft("voiceCalls")
        draft.set("p2p.disable", listed(3), chosen: false)
        XCTAssertEqual([draft.peers("disable"), draft.peers("p2p.disable")], [[:], listed(3)])
        XCTAssertEqual(try changes(draft), [.rule(Draft.direct, contacts([:], listed(3)))])
        draft.set("p2p.enable", listed(3, 4), chosen: false)
        XCTAssertEqual(try changes(draft, ["p2p": "nobody"]), [.rule(Draft.direct, .disableEveryone(enableFor: listed(3, 4), enableForCloseFriends: false, enableForPremium: false, enableForBots: false))])
        XCTAssertEqual(try self.draft("bio").peers("p2p.enable"), [:])
    }

    func testPremiumUsersAndMiniAppsBelongToOneAllowList() throws {
        var groups = try draft("groupInvitations"), gifts = try draft("gifts")
        XCTAssertEqual([groups.category("enable"), groups.category("disable"), gifts.category("enable"), try draft("bio").category("enable")], ["premiumUsers", nil, "miniApps", nil])
        XCTAssertEqual([groups.isChosen("enable"), groups.isChosen("disable"), gifts.isChosen("enable")], [true, false, false])
        groups.set("disable", listed(3), chosen: false)
        XCTAssertTrue(groups.isChosen("enable"))
        groups.set("enable", listed(4), chosen: false)
        XCTAssertEqual(try changes(groups), try [.rule(XCTUnwrap(Draft.rules["groupInvitations"]), contacts(listed(4), listed(3)))])
        gifts.set("enable", [:], chosen: true)
        XCTAssertEqual(try changes(gifts), try [.rule(XCTUnwrap(Draft.rules["gifts"]), contacts(bots: true))])
    }

    func testTheRestOfAPageIsSentOnItsOwn() throws {
        var now = opened.globalSettings, expected: GlobalPrivacySettings
        now.keepArchivedFolders.toggle()
        expected = now
        expected.hideReadTime = true
        XCTAssertEqual(try changes(draft("presence"), ["hideReadTime": true], now: now), [.global(expected)])
        expected = now
        (expected.disallowedGifts, expected.displayGiftButton) = ([.unique, .channel], true)
        XCTAssertEqual(try changes(draft("gifts"), ["gifts": ["unique": true, "channel": true], "showGiftButton": true], now: now), [.global(expected)])
        XCTAssertEqual(try changes(draft("phoneNumber"), ["discovery": false]), [.discovery(false)])
        XCTAssertEqual(try changes(draft("bio"), ["hideReadTime": true, "discovery": false, "gifts": ["unique": true]], now: now), [])
    }

    func testEveryRuleOpensAndClosesItsLists() throws {
        let sample = try SampleApp(self)
        try sample.open("privacy", "Privacy and Security")
        for (kind, title, lists) in [("phoneNumber", "Phone Number", 1), ("presence", "Last Seen & Online", 2), ("groupInvitations", "Groups & Channels", 2), ("voiceCalls", "Calls", 4), ("profilePhoto", "Profile Photos", 1), ("bio", "Bio", 1),
                                     ("gifts", "Gifts", 2), ("birthday", "Birthday", 2), ("savedMusic", "Saved Music", 1), ("forwards", "Forwarded Messages", 1), ("voiceMessages", "Voice Messages", 0)] {
            try sample.open(kind, title)
            let shown = ["disable", "enable", "p2p.disable", "p2p.enable"].filter(sample.shows)
            XCTAssertEqual(shown.count, lists, kind)
            for list in shown {
                try sample.tap(list)
                try sample.settle("list \(list) of \(kind)") { sample.shows("add") }
                try sample.back(title)
            }
            try sample.back("Privacy and Security")
        }
        try sample.leave()
    }

    func testPeopleArePickedRemovedAndSaved() throws {
        let sample = try SampleApp(self)
        try sample.open("privacy", "Privacy and Security")
        try sample.settle("summary") { sample.texts("presence") == ["Last Seen & Online", "My Contacts (-2, +1)"] }
        try sample.open("presence", "Last Seen & Online")
        try sample.settle("counts") { sample.texts("disable") == ["Never Share With", "2 users"] }
        try sample.open("disable", "Never Share With")
        XCTAssertTrue(sample.shows("Ada Park") && sample.shows("Tomas Berg"))
        try sample.sheet("add", "Never Share With", close: "modal-primary") {
            try sample.settle("chosen people") { sample.texts().filter { ["Ada", "Tomas"].contains($0) } == ["Ada", "Tomas"] }
            for name in ["Tomas Berg", "Design Review", "Oskar Holm"] { try sample.tap(name) }
        }
        try sample.settle("picked people") { sample.shows("Oskar Holm") && sample.shows("Design Review") && !sample.shows("Tomas Berg") }
        try sample.act("Edit")
        try sample.tap("icon.deleteItem")
        try sample.settle("removed person") { !sample.shows("Ada Park") }
        try sample.act("Done")
        try sample.back("Last Seen & Online")
        try sample.settle("new counts") { sample.texts("disable") == ["Never Share With", "7 users"] && sample.texts("enable").last == "Add Users" }
        try sample.back("Privacy and Security")
        try sample.settle("new summary") { sample.texts("presence") == ["Last Seen & Online", "My Contacts (-7)"] }
        try sample.open("groupInvitations", "Groups & Channels")
        try sample.open("enable", "Always Allow")
        try sample.sheet("add", "Always Allow", close: "modal-primary") { try sample.tap("Premium Users") }
        try sample.back("Groups & Channels")
        try sample.back("Privacy and Security")
        try sample.settle("summary without premium users") { sample.texts("groupInvitations") == ["Groups & Channels", "My Contacts (+1)"] }
    }
}
