import LoomCore
import LoomTelegram
@testable import PrivacySecurityFixture

func privacysecurityExamples() -> [ScreenExample] {
    let zero = [1: SelectivePrivacyPeer(userCount: 0)]
    let one = [1: SelectivePrivacyPeer(userCount: 1)]
    let many = [1: SelectivePrivacyPeer(userCount: 21), 2: SelectivePrivacyPeer(userCount: 3)]
    let rules: [SelectivePrivacySettings] = [
        .disableEveryone([:], false, false, false), .disableEveryone([:], false, true, false),
        .disableEveryone(zero, true, true, true), .disableEveryone(many, false, false, false),
        .enableEveryone([:]), .enableEveryone(one),
        .enableContacts(many, one, true, false), .enableContacts(one, [:], true, false),
        .enableContacts([:], zero, true, false), .enableContacts([:], [:], true, false),
        .enableContacts(zero, [:], false, true),
    ]
    let intervals: [Int32] = [-1, 0, 1, 59, 60, 3599, 3600, 86399, 86400, 604799, 604800, 2591999, 2592000, 31103999, 31104000, 31536000, .max]
    let initial = ["initial-unknown", "initial-cached", "live-loading"]
    let examples: [ScreenExample] = (0..<(intervals.count + initial.count)).map { i in
        let index = max(0, i - 3)
        let duration = intervals[index]
        let fee: GlobalPrivacySettings.NonContactChatsPrivacy = i % 3 == 0 ? .everybody : i % 3 == 1 ? .requirePremium : .paidMessages(StarsAmount(value: Int64(FixtureDomain.pluralCounts[i % 5])))
        func rule(_ offset: Int) -> SelectivePrivacySettings { rules[(index + offset) % rules.count] }
        let privacy = AccountPrivacySettings(phoneNumber: rule(0), presence: rule(1), groupInvitations: rule(2),
            voiceCalls: rule(3), profilePhoto: rule(4), bio: rule(5), giftsAutoSave: rule(6), birthday: rule(7),
            savedMusic: rule(8), forwards: rule(9), voiceMessages: rule(10), globalSettings: .init(nonContactChatsPrivacy: fee),
            messageAutoremoveTimeout: i % 2 == 0 ? nil : duration, accountRemovalTimeout: duration)
        let email: String? = [nil, "", "one@example.test", "not confirmed", String(repeating: "long", count: 48) + "@example.test", FixtureDomain.strings[3] + "@example.test"][i % 6]
        let events: [String: [Value]] = ["appear": [], "reappear": [], "changeEmail": [], "suggestionsOff": [], "clearDraftsConfirmed": [], "accountTimeoutPicked": [2592000]]
        let name = i < initial.count ? initial[i] : "interval-\(duration)"
        return ScreenExample(name: name, state: ["focus": i % 2 == 0 ? "loginEmail" : ""], events: events) { log in
            let libs = LoomLibraries(LoomTelegramLibraries.declarations)
            libs.implementSource("privacySecurity.state") { _, _, update in
                appAppearance.languageCode = log.environment.loomLocale.identifier
                var flags: [String: Any] = ["settings_display_passkeys": i % 4 != 0]
                if i % 4 < 2 { flags["ios_display_passkeys"] = false }
                if i % 3 == 0 { flags["dev"] = 1.0 }
                let context = FixtureContext(myPeer: TelegramUser(phone: i % 6 == 0 && i % 4 != 0 ? "712" : nil), debug: i % 7 == 0, appConfiguration: .init(data: flags))
                let model = i == 0 || i == 2 ? nil : privacy
                let twoStep: TwoStepVeriticationAccessConfiguration? = [nil, .set, .notSet][i % 3]
                let live = i >= 2
                let content: ContentSettingsConfiguration? = i % 4 == 0 ? nil : .init(canAdjustSensitiveContent: i % 4 != 1, sensitiveContentEnabled: i % 3 == 0)
                let globalOverride: Int32? = i % 2 == 0 ? duration : nil
                let accountOverride: Int32? = i % 3 == 0 ? 15552000 : nil
                let keys: [TelegramPasskey]? = [nil, [], [.init()], [.init(), .init()]][(i / 2) % 4]
                let preview: Bool? = [nil, false, true][i % 3]
                let sensitive: Bool? = [nil, true, false][i % 3]
                let recent: RecentPeers = i % 2 == 0 ? .disabled : .peers
                if i % 2 == 0 {
                    update(Store(context: context, initialSettings: model, twoStepCurrent: twoStep, loginEmailCurrent: email).sample(
                        live: live, timeouts: .init(account: accountOverride, global: globalOverride), content: content, webSessions: true,
                        recentPeers: recent, hasPasscode: true, blocked: i, passkeys: keys, secretPreview: preview, sensitive: sensitive))
                } else {
                    update(AppStore(context: context, initialSettings: model, twoStepCurrent: twoStep, loginEmailCurrent: email).sample(
                        live: live, timeouts: .init(account: accountOverride, global: globalOverride), content: content, webSessions: false,
                        recentPeers: recent, hasPasscode: false, blocked: nil, passkeys: keys, secretPreview: preview, sensitive: sensitive))
                }
                return {}
            }
            return libs
        }
    }
    let beforeData = ScreenExample(name: "before-source") { _ in
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("privacySecurity.state") { _, _, _ in {} }
        return libraries
    }
    return [beforeData] + examples
}
