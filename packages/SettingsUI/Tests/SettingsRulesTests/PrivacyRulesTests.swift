import LoomCore
import TelegramCore
import XCTest
@testable import SettingsRules

extension Value {
    var record: LoomRecord? {
        guard case let .record(record) = self else { return nil }
        return record
    }
}

final class PrivacyRulesTests: XCTestCase {
    private typealias Listed = [EnginePeer.Id: SelectivePrivacyPeer]
    private let everyone = SelectivePrivacySettings.enableEveryone(disableFor: [:])

    private func id(_ number: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(number)) }

    private func listed(_ numbers: Int64...) -> Listed {
        Dictionary(uniqueKeysWithValues: numbers.map { number in
            let user = TelegramUser(id: id(number), accessHash: nil, firstName: "Person \(number)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                                    nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            return (user.id, SelectivePrivacyPeer(peer: user, participantCount: nil))
        })
    }

    private func contacts(_ allowed: Listed = [:], _ denied: Listed = [:], premium: Bool = false, bots: Bool = false) -> SelectivePrivacySettings {
        .enableContacts(enableFor: allowed, disableFor: denied, enableForPremium: premium, enableForBots: bots)
    }

    private func nobody(_ allowed: Listed = [:], friends: Bool = false, premium: Bool = false, bots: Bool = false) -> SelectivePrivacySettings {
        .disableEveryone(enableFor: allowed, enableForCloseFriends: friends, enableForPremium: premium, enableForBots: bots)
    }

    private var global: GlobalPrivacySettings {
        GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: false, keepArchivedFolders: false, hideReadTime: false, nonContactChatsPrivacy: .requirePremium, disallowedGifts: [.limited, .channel], displayGiftButton: true)
    }

    private func settings(_ rule: SelectivePrivacySettings, calls: SelectivePrivacySettings, discovery: Bool = true) -> AccountPrivacySettings {
        AccountPrivacySettings(presence: rule, groupInvitations: rule, voiceCalls: rule, voiceCallsP2P: calls, profilePhoto: rule, forwards: rule, phoneNumber: rule, phoneDiscoveryEnabled: discovery, voiceMessages: rule, bio: rule, birthday: rule,
                               giftsAutoSave: rule, noPaidMessages: everyone, savedMusic: rule, globalSettings: global, accountRemovalTimeout: 0, messageAutoremoveTimeout: nil)
    }

    private func edit(_ kind: SelectivePrivacySettingsKind, _ rule: SelectivePrivacySettings? = nil) -> PrivacyRuleEdit {
        PrivacyRuleEdit(PrivacyRuleInput(shortcut: kind, settings: settings(rule ?? contacts(listed(6), listed(3, 4)), calls: contacts())))
    }

    private func changes(_ edit: PrivacyRuleEdit, _ picked: [String: Value] = [:], now: AccountPrivacySettings? = nil, global: GlobalPrivacySettings? = nil) throws -> PrivacyRuleChanges {
        var selection = try XCTUnwrap(edit.record(premium: true, phone: nil, hasBirthday: false).record?["initial"]?.record)
        for (name, value) in picked { selection[name] = value }
        return edit.changes(selection, now: now, global: global)
    }

    func testEveryKindChangesItsOwnRuleOnly() {
        let saved = settings(everyone, calls: everyone)
        for kind in SelectivePrivacySettingsKind.allCases {
            var changed = saved
            changed.apply(PrivacyRuleChanges(settings: nobody()), to: kind)
            let names = zip(Mirror(reflecting: saved).children, Mirror(reflecting: changed).children).compactMap { old, new in "\(old.value)" == "\(new.value)" ? nil : new.label }
            XCTAssertEqual(names, [kind == .gifts ? "giftsAutoSave" : kind.rawValue])
            XCTAssertEqual("\(kind.update)", names.first)
        }
    }

    func testAnUntouchedPageSendsNothing() throws {
        for kind in SelectivePrivacySettingsKind.allCases {
            for rule in [everyone, contacts(listed(1), listed(2), premium: true, bots: true), nobody(listed(1), friends: true, premium: true, bots: true)] {
                XCTAssertTrue(try changes(edit(kind, rule)).isEmpty, kind.rawValue)
            }
        }
    }

    func testAPersonIsInOneListOnlyAndTheModeDecidesWhatIsSent() throws {
        var edit = edit(.presence)
        edit.set("disable", listed(4, 6))
        XCTAssertEqual(edit.peers("enable"), [:])
        XCTAssertEqual(try changes(edit), PrivacyRuleChanges(settings: contacts([:], listed(4, 6))))
        edit.set("enable", listed(4, 8))
        XCTAssertEqual(edit.peers("disable"), listed(6))
        XCTAssertEqual(try changes(edit), PrivacyRuleChanges(settings: contacts(listed(4, 8), listed(6))))
        XCTAssertEqual(try changes(edit, ["setting": "everybody"]).settings, .enableEveryone(disableFor: listed(6)))
        XCTAssertEqual(try changes(edit, ["setting": "nobody"]).settings, nobody(listed(4, 8)))
    }

    func testCallsHaveListsOfTheirOwnForDirectConnections() throws {
        var edit = edit(.voiceCalls)
        edit.set("p2p.disable", listed(9))
        XCTAssertEqual([edit.peers("disable"), edit.peers("p2p.disable")], [listed(3, 4), listed(9)])
        XCTAssertEqual(try changes(edit, now: settings(contacts(listed(6), listed(3, 4)), calls: contacts([:], listed(2)))), PrivacyRuleChanges(calls: contacts([:], listed(2, 9))))
        edit.set("p2p.enable", listed(9, 4))
        XCTAssertEqual(try changes(edit, ["p2p": "nobody"]).calls, nobody(listed(9, 4)))
        XCTAssertNil(self.edit(.bio).peers("p2p.enable"))
    }

    func testPremiumUsersAndMiniAppsBelongToOneAllowList() throws {
        var groups = edit(.groupInvitations, contacts(premium: true)), gifts = edit(.gifts, contacts(premium: true)), bio = edit(.bio, contacts(premium: true, bots: true))
        XCTAssertEqual([groups.premium("enable"), groups.premium("disable"), groups.bots("enable"), gifts.premium("enable"), gifts.bots("enable"), bio.premium("enable")], [true, nil, nil, nil, false, nil])
        groups.set("disable", listed(3))
        XCTAssertEqual(groups.premium("enable"), true)
        groups.set("enable", listed(4))
        XCTAssertEqual(try changes(groups), PrivacyRuleChanges(settings: contacts(listed(4), listed(3))))
        gifts.set("enable", [:], chosen: true)
        XCTAssertEqual(try changes(gifts), PrivacyRuleChanges(settings: contacts(premium: true, bots: true)))
        bio.set("enable", listed(4))
        XCTAssertEqual(try changes(bio), PrivacyRuleChanges(settings: contacts(listed(4), premium: true, bots: true)))
    }

    func testTheRestOfAPageIsSentOnItsOwnAndKeepsWhatChangedMeanwhile() throws {
        var now = global, expected: GlobalPrivacySettings
        now.keepArchivedFolders.toggle()
        expected = now
        expected.hideReadTime = true
        XCTAssertEqual(try changes(edit(.presence), ["hideReadTime": true], global: now), PrivacyRuleChanges(global: expected))
        expected = now
        (expected.disallowedGifts, expected.displayGiftButton) = ([.unique, .channel], false)
        XCTAssertEqual(try changes(edit(.gifts), ["gifts": ["unique": true, "channel": true], "showGiftButton": false], global: now), PrivacyRuleChanges(global: expected))
        XCTAssertEqual(try changes(edit(.phoneNumber), ["discovery": false]), PrivacyRuleChanges(discovery: false))
        XCTAssertTrue(try changes(edit(.bio), ["hideReadTime": true, "discovery": false, "gifts": ["unique": true]], global: now).isEmpty)
    }

    func testATypeOfGiftSwitchedElsewhereKeepsItsState() throws {
        var now = global
        now.disallowedGifts = [.limited, .premium]
        let picks: [(Value, TelegramDisallowedGifts)] = [
            (["limited": true, "channel": true], [.limited, .premium]), (["unique": true, "channel": true], [.premium, .unique]),
            (["limited": true], [.limited, .premium]), (["limited": true, "channel": true, "premium": true], [.limited, .premium])]
        for (gifts, refused) in picks {
            XCTAssertEqual(try changes(edit(.gifts), ["gifts": gifts], global: now).global?.disallowedGifts ?? now.disallowedGifts, refused)
        }
    }

    func testOnlyTheOwnChangesAreLaidOverWhatAnotherDeviceChanged() throws {
        func sent(_ opened: SelectivePrivacySettings, _ now: SelectivePrivacySettings, _ picked: [String: Value] = [:], _ list: String = "disable", _ people: Listed? = nil) throws -> SelectivePrivacySettings? {
            var edit = edit(.presence, opened)
            if let people { edit.set(list, people) }
            return try changes(edit, picked, now: settings(now, calls: contacts())).settings
        }
        let bob = listed(2), all = SelectivePrivacySettings.enableEveryone(disableFor: bob)
        XCTAssertEqual(try sent(everyone, all, [:], "disable", listed(1)), .enableEveryone(disableFor: listed(1, 2)))
        XCTAssertEqual(try sent(contacts([:], listed(1, 2)), contacts(listed(4), listed(1, 2, 3)), [:], "disable", bob), contacts(listed(4), listed(2, 3)))
        XCTAssertEqual(try sent(contacts([:], bob), contacts(bob), [:], "disable", listed(1, 2)), contacts(bob, listed(1)))
        XCTAssertEqual(try sent(contacts([:], listed(2, 3)), nobody(bob), ["setting": "everybody"]), .enableEveryone(disableFor: listed(3)))
        XCTAssertEqual(try sent(contacts(), contacts(listed(1, 2)), [:], "disable", listed(1)), contacts(bob, listed(1)))
        XCTAssertEqual(try sent(contacts(bob), contacts([:], bob), [:], "enable", listed(1)), contacts(listed(1), bob))
        XCTAssertEqual(try sent(everyone, all, ["setting": "contacts"]), contacts([:], bob))
        XCTAssertEqual(try sent(contacts(), nobody(friends: true), [:], "enable", bob), nobody(bob, friends: true))
        XCTAssertNil(try sent(everyone, nobody(bob)))
    }

    func testAChoiceAfterOneThatWasSentKeepsThePeopleOnBothLists() throws {
        var edit = edit(.presence, contacts(listed(1), listed(2), premium: true))
        for (choice, sent) in [("nobody", nobody(listed(1), premium: true)), ("everybody", .enableEveryone(disableFor: listed(2))), ("contacts", contacts(listed(1), listed(2), premium: true))] {
            let chosen = try changes(edit, ["setting": .string(choice)])
            XCTAssertEqual(chosen, PrivacyRuleChanges(settings: sent))
            edit.keep(chosen)
            XCTAssertTrue(try changes(edit, ["setting": .string(choice)]).isEmpty)
        }
    }

    func testDirectCallsNeverCarryPremiumUsersOrMiniApps() {
        let calls = PrivacyRule(nobody(listed(1), friends: true, premium: true, bots: true), p2p: true)
        XCTAssertEqual(calls.settings(.nobody), nobody(listed(1), friends: true))
    }

    func testAShortcutCarriesTheSavedCallDiscoveryAndGlobalSettings() {
        for discovery in [false, true] {
            let settings = settings(everyone, calls: nobody(), discovery: discovery)
            for kind in SelectivePrivacySettingsKind.allCases {
                let input = PrivacyRuleInput(shortcut: kind, settings: settings)
                XCTAssertEqual([input.current, input.calls], [everyone, kind == .voiceCalls ? nobody() : nil], kind.rawValue)
                XCTAssertEqual(input.discovery, kind == .phoneNumber ? discovery : nil, kind.rawValue)
                XCTAssertEqual(input.global, kind == .phoneNumber ? nil : global, kind.rawValue)
            }
        }
    }

    func testTheSummaryListsEveryRuleAndEveryMessageMode() throws {
        let summary = try XCTUnwrap(settings(contacts(listed(1), listed(2, 3), premium: true), calls: everyone).loomRecord.record)
        let rule: Value = ["mode": "contacts", "allowed": [1], "denied": [1, 1], "premium": true, "bots": false]
        for kind in SelectivePrivacySettingsKind.allCases { XCTAssertEqual(summary[kind.rawValue], rule) }
        XCTAssertEqual(settings(nobody(bots: true), calls: everyone).loomRecord.record?["gifts"], ["mode": "nobody", "allowed": [], "premium": false, "bots": true])
        XCTAssertEqual(settings(contacts(bots: true), calls: everyone).loomRecord.record?["gifts"], ["mode": "contacts", "allowed": [], "denied": [], "premium": false, "bots": true])
        let contacts: Value = ["mode": "contacts", "price": 0, "nanos": 0], everyone: Value = ["mode": "everyone", "price": 0, "nanos": 0], paid: Value = ["mode": "paid", "price": 25, "nanos": 0]
        XCTAssertEqual(summary["messages"], contacts)
        XCTAssertEqual([.everybody, .paidMessages(StarsAmount(value: 25, nanos: 0))].map { (mode: GlobalPrivacySettings.NonContactChatsPrivacy) in mode.loomSelection }, [everyone, paid])
    }

    func testOnlyTheOwnChangesOfTheFeeExceptionsAreSent() {
        var fees = PrivacyFeeExceptions(contacts(listed(1, 2)))
        XCTAssertNil(fees.settings(over: contacts(listed(1, 3))))
        fees.peers = listed(1, 4)
        XCTAssertEqual([listed(1, 2, 3), listed(1, 4), listed(2)].map { fees.settings(over: contacts($0)) }, [contacts(listed(1, 3, 4)), nil, contacts(listed(4))])
        fees.keep()
        fees.peers = listed(1)
        XCTAssertEqual(fees.settings(over: contacts(listed(1, 4))), contacts(listed(1)))
    }
}
