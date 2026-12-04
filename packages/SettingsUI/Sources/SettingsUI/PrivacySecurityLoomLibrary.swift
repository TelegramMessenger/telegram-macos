import Cocoa
import AppAnalytics
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

enum PrivacySecurityLoomLibrary {
    static func make<Context: AccountContextProtocol>(context: Context, initialSettings: AccountPrivacySettings?, twoStep: TwoStepVeriticationAccessConfiguration?) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = PrivacySecurityStore(context: context, initialSettings: initialSettings, twoStep: twoStep)
        libraries.implementSource("privacySecurity.state") { _, _, update in
            update(store.initialRecord())
            let disposable = store.state.start(next: { update($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("privacySecurity.refreshTwoStep") { _, _ in
            store.refreshTwoStep()
        }
        libraries.implementAction("privacySecurity.open") { args, call in
            let screen = owner(call)
            let navigation: () -> NavigationViewController? = { [weak screen] in screen?.navigationController }
            switch args.first?.text {
            case "twoStep":
                let twoStep = TwoStepLoomLibrary.screen(.access(store.twoStepCurrent))
                let presentController: (ViewController, Bool, Bool) -> Void = { controller, isRoot, animated in
                    guard let navigation = navigation() else { return }
                    if isRoot {
                        removeUntilPrivacyAndSecurity(navigation)
                    }
                    if !animated {
                        navigation.stackInsert(controller, at: navigation.stackCount)
                    } else {
                        navigation.push(controller)
                    }
                }
                if let controller = LoomScreens.controller("settings.twostep", context: context, state: twoStep.state, native: ["presentController": presentController]) {
                    (controller as? LoomScreenController)?.analyticsScreen = AnalyticsScreen(rawValue: twoStep.analytics)
                    navigation()?.push(controller)
                }
            case "passkeys":
                if #available(macOS 12.0, *), let controller = LoomScreens.modal("settings.privacy.passkeys", context: context, native: ["passkeys": store.passkeysCurrent]) {
                    present(controller, context: context, call: call, anchor: "passkeys")
                }
            case "passcode":
                LoomScreens.open("settings.passcode_settings", context: context, presentation: .push, navigation: navigation())
            case "hiddenChats":
                AppActions.perform(.hiddenChatsOpen, context)
            case "blocked":
                LoomScreens.open("settings.blocked", context: context, presentation: .push, navigation: navigation())
            case "globalTimer":
                store.whenLoaded(canPresent(screen, context)) { [weak store] settings in
                    let updated: (Int32, Bool) -> Void = { timeout, _ in
                        store?.setGlobalTimeout(timeout)
                    }
                    guard let controller = LoomScreens.controller("settings.autoremove", context: context, native: ["privacy": settings, "updated": updated]) else { return }
                    navigation()?.push(controller)
                }
            case "loginEmail":
                if let controller = LoomScreens.modal("passkeys.setup_email", context: context, state: ["hasPattern": .bool(store.loginEmailCurrent != nil)]) {
                    present(controller, context: context, call: call, anchor: "loginEmail")
                }
            case "webSessions":
                LoomScreens.open("sessions.websites", context: context, presentation: .push, navigation: navigation())
            case "lockdown":
                LoomScreens.open("settings.lockdown", context: context, presentation: .push, navigation: navigation())
            default:
                break
            }
        }
        libraries.implementAction("privacySecurity.openPrivacy") { args, call in
            guard let name = args.first?.text else { return }
            let screen = owner(call)
            let push: (ViewController) -> Void = { [weak screen] controller in screen?.navigationController?.push(controller) }
            if name == "messages" {
                store.whenLoaded(canPresent(screen, context)) { [weak store] info in
                    let updated: (SelectivePrivacySettings, GlobalPrivacySettings) -> Void = { noPaidMessages, globalSettings in
                        var info = info
                        info.noPaidMessages = noPaidMessages
                        info.globalSettings = globalSettings
                        store?.privacySettings.set(.single(info))
                    }
                    if let controller = LoomScreens.controller("settings.privacy.messages", context: context, native: [
                        "noPaidMessages": info.noPaidMessages,
                        "globalSettings": info.globalSettings,
                        "updated": updated,
                    ]) {
                        push(controller)
                    }
                }
                return
            }
            guard let kind = PrivacySecurityKind(rawValue: name) else { return }
            store.whenLoaded(canPresent(screen, context)) { [weak store] info in
                let controller = selectivePrivacySettingsController(context, kind: kind.kind, current: info[keyPath: kind.path], callSettings: kind.callSettings ? info.voiceCallsP2P : nil, phoneDiscoveryEnabled: kind == .phoneNumber ? info.phoneDiscoveryEnabled : nil, globalSettings: kind == .phoneNumber ? nil : info.globalSettings, updated: { updated, p2p, phoneDiscoveryEnabled, globalSettings in
                    store?.apply { value in
                        var value = value
                        value[keyPath: kind.path] = updated
                        if kind.updatesP2P, let p2p {
                            value.voiceCallsP2P = p2p
                        }
                        if kind == .phoneNumber, let phoneDiscoveryEnabled {
                            value.phoneDiscoveryEnabled = phoneDiscoveryEnabled
                        }
                        value.globalSettings = globalSettings ?? value.globalSettings
                        return value
                    }
                })
                if let controller {
                    push(controller)
                }
            }
        }
        libraries.implementAction("privacySecurity.setAccountTimeout") { args, _ in
            guard let seconds = args.first?.asInt else { return }
            store.setAccountTimeout(Int32(seconds))
        }
        libraries.implementAction("privacySecurity.setSuggestions") { args, _ in
            let enabled = args.first?.isTruthy ?? false
            _ = (context.engine.peers.updateRecentPeersEnabled(enabled: enabled) |> then(enabled ? (context.engine.peers.managedUpdatedRecentPeers() |> take(1)) : Signal<Void, NoError>.complete())).start()
        }
        libraries.implementAction("privacySecurity.clearDrafts") { _, _ in
            _ = showModalProgress(signal: context.engine.messages.clearCloudDraftsInteractively(), for: context.window).start()
        }
        libraries.implementAction("privacySecurity.setSensitive") { args, _ in
            store.setSensitive(args.first?.isTruthy ?? false)
        }
        libraries.implementAction("privacySecurity.setSecretPreview") { args, _ in
            store.setSecretPreview(args.first?.isTruthy ?? false)
        }
        return libraries
    }

    private static func owner(_ call: LoomCall) -> LoomScreenController? {
        (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))
    }

    private static func canPresent(_ screen: LoomScreenController?, _ context: any AccountContextProtocol) -> () -> Bool {
        return { [weak screen] in
            guard let screen, let navigation = screen.navigationController else { return false }
            return navigation.controller === screen && !hasModals(context.window)
        }
    }

    private static func present(_ controller: ModalViewController, context: any AccountContextProtocol, call: LoomCall, anchor: String) {
        let view = call.origin as? LoomView
        showModal(with: controller, for: context.window, morphSource: { [weak view] in view?.interactionView(id: anchor) })
    }
}

private enum PrivacySecurityKind: String {
    case phoneNumber, presence, groupInvitations, voiceCalls, profilePhoto, bio, gifts, birthday, savedMusic, forwards, voiceMessages

    var kind: SelectivePrivacySettingsKind {
        switch self {
        case .phoneNumber: return .phoneNumber
        case .presence: return .presence
        case .groupInvitations: return .groupInvitations
        case .voiceCalls: return .voiceCalls
        case .profilePhoto: return .profilePhoto
        case .bio: return .bio
        case .gifts: return .gifts
        case .birthday: return .birthday
        case .savedMusic: return .savedMusic
        case .forwards: return .forwards
        case .voiceMessages: return .voiceMessages
        }
    }

    var path: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings> {
        switch self {
        case .phoneNumber: return \.phoneNumber
        case .presence: return \.presence
        case .groupInvitations: return \.groupInvitations
        case .voiceCalls: return \.voiceCalls
        case .profilePhoto: return \.profilePhoto
        case .bio: return \.bio
        case .gifts: return \.giftsAutoSave
        case .birthday: return \.birthday
        case .savedMusic: return \.savedMusic
        case .forwards: return \.forwards
        case .voiceMessages: return \.voiceMessages
        }
    }

    var callSettings: Bool {
        switch self {
        case .voiceCalls, .voiceMessages, .gifts, .savedMusic: return true
        default: return false
        }
    }

    var updatesP2P: Bool {
        switch self {
        case .voiceCalls, .bio, .birthday, .voiceMessages, .gifts, .savedMusic: return true
        default: return false
        }
    }
}

private final class PrivacySecurityStore {
    private struct Timeouts: Equatable {
        var account: Int32?
        var global: Int32?
    }

    let privacySettings = Promise<AccountPrivacySettings?>()
    private(set) var twoStepCurrent: TwoStepVeriticationAccessConfiguration?
    private(set) var passkeysCurrent: [TelegramPasskey] = []
    private(set) var loginEmailCurrent: String?

    private let context: any AccountContextProtocol
    private let initialSettings: AccountPrivacySettings?
    private let twoStep = Promise<TwoStepVeriticationAccessConfiguration?>()
    private let passkeys = Promise<[TelegramPasskey]?>(nil)
    private let loginEmail = Promise<String?>(nil)
    private let secretPreview: ValuePromise<Bool?>
    private let sensitive = ValuePromise<Bool?>(nil, ignoreRepeated: true)
    private let timeouts = ValuePromise(Timeouts(), ignoreRepeated: true)
    private let timeoutsValue = Atomic(value: Timeouts())
    private let currentInfoDisposable = MetaDisposable()
    private let applyDisposable = MetaDisposable()
    private let timeoutDisposable = MetaDisposable()
    private let twoStepDisposable = MetaDisposable()
    private let passkeysDisposable = MetaDisposable()
    private let loginEmailDisposable = MetaDisposable()

    init(context: any AccountContextProtocol, initialSettings: AccountPrivacySettings?, twoStep: TwoStepVeriticationAccessConfiguration?) {
        self.context = context
        self.initialSettings = initialSettings
        self.twoStepCurrent = twoStep
        self.twoStep.set(.single(twoStep))
        self.secretPreview = ValuePromise(FastSettings.isSecretChatWebPreviewAvailable(for: context.account.id.int64), ignoreRepeated: true)
        self.privacySettings.set(.single(initialSettings) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        passkeysDisposable.set((context.engine.auth.passkeysData() |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.passkeysCurrent = value
            self?.passkeys.set(.single(value))
        }))
        let loginEmail = context.engine.auth.twoStepAuthData() |> map { data -> String? in data.loginEmailPattern } |> `catch` { _ -> Signal<String?, NoError> in .single(nil) }
        loginEmailDisposable.set((loginEmail |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.loginEmailCurrent = value
            self?.loginEmail.set(.single(value))
        }))
    }

    deinit {
        currentInfoDisposable.dispose()
        applyDisposable.dispose()
        timeoutDisposable.dispose()
        twoStepDisposable.dispose()
        passkeysDisposable.dispose()
        loginEmailDisposable.dispose()
    }

    func initialRecord() -> Value {
        PrivacySecurityStore.record(
            loaded: false,
            context: context,
            timeouts: Timeouts(),
            content: nil,
            privacy: initialSettings,
            webSessions: false,
            recentPeers: .disabled,
            twoStep: twoStepCurrent,
            hasPasscode: context.sharedContext.appEncryptionValue.hasPasscode(),
            blocked: nil,
            loginEmail: loginEmailCurrent,
            passkeys: nil,
            secretPreview: FastSettings.isSecretChatWebPreviewAvailable(for: context.account.id.int64),
            sensitive: nil
        )
    }

    var state: Signal<Value, NoError> {
        let context = self.context
        let contentConfiguration: Signal<ContentSettingsConfiguration?, NoError> = .single(nil) |> then(contentSettingsConfiguration(network: context.account.network) |> map(Optional.init))
        let configuration = context.appConfiguration
        let passkeyOptions = Value.record([
            "iosDisplayPasskeys": .bool(configuration.data?["ios_display_passkeys"] != nil),
            "dev": (configuration.data?["dev"] as? Double).map(Value.double) ?? .null,
            "settingsDisplayPasskeys": .bool(configuration.getBoolValue("settings_display_passkeys", orElse: false)),
        ])
        let webSessions: Signal<Bool, NoError> = .single(false) |> then(context.webSessions.state |> map { !$0.sessions.isEmpty } |> distinctUntilChanged)
        let blocked: Signal<Int?, NoError> = .single(nil) |> then(context.blockedPeersContext.state |> map { $0.totalCount } |> distinctUntilChanged)
        let account = combineLatest(queue: .mainQueue(), context.engine.peers.recentPeers(), twoStep.get(), context.sharedContext.accountManager.accessChallengeData(), blocked, loginEmail.get(), passkeys.get(), secretPreview.get(), sensitive.get())
        return combineLatest(queue: .mainQueue(), timeouts.get(), contentConfiguration, appearanceSignal, privacySettings.get(), webSessions, account)
        |> map { timeouts, content, _, privacy, webSessions, account -> Value in
            let (recentPeers, twoStep, passcode, blocked, loginEmail, passkeys, secretPreview, sensitive) = account
            let hasPasscode: Bool
            switch passcode.data {
            case .none: hasPasscode = false
            default: hasPasscode = context.sharedContext.appEncryptionValue.hasPasscode()
            }
            return PrivacySecurityStore.record(loaded: true, context: context, timeouts: timeouts, content: content, privacy: privacy, webSessions: webSessions, recentPeers: recentPeers, twoStep: twoStep, hasPasscode: hasPasscode, blocked: blocked, loginEmail: loginEmail, passkeys: passkeys, secretPreview: secretPreview, sensitive: sensitive, passkeyOptions: passkeyOptions)
        }
    }

    private static func record(loaded: Bool, context: any AccountContextProtocol, timeouts: Timeouts, content: ContentSettingsConfiguration?, privacy: AccountPrivacySettings?, webSessions: Bool, recentPeers: RecentPeers, twoStep: TwoStepVeriticationAccessConfiguration?, hasPasscode: Bool, blocked: Int?, loginEmail: String?, passkeys: [TelegramPasskey]?, secretPreview: Bool?, sensitive sensitiveOn: Bool?, passkeyOptions: Value = .null) -> Value {
        let twoStepSet: Value
        switch twoStep {
        case .some(.set): twoStepSet = .bool(true)
        case .some(.notSet): twoStepSet = .bool(false)
        case .none: twoStepSet = .null
        }
        let recentPeersEnabled: Bool
        switch recentPeers {
        case .disabled: recentPeersEnabled = false
        case .peers: recentPeersEnabled = true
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
            "passkeyCount": passkeys.map { .int($0.count) } ?? .null,
            "passcode": .bool(hasPasscode),
            "blocked": blocked.map(Value.int) ?? .null,
            "globalTimeout": timeouts.global.map { .int(Int($0)) } ?? .null,
            "accountTimeout": timeouts.account.map { .int(Int($0)) } ?? .null,
            "emailPattern": loginEmail.map(Value.string) ?? .null,
            "phonePrefix": (context.myPeer as? TelegramUser)?.phone?.first.map { .string(String($0)) } ?? .null,
            "languageCode": .string(appAppearance.languageCode),
            "debug": .bool(context.debug),
            "privacy": privacy.map(privacyRecord) ?? .null,
            "canAdjustSensitiveContent": content.map { .bool($0.canAdjustSensitiveContent) } ?? .null,
            "sensitiveContentEnabled": content.map { .bool($0.sensitiveContentEnabled) } ?? .null,
            "sensitiveOverride": sensitiveOn.map(Value.bool) ?? .null,
            "suggestions": .bool(recentPeersEnabled),
            "webSessions": .bool(webSessions),
            "secretPreview": secretPreview.map(Value.bool) ?? .null,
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
            "messages": MessagesPrivacyLoomLibrary.selection(privacy.globalSettings.nonContactChatsPrivacy),
        ])
    }

    private static func rule(_ settings: SelectivePrivacySettings) -> Value {
        func count(_ peers: [PeerId: SelectivePrivacyPeer]) -> Value {
            peers.isEmpty ? .null : .int(countForSelectivePeers(peers))
        }
        switch settings {
        case let .disableEveryone(allowed, _, premium, _):
            return .record(["mode": .string("nobody"), "allowed": count(allowed), "premium": .bool(premium)])
        case let .enableEveryone(denied):
            return .record(["mode": .string("everybody"), "denied": count(denied)])
        case let .enableContacts(allowed, denied, premium, _):
            return .record(["mode": .string("contacts"), "allowed": count(allowed), "denied": count(denied), "premium": .bool(premium)])
        }
    }

    func refreshTwoStep() {
        let signal = context.engine.auth.twoStepVerificationConfiguration() |> map { TwoStepVeriticationAccessConfiguration(configuration: $0) } |> deliverOnMainQueue
        twoStepDisposable.set(signal.start(next: { [weak self] value in
            self?.twoStepCurrent = value
            self?.twoStep.set(.single(value))
        }))
    }

    func whenLoaded(_ canPresent: @escaping () -> Bool, _ f: @escaping (AccountPrivacySettings) -> Void) {
        let signal = privacySettings.get() |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { value in
            if let value, canPresent() {
                f(value)
            }
        }))
    }

    private func applied(_ f: @escaping (AccountPrivacySettings) -> AccountPrivacySettings) -> Signal<Void, NoError> {
        let privacySettings = self.privacySettings
        return privacySettings.get() |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue |> mapToSignal { value -> Signal<Void, NoError> in
            if let value {
                privacySettings.set(.single(f(value)))
            }
            return .complete()
        }
    }

    func apply(_ f: @escaping (AccountPrivacySettings) -> AccountPrivacySettings) {
        applyDisposable.set(applied(f).start())
    }

    private func updateTimeouts(_ f: (Timeouts) -> Timeouts) {
        timeouts.set(timeoutsValue.modify(f))
    }

    func setAccountTimeout(_ timeout: Int32) {
        updateTimeouts { current in
            var current = current
            current.account = timeout
            return current
        }
        let apply = applied { value in
            var value = value
            value.accountRemovalTimeout = timeout
            return value
        }
        timeoutDisposable.set((context.engine.privacy.updateAccountRemovalTimeout(timeout: timeout) |> then(apply) |> deliverOnMainQueue).start())
    }

    func setGlobalTimeout(_ timeout: Int32) {
        updateTimeouts { current in
            var current = current
            current.global = timeout
            return current
        }
        let apply = applied { value in
            var value = value
            value.messageAutoremoveTimeout = timeout
            return value
        }
        timeoutDisposable.set((context.engine.privacy.updateGlobalMessageRemovalTimeout(timeout: timeout == 0 ? nil : timeout) |> then(apply) |> deliverOnMainQueue).start())
    }

    func setSensitive(_ value: Bool) {
        sensitive.set(value)
        _ = updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: value).start()
    }

    func setSecretPreview(_ value: Bool) {
        FastSettings.setSecretChatWebPreviewAvailable(for: context.account.id.int64, value: value)
        secretPreview.set(value)
    }
}

func countForSelectivePeers(_ peers: [PeerId: SelectivePrivacyPeer], enablePremium: Bool = false) -> Int {
    var result = 0
    for (_, peer) in peers {
        result += peer.userCount
    }
    return result
}

public func removeUntilPrivacyAndSecurity(_ navigation: NavigationViewController) {
    var controllers: [ViewController] = []
    var privacy: Int?
    navigation.enumerateControllers { controller, index in
        controllers.insert(controller, at: 0)
        if (controller as? LoomScreenController)?.screenId == "settings.privacy" {
            privacy = index
        }
        return false
    }
    for controller in controllers.dropFirst((privacy ?? 0) + 1).reversed() {
        navigation.removeImmediately(controller, upNext: false)
    }
}

public enum PrivacySecurityLoomImages {
    public static func named(_ presentation: TelegramPresentationTheme, flipRows: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
        let icons = presentation.icons
        let monochrome = presentation.colors.parent.isMonochrome
        let tint: (CGImage) -> CGImage = { monochrome ? monochromeIcon($0) : $0 }
        let images: [String: () -> CGImage?] = [
            "icon.privacy.twoStep": { flipRows(icons.privacySettings_twoStep) },
            "icon.privacy.passkey": { flipRows(tint(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconPasskeySettings).precomposed(flipVertical: true)))) },
            "icon.privacy.passcode": { flipRows(icons.privacySettings_passcode) },
            "icon.privacy.hiddenChats": { flipRows(tint(hiddenChatsSettingsIcon)) },
            "icon.privacy.blocked": { flipRows(icons.privacySettings_blocked) },
            "icon.privacy.autoDelete": { flipRows(icons.privacy_settings_autodelete) },
            "icon.privacy.loginEmail": { flipRows(tint(generateSettingsIcon(TelegramThemeHooks.shared.image(.iconPrivacySettingsEmail).precomposed(flipVertical: true)))) },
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

let hiddenChatsSettingsIcon: CGImage = {
    let side: CGFloat = 24
    return generateImage(NSMakeSize(side, side), contextGenerator: { size, ctx in
        let bounds = CGRect(origin: CGPoint(), size: size)
        ctx.clear(bounds)
        ctx.addPath(continuousRoundedRectPath(bounds, cornerRadius: 6.4))
        ctx.clip()
        ctx.setFillColor(NSColor(srgbRed: 0x58 / 255.0, green: 0x56 / 255.0, blue: 0xD6 / 255.0, alpha: 1).cgColor)
        ctx.fill(bounds)
        ctx.setBlendMode(.plusLighter)
        ctx.draw(TelegramThemeHooks.shared.image(.iconSettingsTileGradient).precomposed(flipVertical: true), in: bounds)
        ctx.setBlendMode(.overlay)
        ctx.draw(TelegramThemeHooks.shared.image(.iconSettingsTileBackdrop).precomposed(flipVertical: true), in: bounds)
        ctx.setBlendMode(.normal)
        if #available(macOS 11.0, *), let base = NSImage(systemSymbolName: "eye.slash.fill", accessibilityDescription: nil) {
            let symbol = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)) ?? base
            let scale: CGFloat = 4
            let glyphSide = size.width * scale
            guard let glyphContext = CGContext(data: nil, width: Int(glyphSide), height: Int(glyphSide), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return
            }
            glyphContext.scaleBy(x: scale, y: scale)
            let symbolSize = symbol.size
            let rect = NSRect(x: (size.width - symbolSize.width) / 2, y: (size.height - symbolSize.height) / 2, width: symbolSize.width, height: symbolSize.height)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: glyphContext, flipped: false)
            symbol.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            glyphContext.setBlendMode(.sourceIn)
            glyphContext.setFillColor(NSColor.white.cgColor)
            glyphContext.fill(bounds)
            if let glyph = glyphContext.makeImage() {
                ctx.draw(glyph, in: bounds)
            }
        } else if let fallback = NSImage(named: "menu_eye_slash")?.precomposed(.white, flipVertical: true) {
            let glyphRect = CGRect(x: (size.width - 16) / 2, y: (size.height - 16) / 2, width: 16, height: 16)
            ctx.draw(fallback, in: glyphRect)
        }
    }, scale: System.backingScale)!
}()
