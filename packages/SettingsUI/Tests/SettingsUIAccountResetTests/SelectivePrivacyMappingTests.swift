import AppAnalytics
import TelegramCore
import XCTest
@testable import SettingsRules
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
            XCTAssertEqual(kind.update, updateType)
            XCTAssertEqual(kind.rawValue, name)
            XCTAssertEqual(SelectivePrivacySettingsKind(rawValue: name), kind)
        }
        XCTAssertNil(SelectivePrivacySettingsKind(rawValue: "messages"))
    }

    func testSettingChangesPreserveAnalyticsKeysAndValues() {
        let settings: [(SelectivePrivacySettingsKind, AnalyticsSetting?)] = [
            (.presence, .privacyLastSeen), (.groupInvitations, .privacyGroups), (.voiceCalls, .privacyCalls),
            (.profilePhoto, .privacyProfilePhoto), (.forwards, .privacyForwards), (.phoneNumber, .privacyPhoneNumber),
            (.voiceMessages, .privacyVoiceMessages), (.bio, nil), (.birthday, nil), (.gifts, nil), (.savedMusic, nil),
        ]
        let modes: [(PrivacyRule.Mode, String)] = [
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
}
