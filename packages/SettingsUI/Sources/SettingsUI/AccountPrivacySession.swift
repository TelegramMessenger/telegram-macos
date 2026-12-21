import CoreGraphics
import LoomAppKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

public final class AccountPrivacySession {
    public static func observe(_ call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard let session: AccountPrivacySession = call.ownerScreen?.hostObject("account.privacy") else { return {} }
        update(session.initialRecord())
        let disposable = session.state.start(next: update)
        return { disposable.dispose() }
    }

    public static func timeout(_ call: LoomCall, request: Signal<Void, NoError>) {
        let session: AccountPrivacySession? = call.ownerScreen?.hostObject("account.privacy")
        session?.timeoutDisposable.set(request.start())
    }

    public static func refresh(_ call: LoomCall) {
        let session: AccountPrivacySession? = call.ownerScreen?.hostObject("account.privacy")
        session?.refreshTwoStep()
    }

    public static func open(_ call: LoomCall, name: String) {
        guard let store: AccountPrivacySession = call.ownerScreen?.hostObject("account.privacy") else { return }
        let context = store.context
        let screen = call.ownerScreen
        let navigation: () -> LoomNavigationHost? = { [weak screen] in screen?.navigationController }
        switch name {
        case "twoStep": openSettingsTwoStep(store.twoStepCurrent, context: context, navigation: navigation)
        case "passkeys":
            if #available(macOS 12.0, *) {
                let source = screen?.loomView.map { LoomModalSource.element("passkeys", in: $0) } ?? .automatic
                LoomScreens.present("settings.privacy.passkeys", context: context, native: ["passkeys": store.passkeysCurrent], source: source)
            }
        case "hiddenChats": _ = LoomScreens.open("hiddenchats.phrase", context: context)
        case "globalTimer":
            store.whenLoaded(canPresent(screen, context)) { _ in
                LoomScreens.open("settings.autoremove", context: context, presentation: .push, navigation: navigation())
            }
        case "messages":
            store.whenLoaded(canPresent(screen, context)) { [weak store] info in
                guard let navigation = navigation() else { return }
                let updated: (SelectivePrivacySettings, GlobalPrivacySettings) -> Void = { peers, settings in
                    store?.apply { value in
                        (value.noPaidMessages, value.globalSettings) = (peers, settings)
                    }
                }
                LoomScreens.open("settings.privacy.messages", context: context, native: ["noPaidMessages": info.noPaidMessages, "globalSettings": info.globalSettings, "updated": updated], navigation: navigation)
            }
        default:
            guard let kind = SelectivePrivacySettingsKind(rawValue: name) else { return }
            store.whenLoaded(canPresent(screen, context)) { [weak store] info in
                guard let navigation = navigation() else { return }
                let input = PrivacyRuleInput(kind: kind, current: info[keyPath: kind.path], calls: kind.callSettings ? info.voiceCallsP2P : nil,
                                             discovery: kind == .phoneNumber ? info.phoneDiscoveryEnabled : nil, global: kind == .phoneNumber ? nil : info.globalSettings) { updated, p2p, phoneDiscoveryEnabled, globalSettings in
                    store?.apply { value in
                        value[keyPath: kind.path] = updated
                        if kind.updatesP2P, let p2p {
                            value.voiceCallsP2P = p2p
                        }
                        if kind == .phoneNumber, let phoneDiscoveryEnabled {
                            value.phoneDiscoveryEnabled = phoneDiscoveryEnabled
                        }
                        value.globalSettings = globalSettings ?? value.globalSettings
                    }
                }
                LoomScreens.open("settings.privacy.selective", context: context, native: ["rule": input], navigation: navigation)
            }
        }
    }

    private static func canPresent(_ screen: LoomScreenController?, _ context: any AccountContextProtocol) -> () -> Bool {
        return { [weak screen] in
            guard let screen, let navigation = screen.navigationController, navigation.controller === screen else { return false }
            guard let modal = navigation.modal else { return !LoomModals.has(in: context.window) }
            return !modal.isClosing && LoomModals.controllers(in: context.window).last === navigation
        }
    }

    private let privacySettings = Promise<AccountPrivacySettings?>()
    private var twoStepCurrent: TwoStepVeriticationAccessConfiguration?
    private var passkeysCurrent: [TelegramPasskey] = []

    private let context: any AccountContextProtocol
    private let initialSettings: AccountPrivacySettings?
    private let twoStep = Promise<TwoStepVeriticationAccessConfiguration?>()
    private let passkeys = Promise<[TelegramPasskey]?>(nil)
    private let loginEmail = Promise<String?>(nil)
    private let currentInfoDisposable = MetaDisposable()
    private let timeoutDisposable = MetaDisposable()
    private let applyDisposable = MetaDisposable()
    private let twoStepDisposable = MetaDisposable()
    private let passkeysDisposable = MetaDisposable()
    private let loginEmailDisposable = MetaDisposable()

    init(context: any AccountContextProtocol, initialSettings: AccountPrivacySettings?, twoStep: TwoStepVeriticationAccessConfiguration?) {
        self.context = context
        self.initialSettings = initialSettings
        self.twoStepCurrent = twoStep
        self.twoStep.set(.single(twoStep))
        self.privacySettings.set(.single(initialSettings) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        passkeysDisposable.set((context.engine.auth.passkeysData() |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.passkeysCurrent = value
            self?.passkeys.set(.single(value))
        }))
        let loginEmail = context.engine.auth.twoStepAuthData() |> map { data -> String? in data.loginEmailPattern } |> `catch` { _ -> Signal<String?, NoError> in .single(nil) }
        loginEmailDisposable.set((loginEmail |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.loginEmail.set(.single(value))
        }))
    }

    deinit {
        currentInfoDisposable.dispose()
        timeoutDisposable.dispose()
        applyDisposable.dispose()
        twoStepDisposable.dispose()
        passkeysDisposable.dispose()
        loginEmailDisposable.dispose()
    }

    private func initialRecord() -> Value {
        Self.record(loaded: false, context: context, content: nil, privacy: initialSettings, webSessions: 0,
                    recentPeers: .disabled, twoStep: twoStepCurrent, hasPasscode: context.sharedContext.appEncryptionValue.hasPasscode(),
                    blocked: nil, loginEmail: nil, passkeys: nil)
    }

    private struct SecuritySummary: Encodable {
        let sessions: Int
        let firstPasskeyName: String?
    }

    private var state: Signal<Value, NoError> {
        let context = self.context
        let contentConfiguration: Signal<ContentSettingsConfiguration?, NoError> = .single(nil) |> then(contentSettingsConfiguration(network: context.account.network) |> map(Optional.init))
        let configuration = context.appConfiguration
        let passkeyOptions = Value.record([
            "iosDisplayPasskeys": .bool(configuration.data?["ios_display_passkeys"] != nil),
            "dev": (configuration.data?["dev"] as? Double).map(Value.double) ?? .null,
            "settingsDisplayPasskeys": .bool(configuration.getBoolValue("settings_display_passkeys", orElse: false)),
        ])
        let sessions = context.activeSessionsContext.state |> map { $0.sessions.count } |> distinctUntilChanged
        let webSessions: Signal<Int, NoError> = .single(0) |> then(context.webSessions.state |> map { $0.sessions.count } |> distinctUntilChanged)
        let blocked: Signal<Int?, NoError> = .single(nil) |> then(context.blockedPeersContext.state |> map { $0.totalCount } |> distinctUntilChanged)
        let account = combineLatest(queue: .mainQueue(), context.engine.peers.recentPeers(), twoStep.get(), context.sharedContext.accountManager.accessChallengeData(), blocked, loginEmail.get(), passkeys.get())
        return combineLatest(queue: .mainQueue(), contentConfiguration, appearanceSignal, privacySettings.get(), webSessions, account, sessions)
        |> map { content, _, privacy, webSessions, account, sessions -> Value in
            let (recentPeers, twoStep, passcode, blocked, loginEmail, passkeys) = account
            let hasPasscode: Bool
            switch passcode.data {
            case .none: hasPasscode = false
            default: hasPasscode = context.sharedContext.appEncryptionValue.hasPasscode()
            }
            return Self.record(loaded: true, context: context, content: content, privacy: privacy, webSessions: webSessions, recentPeers: recentPeers, twoStep: twoStep, hasPasscode: hasPasscode, blocked: blocked, loginEmail: loginEmail, passkeys: passkeys, passkeyOptions: passkeyOptions, sessions: sessions)
        }
    }

    private static func record(loaded: Bool, context: any AccountContextProtocol, content: ContentSettingsConfiguration?, privacy: AccountPrivacySettings?, webSessions: Int, recentPeers: RecentPeers, twoStep: TwoStepVeriticationAccessConfiguration?, hasPasscode: Bool, blocked: Int?, loginEmail: String?, passkeys: [TelegramPasskey]?, passkeyOptions: Value = .null, sessions: Int = 0) -> Value {
        let twoStepSet: Value = switch twoStep {
        case .some(.set): .bool(true)
        case .some(.notSet): .bool(false)
        case .none: .null
        }
        let recentPeersEnabled: Bool = switch recentPeers {
        case .disabled: false
        case .peers: true
        }
        #if APP_STORE
        let appStore = true
        #else
        let appStore = false
        #endif
        return .record([
            "loaded": .bool(loaded),
            "twoStepSet": twoStepSet,
            "appStore": .bool(appStore),
            "passkeyOptions": passkeyOptions,
            "security": (try? LoomValueEncoder.encode(SecuritySummary(sessions: sessions, firstPasskeyName: passkeys?.first?.name))) ?? .null,
            "passkeyCount": passkeys.map { .int($0.count) } ?? .null,
            "passcode": .bool(hasPasscode),
            "blocked": blocked.map(Value.int) ?? .null,
            "emailPattern": loginEmail.map(Value.string) ?? .null,
            "phonePrefix": (context.myPeer as? TelegramUser)?.phone?.first.map { .string(String($0)) } ?? .null,
            "languageCode": .string(appAppearance.languageCode),
            "debug": .bool(context.debug),
            "privacy": privacy.map(privacyRecord) ?? .null,
            "canAdjustSensitiveContent": content.map { .bool($0.canAdjustSensitiveContent) } ?? .null,
            "sensitiveContentEnabled": content.map { .bool($0.sensitiveContentEnabled) } ?? .null,
            "suggestions": .bool(recentPeersEnabled),
            "webSessions": .bool(webSessions > 0), "webSessionCount": .int(webSessions),
            "secretPreview": FastSettings.isSecretChatWebPreviewAvailable(for: context.account.id.int64).map(Value.bool) ?? .null,
        ])
    }

    private static func privacyRecord(_ privacy: AccountPrivacySettings) -> Value {
        .record([
            "messageAutoremoveTimeout": privacy.messageAutoremoveTimeout.map { .int(Int($0)) } ?? .null,
            "accountRemovalTimeout": .int(Int(privacy.accountRemovalTimeout)),
            "phoneNumber": rule(privacy.phoneNumber),
            "presence": rule(privacy.presence),
            "groupInvitations": rule(privacy.groupInvitations),
            "voiceCalls": rule(privacy.voiceCalls),
            "profilePhoto": rule(privacy.profilePhoto),
            "bio": rule(privacy.bio),
            "gifts": rule(privacy.giftsAutoSave),
            "birthday": rule(privacy.birthday),
            "savedMusic": rule(privacy.savedMusic),
            "forwards": rule(privacy.forwards),
            "voiceMessages": rule(privacy.voiceMessages),
            "messages": privacy.globalSettings.nonContactChatsPrivacy.loomSelection,
        ])
    }

    private static func rule(_ settings: SelectivePrivacySettings) -> Value {
        switch settings {
        case let .disableEveryone(allowed, _, premium, _):
            return .record(["mode": .string("nobody"), "allowed": selectivePrivacyPeerUsers(allowed), "premium": .bool(premium)])
        case let .enableEveryone(denied):
            return .record(["mode": .string("everybody"), "denied": selectivePrivacyPeerUsers(denied)])
        case let .enableContacts(allowed, denied, premium, _):
            return .record(["mode": .string("contacts"), "allowed": selectivePrivacyPeerUsers(allowed), "denied": selectivePrivacyPeerUsers(denied), "premium": .bool(premium)])
        }
    }

    private func refreshTwoStep() {
        let signal = context.engine.auth.twoStepVerificationConfiguration() |> map { TwoStepVeriticationAccessConfiguration(configuration: $0) } |> deliverOnMainQueue
        twoStepDisposable.set(signal.start(next: { [weak self] value in
            self?.twoStepCurrent = value
            self?.twoStep.set(.single(value))
        }))
    }

    private func whenLoaded(_ canPresent: @escaping () -> Bool, _ f: @escaping (AccountPrivacySettings) -> Void) {
        let signal = privacySettings.get() |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { value in
            if let value, canPresent() {
                f(value)
            }
        }))
    }

    private func apply(_ change: @escaping (inout AccountPrivacySettings) -> Void) {
        let current = privacySettings.get() |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue
        applyDisposable.set(current.start(next: { [weak self] value in
            guard var value else { return }
            change(&value)
            self?.privacySettings.set(.single(value))
        }))
    }
}

func selectivePrivacyPeerUsers(_ peers: [PeerId: SelectivePrivacyPeer]) -> Value {
    .list(peers.values.map { .int($0.userCount) })
}

public func removeUntilPrivacyAndSecurity(_ navigation: LoomNavigationHost) {
    navigation.removeUntil { ($0 as? LoomScreenController)?.screenId == "settings.privacy" }
}

public enum PrivacySecurityLoomImages {
    public static func named(_ presentation: TelegramPresentationTheme, flipRows: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
        let icons = presentation.icons
        let images: [String: () -> CGImage?] = [
            "icon.privacy.twoStep": { flipRows(icons[.privacySettings_twoStep]) },
            "icon.privacy.passcode": { flipRows(icons[.privacySettings_passcode]) },
            "icon.privacy.blocked": { flipRows(icons[.privacySettings_blocked]) },
            "icon.privacy.autoDelete": { flipRows(icons[.privacy_settings_autodelete]) },
        ]
        return images.mapValues { make in
            var image: CGImage?
            return {
                if image == nil { image = make() }
                return image
            }
        }
    }
}
