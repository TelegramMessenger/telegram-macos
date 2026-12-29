import ChatInputText
import ChatModeTypes
import FeatureNavigation
import HiddenChats
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import LockdownDialogs
import LoomCore
import LoomUI
import LoomTelegram
import LoomTelegramAPI
import SettingsRules
import TelegramEngineBackend

public final class AccountPrivacySession: LoomBoundLibrary, LoomPageBackend {
    public func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .privacyState else { return nil }
        emit(LoomAppDataUpdate(initialRecord()))
        return state.start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .openPrivacy(name): open(call, name: name)
        case .refreshTwoStep: refreshTwoStep()
        case let .setAccountTimeout(seconds):
            backend.privacyChanges.send(backend.engine.privacy.updateAccountRemovalTimeout(timeout: Int32(seconds)), as: "accountTimeout", for: ["accountTimeout"])
            context.privacyStore?.updatePrivacySettings { $0.accountRemovalTimeout = Int32(seconds) }
        case let .setSecretPreview(on): FastSettings.setSecretChatWebPreviewAvailable(for: context.account.id.int64, value: on)
        case let .setSuggestions(enabled): _ = (context.engine.peers.updateRecentPeersEnabled(enabled: enabled) |> then(enabled ? (context.engine.peers.managedUpdatedRecentPeers() |> take(1)) : Signal<Void, NoError>.complete())).start()
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { guard case .clearDrafts = write.fields else { return false }; backend.complete(call, context.engine.messages.clearCloudDraftsInteractively()); return true }

    private func open(_ call: LoomCall, name: String) {
        let context = self.context, screen = call.ownerScreen
        let navigation: () -> LoomNavigationHost? = { [weak screen] in screen?.navigationController }
        switch name {
        case "twoStep": openSettingsTwoStep(twoStepCurrent, context: context, navigation: navigation)
        case "passkeys":
            if #available(macOS 12.0, *) {
                let source = screen?.loomView.map { LoomModalSource.element("passkeys", in: $0) } ?? .automatic
                LoomScreens.present("settings.privacy.passkeys", context: context, native: ["passkeys": passkeysCurrent], source: source, onClose: { [weak self] in self?.reloadPasskeys() })
            }
        case "hiddenChats": _ = LoomScreens.open("hiddenchats.phrase", context: context, state: ["spaceActions": .bool(HiddenChatsContext.context(for: context.account).isPrivate)])
        case "globalTimer":
            whenLoaded(Self.canPresent(screen, context)) { _ in
                LoomScreens.open("settings.autoremove", context: context, presentation: .push, navigation: navigation())
            }
        case "messages":
            whenLoaded(Self.canPresent(screen, context)) { info in
                guard let navigation = navigation() else { return }
                LoomScreens.open("settings.privacy.messages", context: context, native: ["noPaidMessages": info.noPaidMessages, "globalSettings": info.globalSettings], navigation: navigation)
            }
        default:
            guard let kind = SelectivePrivacySettingsKind(rawValue: name) else { return }
            whenLoaded(Self.canPresent(screen, context)) { info in
                guard let navigation = navigation() else { return }
                LoomScreens.open("settings.privacy.selective", context: context, native: ["rule": PrivacyRuleInput(shortcut: kind, settings: info)], navigation: navigation)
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

    private var twoStepCurrent: TwoStepVeriticationAccessConfiguration?
    private var passkeysCurrent: [TelegramPasskey] = []

    private let context: any AccountContextProtocol
    private let initialSettings: AccountPrivacySettings?
    private let twoStep = Promise<TwoStepVeriticationAccessConfiguration?>()
    private let passkeys = Promise<[TelegramPasskey]?>(nil)
    private let loginEmail = Promise<String?>(nil)
    private let currentInfoDisposable = MetaDisposable()
    private let twoStepDisposable = MetaDisposable()
    private let passkeysDisposable = MetaDisposable()
    private let loginEmailDisposable = MetaDisposable()

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
        self.initialSettings = arguments.native("initialSettings")
        self.twoStepCurrent = arguments.native("twoStep")
        self.twoStep.set(.single(twoStepCurrent))
        context.privacyStore?.refreshPrivacy()
        reloadPasskeys()
    }

    deinit {
        currentInfoDisposable.dispose()
        twoStepDisposable.dispose()
        passkeysDisposable.dispose()
        loginEmailDisposable.dispose()
    }

    private func initialRecord() -> Value {
        Self.record(loaded: false, context: context, content: nil, privacy: initialSettings, webSessions: 0,
                    recentPeers: .disabled, twoStep: twoStepCurrent, hasPasscode: context.sharedContext.appEncryptionValue.hasPasscode(),
                    blocked: nil, loginEmail: nil, passkeys: nil)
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
        return combineLatest(queue: .mainQueue(), contentConfiguration, appearanceSignal, context.privacy, webSessions, account, sessions)
        |> map { content, _, privacy, webSessions, account, sessions -> Value in
            let (recentPeers, twoStep, passcode, blocked, loginEmail, passkeys) = account
            let hasPasscode = passcode.data.isLockable && context.sharedContext.appEncryptionValue.hasPasscode()
            return Self.record(loaded: true, context: context, content: content, privacy: privacy, webSessions: webSessions, recentPeers: recentPeers, twoStep: twoStep, hasPasscode: hasPasscode, blocked: blocked, loginEmail: loginEmail, passkeys: passkeys, passkeyOptions: passkeyOptions, sessions: sessions)
        }
    }

    private static func record(loaded: Bool, context: any AccountContextProtocol, content: ContentSettingsConfiguration?, privacy: AccountPrivacySettings?, webSessions: Int, recentPeers: RecentPeers, twoStep: TwoStepVeriticationAccessConfiguration?, hasPasscode: Bool, blocked: Int?, loginEmail: String?, passkeys: [TelegramPasskey]?, passkeyOptions: Value = .null, sessions: Int = 0) -> Value {
        let twoStepSet: Value = switch twoStep {
        case .some(.set): .bool(true)
        case .some(.notSet): .bool(false)
        case .none: .null
        }
        let recentPeersEnabled = if case .peers = recentPeers { true } else { false }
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
            "security": ["sessions": .int(sessions), "firstPasskeyName": passkeys?.first.map { .string($0.name) } ?? .null],
            "passkeyCount": passkeys.map { .int($0.count) } ?? .null,
            "passcode": .bool(hasPasscode),
            "blocked": blocked.map(Value.int) ?? .null,
            "emailPattern": loginEmail.map(Value.string) ?? .null,
            "phonePrefix": (context.myPeer as? TelegramUser)?.phone?.first.map { .string(String($0)) } ?? .null,
            "languageCode": .string(appAppearance.languageCode),
            "debug": .bool(context.debug),
            "privacy": privacy.map(\.loomRecord) ?? .null,
            "canAdjustSensitiveContent": content.map { .bool($0.canAdjustSensitiveContent) } ?? .null,
            "sensitiveContentEnabled": content.map { .bool($0.sensitiveContentEnabled) } ?? .null,
            "suggestions": .bool(recentPeersEnabled),
            "webSessions": .bool(webSessions > 0), "webSessionCount": .int(webSessions),
            "secretPreview": FastSettings.isSecretChatWebPreviewAvailable(for: context.account.id.int64).map(Value.bool) ?? .null,
        ] as LoomRecord)
    }

    private func refreshTwoStep() {
        let signal = context.engine.auth.twoStepVerificationConfiguration() |> map { TwoStepVeriticationAccessConfiguration(configuration: $0) } |> deliverOnMainQueue
        twoStepDisposable.set(signal.start(next: { [weak self] value in
            self?.twoStepCurrent = value
            self?.twoStep.set(.single(value))
        }))
        let loginEmail = context.engine.auth.twoStepAuthData() |> map { data -> String? in data.loginEmailPattern } |> `catch` { _ -> Signal<String?, NoError> in .complete() }
        loginEmailDisposable.set((loginEmail |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.loginEmail.set(.single(value))
        }))
    }

    private func reloadPasskeys() {
        passkeysDisposable.set((context.engine.auth.passkeysData() |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.passkeysCurrent = value
            self?.passkeys.set(.single(value))
        }))
    }

    private func whenLoaded(_ canPresent: @escaping () -> Bool, _ f: @escaping (AccountPrivacySettings) -> Void) {
        let signal = context.privacy |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { value in
            if let value, canPresent() {
                f(value)
            }
        }))
    }
}

public func removeUntilPrivacyAndSecurity(_ navigation: LoomNavigationHost) {
    navigation.removeUntil { ($0 as? LoomScreenController)?.screenId == "settings.privacy" }
}

final class PrivacyFollowUpPage: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard context.account === backend.engine.account else { return false }
        if case .deleteHiddenSpace = action.fields { if call.ownerScreen?.screenId == "hiddenchats.phrase", HiddenChatsContext.context(for: context.account).isPrivate { HiddenChatsEntry.shared.deleteCurrentSpace?(context.account) }; return true }
        guard case let .setDefaultTimer(seconds) = action.fields else { return false }
        if let timeout = Int32(exactly: seconds) { backend.privacyChanges.send(backend.engine.privacy.updateGlobalMessageRemovalTimeout(timeout: timeout == 0 ? nil : timeout), as: "globalTimer", for: ["globalTimer"]) }
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard context.account === backend.engine.account else { return false }
        let engine = backend.engine
        switch write.fields {
        case .hiddenSpaceOpen:
            call.reply(.bool(HiddenChatsContext.context(for: context.account).isPrivate))
        case .checkHiddenPhrase, .saveHiddenPhrase:
            let change: Bool? = if case let .saveHiddenPhrase(change) = write.fields { change } else { nil }
            if change != nil { call.waiveTimeout() }
            let done: (String) -> Void = { result in
                if change == nil { call.reply(.string(result)) } else if result == "ok" { call.reply() } else { call.fail(.string(result)) }
            }
            guard call.ownerScreen?.screenId == "hiddenchats.phrase" else { done("unavailable"); return true }
            let view = call.origin as? LoomView
            HiddenChatsEntry.shared.updatePhrase(account: context.account, phrase: view?.secretField("hiddenchats.phrase").text ?? "",
                                                 repeated: view?.secretField("hiddenchats.repeat").text ?? "", change: change, reply: done)
        case let .clearHistory(peerId, everyone):
            let forEveryone = everyone == true, window = context.window, clear = localizedString("PeerInfo.Confirm.Clear")
            backend.whenClearable(peerId, forEveryone: forEveryone, call) { id, title in
                confirmLockdownDestructiveAction(for: window, title: clear, information: title, action: clear) { authorized in
                    guard authorized else { return call.fail("denied") }
                    _ = engine.messages.clearHistoryInteractively(peerId: id, threadId: nil, type: forEveryone ? .forEveryone : .forLocalPeer).startStandalone()
                    call.reply()
                }
            }
        case let .applyTimer(seconds):
            guard let timeout = Int32(exactly: seconds) else { call.reply(false); return true }
            call.waiveTimeout()
            LoomScreens.present("share.modal", context: context, native: ["share": AutoremoveChats(context, timeout: timeout, call: call)], window: context.window)
        case .verifyAge:
            let bot = engine.data.get(TelegramEngine.EngineData.Item.Configuration.App()) |> castError(String.self) |> mapToSignal { config -> Signal<EnginePeer, String> in
                guard let name = config.data?["verify_age_bot_username"] as? String, !name.isEmpty else { return .fail("failed") }
                return engine.peers.resolvePeerByName(name: name, referrer: nil) |> castError(String.self) |> mapToSignal { result -> Signal<EnginePeer, String> in
                    switch result {
                    case .progress: return .complete()
                    case let .result(peer): return peer.map { .single($0) } ?? .fail("failed")
                    }
                }
            } |> take(1) |> deliverOnMainQueue
            call.onCancel(bot.start(next: { [context] peer in
                if AppActions.perform(.featureOpenMainMiniApp, context, peer) != nil { call.reply() } else { call.fail("failed") }
            }, error: { call.fail(.string($0)) }).dispose)
        default: return false
        }
        return true
    }
}

private final class AutoremoveChats: ShareChatPicker, ShareAutoDeletionPicker {
    private let call: LoomCall
    private var refused: [String] = []
    let autoDeletionTimeout: Int32

    init(_ context: any AccountContextProtocol, timeout: Int32, call: LoomCall) {
        (autoDeletionTimeout, self.call) = (timeout, call)
        super.init(context)
    }

    override var alwaysEnableDone: Bool { true }
    override var successText: String { refused.isEmpty ? super.successText : "" }
    override func perform(to peerIds: [EnginePeer.Id], threadId _: Int64?, comment _: ChatTextInputState? = nil, sendPaidMessageStars _: [EnginePeer.Id: StarsAmount] = [:]) -> Signal<Never, String> {
        let answers = peerIds.map { [engine = context.engine, me = context.peerId, autoDeletionTimeout] id -> Signal<String?, NoError> in
            engine.setAutoremove(autoDeletionTimeout, in: id) |> map { _ -> String? in } |> then(.single(nil)) |> `catch` { _ in
                engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> map { $0?._asPeer().chatTitle(for: me) ?? "" }
            }
        }
        return Signal { [self] picker in
            _ = combineLatest(queue: .mainQueue(), answers).start(next: { [self] in
                refused = $0.compactMap { $0 }
                picker.putCompletion()
                call.reply(.bool(refused.isEmpty && !peerIds.isEmpty))
                if !refused.isEmpty { LoomAppUI.info(L.unscoped.unknownError, title: refused.joined(separator: ", "), for: context.window) }
            })
            return EmptyDisposable
        }
    }
    override func possibilityPerformTo(_ peer: Peer) -> Bool { peer.id != context.peerId && peer.id != repliesPeerId && !peer.isSecretChat && !peer.isBot && (peer.isUser || peer.groupAccess.canEditGroupInfo) }
}
