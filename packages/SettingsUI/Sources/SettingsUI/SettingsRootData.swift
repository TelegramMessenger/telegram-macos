import ImageDecodeXPC
import FoundationUtils
import Cocoa
import AppAnalytics
import TGUIKit
import LockdownMode
import TelegramCore
import Localization
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import ShortPeerRow
import HiddenChatHooks
import InputDataUI
import LoomCore
import AlertsUI
import LocalAnimations
import ChatModeTypes
import CurrencyFormat
import LoomUI

struct SetupPasswordConfiguration {

    let setup2Fa: Bool

    static func with(appConfiguration: AppConfiguration) -> SetupPasswordConfiguration {
        if let data = appConfiguration.data {
            return .init(setup2Fa: data["SETUP_PASSWORD"] != nil)
        } else {
            return .init(setup2Fa: false)
        }
    }
}

struct AccountAttachBot: Equatable {
    let bot: AttachMenuBot
    let icon: CGImage?
}

private func attachBotIcon(path: String) -> Signal<CGImage?, NoError> {
    return Signal { subscriber in
        guard let data = MediaBoxContent.read(path: path) else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var options = ImageDecodeOptions()
        options.maxPixelSize = 4096
        let task = ImageDecodeClient.shared.decodeWithRetry(data, options: options) { result in
            subscriber.putNext(result?.image)
            subscriber.putCompletion()
        }
        return ActionDisposable {
            task.cancel()
        }
    } |> runOn(.concurrentDefaultQueue())
}

struct SettingsRootSource {
    var user: TelegramUser?
    var story: EngineStorySubscriptions.Item?
    var peer: Peer?
    var isPremium: Bool
    var twoStep: TwoStepVeriticationAccessConfiguration?
    var protectsAccount: Bool
    var accounts: [AccountWithInfo]
    var addAccountTargets: [AccountWithInfo]?
    var showsWallet: Bool
    var walletBalance: Int64?
    var bots: [AccountAttachBot]
    var proxyStatus: (enabled: Bool, online: Bool)?
    var notificationsDenied: Bool
    var privacy: AccountPrivacySettings?
    var lockdown: Bool
    var sessions: Int
    var language: String
    var update: Value?
    var passport: TelegramUser?
    var showsPremium: Bool
    var showsGiftMarket: Bool {
        #if DEBUG
        return showsPremium
        #else
        return false
        #endif
    }
    var stars: StarsAmount?
    var ton: StarsAmount?
    var dictator: Value?
    var currentAccount: AccountWithInfo? = nil

    var showsStatus: Bool {
        isPremium && peer != nil
    }

    func account(id: Int64) -> AccountWithInfo? {
        if let currentAccount, currentAccount.account.id.int64 == id {
            return currentAccount
        }
        return accounts.first(where: { $0.account.id.int64 == id })
    }
}

private func settingsRootProxyStatus(_ proxySettings: (ProxySettings, ConnectionStatus)) -> (enabled: Bool, online: Bool)? {
    guard !proxySettings.0.servers.isEmpty else { return nil }
    if case .online = proxySettings.1 {
        return (proxySettings.0.enabled, true)
    }
    return (proxySettings.0.enabled, false)
}

private func settingsRootSource<Context: AccountContextProtocol>(peerView:PeerView, context: Context, accounts: [AccountWithInfo], language: TelegramLocalization, privacySettings: AccountPrivacySettings?, proxySettings: (ProxySettings, ConnectionStatus), passportVisible: Bool, appUpdateState: Value?, sessionsCount: Int, unAuthStatus: NotificationAuthorizationStatus, has2fa: Bool, twoStepConfiguration: TwoStepVeriticationAccessConfiguration?, storyStats: EngineStorySubscriptions?, attachMenuBots: [AccountAttachBot], stars: StarsContext.State?, ton: StarsContext.State?, walletBalance: Int64?, dictator: Value?, hiddenChatsPrivate: Bool = false) -> SettingsRootSource {
    let mainPeer = peerViewMainPeer(peerView)
    let user = mainPeer as? TelegramUser

    var has2fa = has2fa
    if let twoStepConfiguration = twoStepConfiguration {
        switch twoStepConfiguration {
        case .set:
            has2fa = true
        default:
            has2fa = false
        }
    } else {
        has2fa = true
    }
    if !SetupPasswordConfiguration.with(appConfiguration: context.appConfiguration).setup2Fa {
        has2fa = true
    }

    let currentAccount = hiddenChatsPrivate && !context.isSupport ? accounts.first(where: { $0.account.id == context.account.id }) : nil
    let otherAccounts = context.isSupport ? [] : accounts.filter { $0.account.id != context.account.id }

    let effectiveLimit = context.premiumIsBlocked ? normalAccountsLimit : normalAccountsLimit + 1
    let addAccountTargets: [AccountWithInfo]? = accounts.count < effectiveLimit && !context.isSupport ? accounts : nil

    var showsWallet = false
    if #available(macOS 10.15, *) {
        showsWallet = AppActions.perform(.settingsHasWallet, context) == true && context.appConfiguration.getBoolValue("wallet_available", orElse: false)
    }

    var bots: [AccountAttachBot] = []
    for attach in attachMenuBots {
        let bot = attach.bot
        if #available(macOS 10.15, *), AppActions.perform(.settingsHasWallet, context) == true, context.account.testingEnvironment, bot.peer.addressName?.lowercased() == "wallet" {
            continue
        }
        if bot.flags.contains(.showInSettings) {
            bots.append(attach)
        }
    }

    let showsPremium = !context.premiumIsBlocked
    var starsBalance: StarsAmount?
    var tonBalance: StarsAmount?
    if showsPremium {
        let stars_purchase_blocked = context.appConfiguration.getBoolValue("stars_purchase_blocked", orElse: true)
        if !stars_purchase_blocked, let stars {
            starsBalance = stars.balance
        }
        if let ton, ton.balance.value > 0 || !ton.transactions.isEmpty {
            tonBalance = ton.balance
        }
    }

    return SettingsRootSource(
        user: user,
        story: user != nil ? storyStats?.accountItem : nil,
        peer: mainPeer,
        isPremium: context.isPremium,
        twoStep: twoStepConfiguration,
        protectsAccount: !has2fa,
        accounts: otherAccounts,
        addAccountTargets: addAccountTargets,
        showsWallet: showsWallet,
        walletBalance: walletBalance,
        bots: bots,
        proxyStatus: settingsRootProxyStatus(proxySettings),
        notificationsDenied: unAuthStatus == .denied,
        privacy: privacySettings,
        lockdown: LockdownMode.isEnabled,
        sessions: sessionsCount,
        language: language.localizedName,
        update: context.isSupport ? nil : appUpdateState,
        passport: passportVisible ? user : nil,
        showsPremium: showsPremium,
        stars: starsBalance,
        ton: tonBalance,
        dictator: dictator,
        currentAccount: currentAccount
    )
}

final class SettingsRootData<Context: AccountContextProtocol> {
    private let context: Context
    private let settings: Promise<(AccountPrivacySettings?, (ProxySettings, ConnectionStatus), (Bool, Bool))> = Promise()
    private let twoStepConfiguration = Promise<TwoStepVeriticationAccessConfiguration?>(nil)
    private let passportPromise: Promise<(Bool, Bool)> = Promise((false, false))
    private let attachBots: ValuePromise<[AccountAttachBot]> = ValuePromise([], ignoreRepeated: true)
    private let lockdownState = ValuePromise(LockdownMode.isEnabled, ignoreRepeated: true)
    private let syncLocalizations = MetaDisposable()
    private let disposables = DisposableSet()
    private var lockdownObserver: NSObjectProtocol?

    init(context: Context) {
        self.context = context
    }

    deinit {
        syncLocalizations.dispose()
        disposables.dispose()
        if let lockdownObserver {
            NotificationCenter.default.removeObserver(lockdownObserver)
        }
    }

    var privacySettings: Signal<AccountPrivacySettings?, NoError> {
        return settings.get() |> map { $0.0 }
    }

    func start() {
        let context = self.context
        _ = context.webSessions
        requestSettings()
        syncLocalizations.set(context.engine.localization.synchronizedLocalizationListState().start())

        passportPromise.set(twoStepConfiguration.get() |> map { configuration -> (Bool, Bool) in
            switch configuration {
            case let .set(_, _, hasSecureValues, _):
                return (hasSecureValues, true)
            case .notSet, nil:
                return (false, false)
            }
        })
        twoStepConfiguration.set(.single(nil) |> then(requestTwoStep()))
        startBots()

        let lockdownState = self.lockdownState
        lockdownObserver = LockdownMode.observe { enabled in
            lockdownState.set(enabled)
        }
    }

    func refresh() {
        twoStepConfiguration.set(requestTwoStep())
        requestSettings()
        syncLocalizations.set(context.engine.localization.synchronizedLocalizationListState().start())
    }

    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {
        let privacy = settings.get() |> deliverOnMainQueue |> take(1)
        _ = privacy.startStandalone(next: { [weak self] privacy, proxy, value in
            var privacy = privacy
            privacy?.noPaidMessages = noPaidMessages
            privacy?.globalSettings = globalSettings
            DispatchQueue.main.async {
                self?.settings.set(.single((privacy, proxy, value)))
            }
        })
    }

    func updatePrivacy(_ updated: SelectivePrivacySettings, kind: SelectivePrivacySettingsKind) {
        let privacy = settings.get() |> deliverOnMainQueue |> take(1)
        _ = privacy.startStandalone(next: { [weak self] privacy, proxy, value in
            var privacy = privacy
            switch kind {
            case .presence:
                privacy?.presence = updated
            case .groupInvitations:
                privacy?.groupInvitations = updated
            case .voiceCalls:
                privacy?.voiceCalls = updated
            case .profilePhoto:
                privacy?.profilePhoto = updated
            case .forwards:
                privacy?.forwards = updated
            case .phoneNumber:
                privacy?.phoneNumber = updated
            case .voiceMessages:
                privacy?.voiceMessages = updated
            case .bio:
                privacy?.bio = updated
            case .birthday:
                privacy?.birthday = updated
            case .gifts:
                privacy?.giftsAutoSave = updated
            case .savedMusic:
                privacy?.savedMusic = updated
            }
            DispatchQueue.main.async {
                self?.settings.set(.single((privacy, proxy, value)))
            }
        })
    }

    var source: Signal<SettingsRootSource, NoError> {
        let context = self.context
        let appUpdateState: Signal<Value?, NoError> = SettingsHooks.shared.appUpdateState()
        let sessionsCount = context.activeSessionsContext.state |> map {
            $0.sessions.count
        }
        let storyStats: Signal<EngineStorySubscriptions, NoError> = .single(EngineStorySubscriptions.init(accountItem: nil, items: [], hasMoreToken: nil)) |> then(context.engine.messages.storySubscriptions(isHidden: false))
        let starsState = Signal<StarsContext.State?, NoError>.single(nil) |> then(context.starsContext.state)
        let tonState = Signal<StarsContext.State?, NoError>.single(nil) |> then(context.tonContext.state)
        let walletBalance: Signal<Int64?, NoError>
        if #available(macOS 10.15, *) {
            walletBalance = .single(nil) |> then(AppActions.perform(.settingsWalletBalance, context) ?? .single(nil))
        } else {
            walletBalance = .single(nil)
        }
        let apply = combineLatest(queue: prepareQueue, context.account.viewTracker.peerView(context.account.peerId), context.sharedContext.activeAccountsWithInfo, appearanceSignal, settings.get(), appUpdateState, sessionsCount, AppActions.perform(.notificationAuthorizationStatus, context) ?? .single(.authorized), twoStepConfiguration.get(), storyStats, attachBots.get(), starsState, tonState, combineLatest(walletBalance, AppActions.perform(.settingsDictatorStatus, context) ?? .single(nil), lockdownState.get(), AppActions.perform(.hiddenChatsIsPrivate, context) ?? .single(false))) |> map { peerView, accounts, appearance, settings, appUpdateState, sessionsCount, unAuthStatus, twoStepConfiguration, storyStats, attachMenuBots, stars, ton, walletAndAssistant -> SettingsRootSource in
            let (walletBalance, dictator, _, hiddenChatsPrivate) = walletAndAssistant
            return settingsRootSource(peerView: peerView, context: context, accounts: accounts.accounts, language: appearance.language, privacySettings: settings.0, proxySettings: settings.1, passportVisible: settings.2.0, appUpdateState: appUpdateState, sessionsCount: sessionsCount, unAuthStatus: unAuthStatus, has2fa: settings.2.1, twoStepConfiguration: twoStepConfiguration, storyStats: storyStats, attachMenuBots: attachMenuBots, stars: stars, ton: ton, walletBalance: walletBalance, dictator: dictator, hiddenChatsPrivate: hiddenChatsPrivate)
        } |> deliverOnMainQueue
        return apply
    }

    private func requestTwoStep() -> Signal<TwoStepVeriticationAccessConfiguration?, NoError> {
        return context.engine.auth.twoStepVerificationConfiguration() |> map { .init(configuration: $0) }
    }

    private func requestSettings() {
        let context = self.context
        let privacySettings = context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)
        let proxySignal = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { view in
            view.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
        }
        settings.set(combineLatest(Signal<AccountPrivacySettings?, NoError>.single(nil) |> then(privacySettings), proxySignal |> mapToSignal { settings in
            return context.account.network.connectionStatus |> map {(settings, $0)}
        }, passportPromise.get()))
    }

    private func startBots() {
        let context = self.context
        let bots = combineLatest(context.engine.messages.attachMenuBotsUpdates(), FeatureHiddenChatsHooks.context(for: context.account).visibility) |> map { bots, visibility -> [AttachMenuBot] in
            return bots.filter { visibility.allowsActivity(from: $0.peer.id) }
        } |> deliverOn(prepareQueue)

        let acceptBots = self.attachBots
        let mediaBox = context.account.postbox.mediaBox

        var loading = Set<MediaResourceId>()
        var decodedIcons: [MediaResourceId: CGImage] = [:]
        disposables.add((bots |> mapToSignal { bots -> Signal<[AccountAttachBot], NoError> in
            let resources = Set(bots.compactMap { $0.icons[.macOSSettingsStatic]?.resource.id })
            loading.formIntersection(resources)
            decodedIcons = decodedIcons.filter { resources.contains($0.key) }
            let decoded: [Signal<AccountAttachBot, NoError>] = bots.map { bot in
                let placeholder = AccountAttachBot(bot: bot, icon: nil)
                guard let file = bot.icons[.macOSSettingsStatic] else { return .single(placeholder) }
                let resourceId = file.resource.id
                if let icon = decodedIcons[resourceId] {
                    return .single(AccountAttachBot(bot: bot, icon: icon))
                }
                if !loading.contains(resourceId), let peerReference = PeerReference(bot.peer._asPeer()) {
                    _ = freeMediaFileInteractiveFetched(context: context, fileReference: FileMediaReference.attachBot(peer: peerReference, media: file)).start()
                    loading.insert(resourceId)
                }
                let icon = mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> mapToSignal { resource in
                    attachBotIcon(path: resource.path)
                } |> deliverOn(prepareQueue) |> map { image -> AccountAttachBot in
                    decodedIcons[resourceId] = image
                    return AccountAttachBot(bot: bot, icon: image)
                }
                return .single(placeholder) |> then(icon) |> distinctUntilChanged
            }
            if decoded.isEmpty {
                return .single([])
            }
            return combineLatest(decoded)
        }).start(next: { ready in
            acceptBots.set(ready.filter { $0.icon != nil || $0.bot.icons[.macOSSettingsStatic] == nil })
        }))
    }
}
