import AppAnalytics
import TelegramCore
import Postbox
import TelegramUtils
import XCTest
@testable import SettingsUI

final class SelectivePrivacyMappingTests: XCTestCase {
    func testRuleMetadata() {
        let rows: [(String, SelectivePrivacySettingsKind, AnalyticsScreen, AnalyticsFlows.SettingsPrivacyRule.Rule?, UpdateSelectiveAccountPrivacySettingsType)] = [
            ("presence", .presence, .settingsPrivacyLastSeen, .lastSeen, .presence),
            ("groupInvitations", .groupInvitations, .settingsPrivacyGroups, .groups, .groupInvitations),
            ("voiceCalls", .voiceCalls, .settingsPrivacyCalls, .calls, .voiceCalls),
            ("profilePhoto", .profilePhoto, .settingsPrivacyProfilePhoto, .profilePhoto, .profilePhoto),
            ("forwards", .forwards, .settingsPrivacyForwards, .forwards, .forwards),
            ("phoneNumber", .phoneNumber, .settingsPrivacyPhoneNumber, .phoneNumber, .phoneNumber),
            ("voiceMessages", .voiceMessages, .settingsPrivacyVoiceMessages, .voiceMessages, .voiceMessages),
            ("bio", .bio, .settingsPrivacyBio, .bio, .bio),
            ("birthday", .birthday, .settingsPrivacyBirthday, .birthday, .birthday),
            ("gifts", .gifts, .settingsPrivacyGifts, .gifts, .giftsAutoSave),
            ("savedMusic", .savedMusic, .settingsPrivacySavedMusic, nil, .savedMusic),
        ]
        for (name, kind, screen, rule, updateType) in rows {
            let descriptor = PrivacyRuleDraft.descriptor(kind)
            XCTAssertEqual(descriptor.screen, screen)
            XCTAssertEqual(descriptor.rule, rule)
            XCTAssertEqual(descriptor.update, updateType)
            XCTAssertEqual(kind.rawValue, name)
            XCTAssertEqual(SelectivePrivacySettingsKind(rawValue: name), kind)
        }
        XCTAssertNil(SelectivePrivacySettingsKind(rawValue: "messages"))
    }

    func testRuleRoundTripKeepsExceptionsSeparateFromCallPrivacy() {
        let peer = TelegramFilterCategory(category: .premiumUsers)
        let peers = [peer.id: SelectivePrivacyPeer(peer: peer, participantCount: 3)]
        let settings: [SelectivePrivacySettings] = [
            .enableEveryone(disableFor: peers),
            .enableContacts(enableFor: peers, disableFor: [:], enableForPremium: true, enableForBots: true),
            .disableEveryone(enableFor: peers, enableForCloseFriends: true, enableForPremium: true, enableForBots: true)
        ]
        for value in settings {
            let rule = PrivacyRuleDraft.Rule(value)
            XCTAssertEqual(rule.settings(rule.mode), value)
        }
        let calls = PrivacyRuleDraft.Rule(settings[2], p2p: true)
        XCTAssertEqual(calls.settings(.nobody), .disableEveryone(enableFor: peers, enableForCloseFriends: true, enableForPremium: false, enableForBots: false))
    }

    func testP2PReadAndWritePolicies() {
        let read = ["voiceCalls", "voiceMessages", "gifts", "savedMusic"]
        let write = read + ["bio", "birthday"]
        for name in write + ["presence", "groupInvitations", "profilePhoto", "forwards", "phoneNumber"] {
            XCTAssertEqual(SelectivePrivacySettingsKind(rawValue: name)?.callSettings, read.contains(name), name)
            XCTAssertEqual(SelectivePrivacySettingsKind(rawValue: name)?.updatesP2P, write.contains(name), name)
        }
    }

    func testSettingChangesPreserveAnalyticsKeysAndValues() {
        let settings: [(SelectivePrivacySettingsKind, AnalyticsSetting?)] = [
            (.presence, .privacyLastSeen), (.groupInvitations, .privacyGroups), (.voiceCalls, .privacyCalls),
            (.profilePhoto, .privacyProfilePhoto), (.forwards, .privacyForwards), (.phoneNumber, .privacyPhoneNumber),
            (.voiceMessages, .privacyVoiceMessages), (.bio, nil), (.birthday, nil), (.gifts, nil), (.savedMusic, nil),
        ]
        let modes: [(PrivacyRuleDraft.Mode, String)] = [
            (.everybody, "everybody"), (.contacts, "contacts"), (.nobody, "nobody"),
        ]
        for (kind, setting) in settings {
            for (mode, value) in modes {
                let change = PrivacyRuleDraft.analyticsSettingChange(kind: kind, mode: mode)
                XCTAssertEqual(change?.setting, setting)
                XCTAssertEqual(change?.value, setting.map { _ in value })
            }
        }
    }

    func testKeyPathsSelectTheIntendedPrivacyRule() {
        let paths: [String: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings>] = [
            "presence": \.presence, "groupInvitations": \.groupInvitations, "voiceCalls": \.voiceCalls,
            "profilePhoto": \.profilePhoto, "forwards": \.forwards, "phoneNumber": \.phoneNumber,
            "voiceMessages": \.voiceMessages, "bio": \.bio, "birthday": \.birthday, "gifts": \.giftsAutoSave,
            "savedMusic": \.savedMusic,
        ]
        for (name, path) in paths {
            XCTAssertEqual(SelectivePrivacySettingsKind(rawValue: name)?.path, path, name)
        }
    }

    func testShortcutInputCarriesTheSavedCallDiscoveryAndGlobalSettings() {
        let everyone = SelectivePrivacySettings.enableEveryone(disableFor: [:])
        let nobody = SelectivePrivacySettings.disableEveryone(enableFor: [:], enableForCloseFriends: false, enableForPremium: false, enableForBots: false)
        let global = GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: true, keepArchivedUnmuted: false, keepArchivedFolders: false, hideReadTime: true,
                                           nonContactChatsPrivacy: .requirePremium, disallowedGifts: [.limited, .channel], displayGiftButton: true)
        for discovery in [false, true] {
            let settings = AccountPrivacySettings(presence: everyone, groupInvitations: everyone, voiceCalls: everyone, voiceCallsP2P: nobody, profilePhoto: everyone, forwards: everyone,
                                                  phoneNumber: nobody, phoneDiscoveryEnabled: discovery, voiceMessages: everyone, bio: everyone, birthday: everyone, giftsAutoSave: nobody,
                                                  noPaidMessages: everyone, savedMusic: everyone, globalSettings: global, accountRemovalTimeout: 0, messageAutoremoveTimeout: nil)
            let rows: [(SelectivePrivacySettingsKind, SelectivePrivacySettings, SelectivePrivacySettings?, Bool?, GlobalPrivacySettings?)] = [
                (.gifts, nobody, nil, nil, global),
                (.phoneNumber, nobody, nil, discovery, nil),
                (.presence, everyone, nil, nil, global),
                (.voiceCalls, everyone, nobody, nil, global),
            ]
            for (kind, current, calls, discovery, global) in rows {
                let input = PrivacyRuleInput(shortcut: kind, settings: settings)
                XCTAssertEqual(input.current, current, kind.rawValue)
                XCTAssertEqual(input.calls, calls, kind.rawValue)
                XCTAssertEqual(input.discovery, discovery, kind.rawValue)
                XCTAssertEqual(input.global, global, kind.rawValue)
            }
        }
    }
}
