import LoomCore
import Postbox
import SwiftSignalKit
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
    private typealias Listed = [PeerId: SelectivePrivacyPeer]
    private let everyone = SelectivePrivacySettings.enableEveryone(disableFor: [:])

    private func id(_ number: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(number)) }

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

    private func changes(_ edit: PrivacyRuleEdit, _ picked: [String: Value] = [:], now: GlobalPrivacySettings? = nil) throws -> PrivacyRuleChanges {
        var selection = try XCTUnwrap(edit.record(premium: true, phone: nil, hasBirthday: false).record?["initial"]?.record)
        for (name, value) in picked { selection[name] = value }
        return edit.changes(selection, now: now)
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
        XCTAssertEqual(try changes(edit), PrivacyRuleChanges(calls: contacts([:], listed(9))))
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
        XCTAssertEqual(try changes(edit(.presence), ["hideReadTime": true], now: now), PrivacyRuleChanges(global: expected))
        expected = now
        (expected.disallowedGifts, expected.displayGiftButton) = ([.unique, .channel], false)
        XCTAssertEqual(try changes(edit(.gifts), ["gifts": ["unique": true, "channel": true], "showGiftButton": false], now: now), PrivacyRuleChanges(global: expected))
        XCTAssertEqual(try changes(edit(.phoneNumber), ["discovery": false]), PrivacyRuleChanges(discovery: false))
        XCTAssertTrue(try changes(edit(.bio), ["hideReadTime": true, "discovery": false, "gifts": ["unique": true]], now: now).isEmpty)
    }

    func testSavingAPageKeepsTheArchiveSwitchFlippedAfterItsSettingsWereRead() throws {
        initializeAccountManagement()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), done = expectation(description: "changes")
        defer { try? FileManager.default.removeItem(at: root) }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        var stored = global, sent: PrivacyRuleChanges?
        stored.automaticallyArchiveAndMuteNonContacts.toggle()
        let now = stored, page = edit(.presence)
        let request = (openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false,
                                   isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true) |> mapToSignal { result -> Signal<PrivacyRuleChanges, NoError> in
            guard case let .postbox(postbox) = result else { return .complete() }
            let opened = combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize())
            return opened |> mapToSignal { _ in postbox.transaction { $0.updatePreferencesEntry(key: PreferencesKeys.globalPrivacySettings) { _ in PreferencesEntry(now) } } }
            |> mapToSignal { _ in page.changes(["hideReadTime": true], in: TelegramEngine.EngineData(accountPeerId: self.id(1), postbox: postbox)) }
        }).start(next: {
            sent = $0
            done.fulfill()
        })
        wait(for: [done], timeout: 10)
        request.dispose()
        stored.hideReadTime = true
        XCTAssertEqual(sent, PrivacyRuleChanges(global: stored))
    }

    func testDirectCallsNeverCarryPremiumUsersOrMiniApps() {
        let calls = PrivacyRule(nobody(listed(1), friends: true, premium: true, bots: true), p2p: true)
        XCTAssertEqual(calls.settings(.nobody), nobody(listed(1), friends: true))
        XCTAssertEqual(SelectivePrivacySettingsKind.allCases.filter(\.callSettings), [.voiceCalls, .voiceMessages, .gifts, .savedMusic])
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
        let rule: Value = ["mode": "contacts", "allowed": [1], "denied": [1, 1], "premium": true]
        for kind in SelectivePrivacySettingsKind.allCases { XCTAssertEqual(summary[kind.rawValue], rule) }
        let contacts: Value = ["mode": "contacts", "price": 0, "nanos": 0], everyone: Value = ["mode": "everyone", "price": 0, "nanos": 0], paid: Value = ["mode": "paid", "price": 25, "nanos": 0]
        XCTAssertEqual(summary["messages"], contacts)
        XCTAssertEqual([.everybody, .paidMessages(StarsAmount(value: 25, nanos: 0))].map { (mode: GlobalPrivacySettings.NonContactChatsPrivacy) in mode.loomSelection }, [everyone, paid])
    }

    func testFeeExceptionsAreSentWhenTheyDiffer() {
        var fees = PrivacyFeeExceptions(contacts(listed(1)))
        XCTAssertNil(fees.settings)
        fees.peers = listed(1, 2)
        XCTAssertEqual(fees.settings, contacts(listed(1, 2)))
        XCTAssertEqual(PrivacyFeeExceptions(nobody(listed(1))).peers, [:])
    }
}
