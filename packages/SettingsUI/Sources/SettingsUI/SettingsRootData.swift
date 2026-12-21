import ImageDecodeXPC
import FoundationUtils
import Foundation
import CoreGraphics
import LockdownMode
import TelegramCore
import Localization
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramMedia
import FeatureNavigation
import LoomCore

struct SettingsRootAccountPicker {
    let accounts: [AccountWithInfo]
    let current: AccountRecordId
    let support: Bool
    let hiddenChatsPrivate: Bool
    let premiumBlocked: Bool

    var canAdd: Bool {
        !support && accounts.count < normalAccountsLimit + (premiumBlocked ? 0 : 1)
    }

    var requiresPremium: Bool {
        accounts.count == normalAccountsLimit && !accounts.contains(where: { $0.peer.isPremium })
    }

    func canManage(_ id: AccountRecordId) -> Bool {
        !support && (id != current || hiddenChatsPrivate)
    }

    func account(id: Int64) -> AccountWithInfo? {
        accounts.first(where: { $0.account.id.int64 == id && canManage($0.account.id) })
    }
}

struct AccountAttachBot: Equatable {
    let bot: AttachMenuBot
    let icon: CGImage?
}

private func attachBotIcon(_ resource: EngineMediaResource.ResourceData) -> Signal<CGImage?, NoError> {
    return Signal { subscriber in
        guard let data = resource.read() else {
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
    var passwordSetupRequested: Bool
    var accountPicker: SettingsRootAccountPicker
    var walletInstalled: Bool
    var walletAvailable: Bool
    var walletBalance: Int64?
    var attachedBots: [AccountAttachBot]
    var testingEnvironment: Bool
    var proxy: (servers: Int, enabled: Bool, status: String)
    var notifications: NotificationAuthorizationStatus
    var privacy: AccountPrivacySettings?
    var lockdown: Bool
    var sessions: Int
    var language: String
    var update: Value?
    var hasPassport: Bool
    var starsBlocked: Bool
    static var giftMarketBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
    var stars: StarsAmount?
    var ton: StarsAmount?
    var hasTonTransactions = false
    var dictator: Value?

    var showsWallet: Bool { walletInstalled && walletAvailable }
    var showsPremium: Bool { !accountPicker.premiumBlocked }
    var showsGiftMarket: Bool { showsPremium && Self.giftMarketBuild }
    var opensStars: Bool { showsPremium && !starsBlocked && stars != nil }
    var opensTon: Bool { showsPremium && ton != nil }
    var opensUpdate: Bool { !accountPicker.support && update != nil }

    func opensBot(_ bot: AttachMenuBot) -> Bool {
        bot.flags.contains(.showInSettings) && !(walletInstalled && testingEnvironment && bot.peer.addressName?.lowercased() == "wallet")
    }

    var showsStatus: Bool {
        isPremium && peer != nil
    }

    var passwordNotConfigured: Bool {
        if case .notSet? = twoStep { return true }
        return false
    }
}

private func settingsRootSource<Context: AccountContextProtocol>(peerView:PeerView, context: Context, accounts: [AccountWithInfo], language: TelegramLocalization, privacySettings: AccountPrivacySettings?, proxySettings: (ProxySettings, ConnectionStatus), passportVisible: Bool, appUpdateState: Value?, sessionsCount: Int, unAuthStatus: NotificationAuthorizationStatus, twoStepConfiguration: TwoStepVeriticationAccessConfiguration?, storyStats: EngineStorySubscriptions?, attachMenuBots: [AccountAttachBot], stars: StarsContext.State?, ton: StarsContext.State?, walletBalance: Int64?, dictator: Value?, hiddenChatsPrivate: Bool = false) -> SettingsRootSource {
    let mainPeer = peerViewMainPeer(peerView)
    let user = mainPeer as? TelegramUser

    var walletInstalled = false
    if #available(macOS 10.15, *) {
        walletInstalled = AppActions.perform(.settingsHasWallet, context) == true
    }

    return SettingsRootSource(
        user: user,
        story: user != nil ? storyStats?.accountItem : nil,
        peer: mainPeer,
        isPremium: context.isPremium,
        twoStep: twoStepConfiguration,
        passwordSetupRequested: context.appConfiguration.data?["SETUP_PASSWORD"] != nil,
        accountPicker: SettingsRootAccountPicker(accounts: accounts, current: context.account.id, support: context.isSupport,
                                                 hiddenChatsPrivate: hiddenChatsPrivate, premiumBlocked: context.premiumIsBlocked),
        walletInstalled: walletInstalled,
        walletAvailable: context.appConfiguration.getBoolValue("wallet_available", orElse: false),
        walletBalance: walletBalance,
        attachedBots: attachMenuBots,
        testingEnvironment: context.account.testingEnvironment,
        proxy: (proxySettings.0.servers.count, proxySettings.0.enabled, {
            switch proxySettings.1 {
            case .online: "online"
            case .updating: "updating"
            case .connecting: "connecting"
            case .waitingForNetwork: "waitingForNetwork"
            }
        }()),
        notifications: unAuthStatus,
        privacy: privacySettings,
        lockdown: LockdownMode.isEnabled,
        sessions: sessionsCount,
        language: language.localizedName,
        update: appUpdateState,
        hasPassport: passportVisible,
        starsBlocked: context.appConfiguration.getBoolValue("stars_purchase_blocked", orElse: true),
        stars: stars?.balance,
        ton: ton?.balance,
        hasTonTransactions: ton?.transactions.isEmpty == false,
        dictator: dictator
    )
}

public final class SettingsRootData<Context: AccountContextProtocol> {
    var catalog: [SettingsSearchableItem<Context>] = []
    private let context: Context
    private let settings: Promise<(AccountPrivacySettings?, (ProxySettings, ConnectionStatus), Bool)> = Promise()
    private let twoStepConfiguration = Promise<TwoStepVeriticationAccessConfiguration?>(nil)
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

    public var privacySettings: Signal<AccountPrivacySettings?, NoError> {
        return settings.get() |> map { $0.0 }
    }

    func start() {
        _ = context.webSessions
        requestSettings()
        syncLocalizations.set(context.engine.localization.synchronizedLocalizationListState().start())
        twoStepConfiguration.set(.single(nil) |> then(requestTwoStep()))
        startBots()
        lockdownObserver = LockdownMode.observe { [lockdownState] in lockdownState.set($0) }
    }

    func refresh() {
        twoStepConfiguration.set(requestTwoStep())
        requestSettings()
        syncLocalizations.set(context.engine.localization.synchronizedLocalizationListState().start())
    }

    private func updatePrivacySettings(_ mutate: @escaping (inout AccountPrivacySettings) -> Void) {
        _ = (settings.get() |> deliverOnMainQueue |> take(1)).startStandalone(next: { [weak self] privacy, proxy, value in
            var privacy = privacy
            if var current = privacy {
                mutate(&current)
                privacy = current
            }
            DispatchQueue.main.async {
                self?.settings.set(.single((privacy, proxy, value)))
            }
        })
    }

    public func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {
        updatePrivacySettings {
            $0.noPaidMessages = noPaidMessages
            $0.globalSettings = globalSettings
        }
    }

    public func updatePrivacy(_ updated: SelectivePrivacySettings, kind: SelectivePrivacySettingsKind) {
        updatePrivacySettings { $0[keyPath: kind.path] = updated }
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
        let apply = combineLatest(queue: prepareQueue, context.account.viewTracker.peerView(context.account.peerId), context.sharedContext.activeAccountsWithInfo, appearanceSignal, settings.get(), appUpdateState, sessionsCount, AppActions.perform(.notificationAuthorizationStatus, context) ?? .single(.authorized), twoStepConfiguration.get(), storyStats, attachBots.get(), starsState, tonState, combineLatest(walletBalance, AppActions.perform(.settingsDictatorStatus, context) ?? .single(nil), lockdownState.get(), FeatureHiddenChatsHooks.context(for: context.account).visibility |> map(\.isPrivate) |> distinctUntilChanged)) |> map { peerView, accounts, appearance, settings, appUpdateState, sessionsCount, unAuthStatus, twoStepConfiguration, storyStats, attachMenuBots, stars, ton, walletAndAssistant -> SettingsRootSource in
            let (walletBalance, dictator, _, hiddenChatsPrivate) = walletAndAssistant
            return settingsRootSource(peerView: peerView, context: context, accounts: accounts.accounts, language: appearance.language, privacySettings: settings.0, proxySettings: settings.1, passportVisible: settings.2, appUpdateState: appUpdateState, sessionsCount: sessionsCount, unAuthStatus: unAuthStatus, twoStepConfiguration: twoStepConfiguration, storyStats: storyStats, attachMenuBots: attachMenuBots, stars: stars, ton: ton, walletBalance: walletBalance, dictator: dictator, hiddenChatsPrivate: hiddenChatsPrivate)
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
        let passport = twoStepConfiguration.get() |> map { configuration -> Bool in
            if case let .set(_, _, hasSecureValues, _) = configuration { return hasSecureValues }
            return false
        }
        settings.set(combineLatest(Signal<AccountPrivacySettings?, NoError>.single(nil) |> then(privacySettings), proxySignal |> mapToSignal { settings in
            context.account.network.connectionStatus |> map { (settings, $0) }
        }, passport))
    }

    private func startBots() {
        let context = self.context
        let bots = combineLatest(context.engine.messages.attachMenuBotsUpdates(), FeatureHiddenChatsHooks.context(for: context.account).visibility) |> map { bots, visibility -> [AttachMenuBot] in
            return bots.filter { visibility.allowsActivity(from: $0.peer.id) }
        } |> deliverOn(prepareQueue)

        let acceptBots = self.attachBots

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
                let icon = context.engine.resources.data(resource: EngineMediaResource(file.resource))
                |> filter { $0.isComplete } |> take(1) |> mapToSignal(attachBotIcon)
                |> deliverOn(prepareQueue) |> map { image -> AccountAttachBot in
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
            acceptBots.set(ready)
        }))
    }
}
