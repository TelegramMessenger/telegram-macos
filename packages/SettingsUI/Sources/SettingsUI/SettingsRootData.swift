import ImageDecodeXPC
import FoundationUtils
import Foundation
import LockdownMode
import TelegramCore
import TelegramEngineBackend
import Localization
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramMedia
import FeatureNavigation
import HiddenChats
import LoomCore

typealias SettingsRootAccountPicker = SettingsAccounts<AccountWithInfo, AccountRecordId>

extension SettingsRootAccountPicker {
    var canAdd: Bool { canAdd(limit: normalAccountsLimit) }
    var requiresPremium: Bool { requiresPremium(limit: normalAccountsLimit) { $0.peer.isPremium } }

    func account(id: Int64) -> AccountWithInfo? {
        accounts.first(where: { $0.account.id.int64 == id && canManage($0.account.id) })
    }
}

struct AccountAttachBot: Equatable {
    let bot: AttachMenuBot
    let icon: LoomPixelImage?
}

private func attachBotIcon(_ resource: EngineMediaResource.ResourceData) -> Signal<LoomPixelImage?, NoError> {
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
    var hasPassport: Bool
    var starsBlocked: Bool
    var stars: StarsAmount?
    var ton: StarsAmount?
    var hasTonTransactions = false
    var dictator: Value?

    var showsWallet: Bool { walletInstalled && walletAvailable }
    var showsPremium: Bool { !accountPicker.premiumBlocked }
    var opensStars: Bool { showsPremium && !starsBlocked && stars != nil }
    var opensTon: Bool { showsPremium && ton != nil }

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

private func settingsRootSource<Context: AccountContextProtocol>(peer: EnginePeer?, context: Context, accounts: [AccountWithInfo], language: TelegramLocalization, privacySettings: AccountPrivacySettings?, proxySettings: (ProxySettings, ConnectionStatus), passportVisible: Bool, sessionsCount: Int, unAuthStatus: NotificationAuthorizationStatus, twoStepConfiguration: TwoStepVeriticationAccessConfiguration?, storyStats: EngineStorySubscriptions?, attachMenuBots: [AccountAttachBot], stars: StarsContext.State?, ton: StarsContext.State?, walletBalance: Int64?, dictator: Value?, hiddenChatsPrivate: Bool = false) -> SettingsRootSource {
    let mainPeer = peer?._asPeer()
    let user = mainPeer as? TelegramUser

    var walletInstalled = false
    if #available(macOS 10.15, *) {
        walletInstalled = AppActions.perform(.featureHasWallet, context) == true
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
        hasPassport: passportVisible,
        starsBlocked: context.appConfiguration.getBoolValue("stars_purchase_blocked", orElse: true),
        stars: stars?.balance,
        ton: ton?.balance,
        hasTonTransactions: ton?.transactions.isEmpty == false,
        dictator: dictator
    )
}

public final class SettingsRootData<Context: AccountContextProtocol>: AccountPrivacyStore {
    let searchRequest = MetaDisposable()
    var catalog: [SettingsSearchableItem<Context>] = []
    let pollNotificationStatus = ValuePromise(true, ignoreRepeated: true)
    private let context: Context
    private let settings: Promise<(AccountPrivacySettings?, (ProxySettings, ConnectionStatus), Bool)> = Promise()
    private let privacy = ValuePromise<AccountPrivacySettings?>(nil, ignoreRepeated: true)
    private let privacyRequest = MetaDisposable()
    private var privacyChanges: LoomPrivacyChanges? { (context as? any LoomAppDataAccountProviding)?.loomAppData.privacyChanges }
    private let twoStepConfiguration = ValuePromise<TwoStepVeriticationAccessConfiguration?>(nil, ignoreRepeated: true)
    private let twoStepRequest = MetaDisposable()
    private let attachBots: ValuePromise<[AccountAttachBot]> = ValuePromise([], ignoreRepeated: true)
    private let lockdownState = ValuePromise(LockdownMode.isEnabled, ignoreRepeated: true)
    private let syncLocalizations = MetaDisposable()
    private let disposables = DisposableSet()
    private var lockdownObserver: NSObjectProtocol?

    init(context: Context) { self.context = context }

    deinit {
        searchRequest.dispose()
        privacyRequest.dispose()
        twoStepRequest.dispose()
        syncLocalizations.dispose()
        disposables.dispose()
        if let lockdownObserver {
            NotificationCenter.default.removeObserver(lockdownObserver)
        }
    }

    public var privacySettings: Signal<AccountPrivacySettings?, NoError> {
        return privacy.get()
    }

    func start() {
        _ = context.webSessions
        combineSettings()
        refreshPrivacy()
        if let privacyChanges {
            disposables.add((privacyChanges.updates |> filter { !$0.isEmpty } |> deliverOnMainQueue).start(next: { [weak self] _ in self?.refreshPrivacy() }))
        }
        syncLocalizations.set(context.engine.localization.synchronizedLocalizationListState().start())
        requestTwoStep()
        startBots()
        lockdownObserver = LockdownMode.observe { [lockdownState] in lockdownState.set($0) }
    }

    func refresh() {
        requestTwoStep()
        refreshPrivacy()
        syncLocalizations.set(context.engine.localization.synchronizedLocalizationListState().start())
    }

    public func updatePrivacySettings(_ mutate: @escaping (inout AccountPrivacySettings) -> Void) {
        _ = (privacy.get() |> deliverOnMainQueue |> take(1)).startStandalone(next: { [weak self] in
            guard let self, var current = $0 else { return }
            mutate(&current)
            self.privacyRequest.set(nil)
            self.privacy.set(current)
        })
    }

    var source: Signal<SettingsRootSource, NoError> {
        let context = self.context
        let sessionsCount = context.activeSessionsContext.state |> map(\.sessions.count)
        let storyStats: Signal<EngineStorySubscriptions, NoError> = .single(EngineStorySubscriptions.init(accountItem: nil, items: [], hasMoreToken: nil)) |> then(context.engine.messages.storySubscriptions(isHidden: false))
        let starsState = Signal<StarsContext.State?, NoError>.single(nil) |> then(context.starsContext.state)
        let tonState = Signal<StarsContext.State?, NoError>.single(nil) |> then(context.tonContext.state)
        let walletBalance: Signal<Int64?, NoError>
        if #available(macOS 10.15, *) {
            walletBalance = .single(nil) |> then(AppActions.perform(.settingsWalletBalance, context) ?? .single(nil))
        } else {
            walletBalance = .single(nil)
        }
        let authorization = AppActions.perform(.notificationAuthorizationStatus, context) ?? .single(.authorized)
        let notifications = Signal<NotificationAuthorizationStatus, NoError>.single(.authorized) |> then(pollNotificationStatus.get() |> mapToSignal { $0 ? authorization : .complete() }) |> distinctUntilChanged
        return combineLatest(queue: prepareQueue, context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId)), context.sharedContext.activeAccountsWithInfo, appearanceSignal, settings.get(), sessionsCount, notifications, twoStepConfiguration.get(), storyStats, attachBots.get(), starsState, tonState, combineLatest(walletBalance, AppActions.perform(.settingsDictatorStatus, context) ?? .single(nil), lockdownState.get(), HiddenChatsContext.context(for: context.account).visibility |> map(\.isPrivate) |> distinctUntilChanged)) |> map { peer, accounts, appearance, settings, sessionsCount, unAuthStatus, twoStepConfiguration, storyStats, attachMenuBots, stars, ton, walletAndAssistant -> SettingsRootSource in
            let (walletBalance, dictator, _, hiddenChatsPrivate) = walletAndAssistant
            return settingsRootSource(peer: peer, context: context, accounts: accounts.accounts, language: appearance.language, privacySettings: settings.0, proxySettings: settings.1, passportVisible: settings.2, sessionsCount: sessionsCount, unAuthStatus: unAuthStatus, twoStepConfiguration: twoStepConfiguration, storyStats: storyStats, attachMenuBots: attachMenuBots, stars: stars, ton: ton, walletBalance: walletBalance, dictator: dictator, hiddenChatsPrivate: hiddenChatsPrivate)
        } |> deliverOnMainQueue
    }

    private func requestTwoStep() {
        twoStepRequest.set(context.engine.auth.twoStepVerificationConfiguration().start(next: { [twoStepConfiguration] in
            twoStepConfiguration.set(.init(configuration: $0))
        }))
    }

    public func refreshPrivacy() {
        let settings = context.engine.privacy.requestAccountPrivacySettings(), changes = privacyChanges, sending = changes?.rows ?? .single([])
        let first = combineLatest(sending, privacy.get()) |> take(1) |> mapToSignal { $0.isEmpty ? .complete() : $1.map(Signal.single) ?? settings }
        let saved = sending |> filter(\.isEmpty) |> take(1) |> mapToSignal { _ in settings }
        privacyRequest.set((first |> then(saved) |> deliverOnMainQueue).start(next: { [privacy] in privacy.set(changes?.laid(over: $0) ?? $0) }))
    }

    func combineSettings() {
        let context = self.context
        let proxySignal = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { view in
            view.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
        }
        let passport = twoStepConfiguration.get() |> map { configuration -> Bool in
            if case let .set(_, _, hasSecureValues, _) = configuration { return hasSecureValues }
            return false
        }
        settings.set(combineLatest(privacy.get(), proxySignal |> mapToSignal { settings in
            context.account.network.connectionStatus |> map { (settings, $0) }
        }, passport))
    }

    private func startBots() {
        let context = self.context
        let bots = combineLatest(context.engine.messages.attachMenuBotsUpdates(), HiddenChatsContext.context(for: context.account).visibility) |> map { bots, visibility -> [AttachMenuBot] in
            return bots.filter { visibility.allowsActivity(from: $0.peer.id) }
        } |> deliverOn(prepareQueue)

        let acceptBots = self.attachBots

        var loading = Set<MediaResourceId>()
        var decodedIcons: [MediaResourceId: LoomPixelImage] = [:]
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
