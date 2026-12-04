import ImageDecodeXPC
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
import InputDataUI
import LoomCore
import AlertsUI
import LocalAnimations
import ChatModeTypes
import CurrencyFormat
import HiddenChats

final class SettingsNavigationHistory: NavigationToolbarHistoryProvider {
    private static let trackableSections: Set<String> = [
        "info", "stories", "general", "notifications", "privacy", "data",
        "sessions", "appearance", "language", "stickers", "filters",
        "proxy", "update", "passport"
    ]

    private static let screenToSection: [String: String] = [
        "settings.editAccountInfo": "info",
        "settings.general": "general",
        "settings.notifications": "notifications",
        "settings.privacy": "privacy",
        "settings.data_storage": "data",
        "settings.sessions": "sessions",
        "settings.appearance": "appearance",
        "settings.language": "language",
        "stickers.installed": "stickers",
        "settings.folders": "filters",
        "proxy.list": "proxy",
        "settings.appupdate": "update",
        "passport.main": "passport",
        "premium.boarding": "business",
    ]

    static func isRootSectionScreen(_ screenId: String) -> Bool {
        screenToSection[screenId] != nil || screenId.hasPrefix("business.")
    }

    private static let toolbarScreenPrefixes = [
        "settings.", "storage.", "sessions.", "stickers.", "proxy.",
        "appearance.", "business.", "passport.", "hiddenchats."
    ]

    private static let protectedScreenPrefixes = [
        "settings.twostep", "settings.passcode", "passport.", "hiddenchats."
    ]

    func showsToolbar(for controller: ViewController) -> Bool {
        guard let id = (controller as? LoomScreenController)?.screenId, id != "settings.root" else { return false }
        return id == "calls.settings" || SettingsNavigationHistory.toolbarScreenPrefixes.contains(where: id.hasPrefix)
    }

    func canReopenWithForward(_ controller: ViewController) -> Bool {
        guard let id = (controller as? LoomScreenController)?.screenId else { return false }
        return !SettingsNavigationHistory.protectedScreenPrefixes.contains(where: id.hasPrefix)
    }

    private var sections: [String] = []
    private var cursor: Int = -1
    private var replaying = false

    private let ownPeerId: PeerId
    private let isSingleLayout: () -> Bool
    private let openSection: (String) -> Void

    init(ownPeerId: PeerId, isSingleLayout: @escaping () -> Bool, openSection: @escaping (String) -> Void) {
        self.ownPeerId = ownPeerId
        self.isSingleLayout = isSingleLayout
        self.openSection = openSection
    }

    static func isSection(_ id: String) -> Bool {
        trackableSections.contains(id)
    }

    func recordSection(_ id: String) {
        guard !replaying, SettingsNavigationHistory.trackableSections.contains(id) else { return }
        if cursor >= 0 && cursor < sections.count && sections[cursor] == id {
            return
        }
        if cursor + 1 < sections.count {
            sections.removeSubrange((cursor + 1)...)
        }
        sections.append(id)
        if sections.count > 30 {
            sections.removeFirst()
        }
        cursor = sections.count - 1
    }

    func didSelect(controller: ViewController, in navigation: NavigationViewController) {
        if navigation.stackCount > 2 {
            if !replaying && !navigation.hasForwardStack && cursor >= 0 && cursor + 1 < sections.count {
                sections.removeSubrange((cursor + 1)...)
            }
            return
        }
        if let screenId = (controller as? LoomScreenController)?.screenId,
           let section = SettingsNavigationHistory.screenToSection[screenId] {
            recordSection(section)
        } else if let peerController = controller as? SettingsPeerInfoController, peerController.peerId == ownPeerId {
            recordSection("stories")
        }
    }

    var canNavigateBack: Bool {
        cursor > 0 || isSingleLayout()
    }

    var canNavigateForward: Bool {
        !isSingleLayout() && cursor >= 0 && cursor + 1 < sections.count
    }

    func navigateBack(in navigation: NavigationViewController) {
        if isSingleLayout() {
            navigation.back()
            return
        }
        if cursor > 0 {
            cursor -= 1
            let target = sections[cursor]
            replaying = true
            openSection(target)
            replaying = false
            navigation.refreshPersistentToolbarHistory()
        }
    }

    func navigateForward(in navigation: NavigationViewController) {
        guard canNavigateForward else { return }
        cursor += 1
        let target = sections[cursor]
        replaying = true
        openSection(target)
        replaying = false
        navigation.refreshPersistentToolbarHistory()
    }
}

enum SettingsRootAction {
    case editAccount
    case setStatus
    case setProfileColor(Peer)
    case set2Fa(TwoStepVeriticationAccessConfiguration?)
    case account(AccountWithInfo)
    case addAccount([AccountWithInfo])
    case stories
    case wallet
    case bot(AttachMenuBot)
    case proxy
    case general
    case notifications
    case privacy(AccountPrivacySettings?, TwoStepVeriticationAccessConfiguration?)
    case data
    case sessions
    case appearance
    case language
    case stickers
    case filters
    case update
    case passport(Peer)
    case premium
    case business
    case gift
    case stars
    case ton
    case faq
    case ask
    case dictator
    case about

    var name: String {
        switch self {
        case .editAccount: return "editAccount"
        case .setStatus: return "setStatus"
        case .setProfileColor: return "setProfileColor"
        case .set2Fa: return "set2Fa"
        case let .account(info): return "account:\(info.account.id.int64)"
        case .addAccount: return "addAccount"
        case .stories: return "stories"
        case .wallet: return "wallet"
        case let .bot(bot): return "bot:\(bot.peer.id.toInt64())"
        case .proxy: return "proxy"
        case .general: return "general"
        case .notifications: return "notifications"
        case .privacy: return "privacy"
        case .data: return "data"
        case .sessions: return "sessions"
        case .appearance: return "appearance"
        case .language: return "language"
        case .stickers: return "stickers"
        case .filters: return "filters"
        case .update: return "update"
        case .passport: return "passport"
        case .premium: return "premium"
        case .business: return "business"
        case .gift: return "gift"
        case .stars: return "stars"
        case .ton: return "ton"
        case .faq: return "faq"
        case .ask: return "ask"
        case .dictator: return "dictator"
        case .about: return "about"
        }
    }

    static func resolve(_ id: String, source: SettingsRootSource) -> SettingsRootAction? {
        switch id {
        case "info": return source.user != nil ? .editAccount : nil
        case "setStatus": return source.showsStatus ? .setStatus : nil
        case "setProfileColor": return source.peer.map { SettingsRootAction.setProfileColor($0) }
        case "set2Fa": return source.protectsAccount ? .set2Fa(source.twoStep) : nil
        case "addAccount": return source.addAccountTargets.map { SettingsRootAction.addAccount($0) }
        case "stories": return .stories
        case "wallet": return source.showsWallet ? .wallet : nil
        case "proxy": return source.proxyStatus != nil ? .proxy : nil
        case "general": return .general
        case "notifications": return .notifications
        case "privacy": return .privacy(source.privacy, source.twoStep)
        case "data": return .data
        case "sessions": return .sessions
        case "appearance": return .appearance
        case "language": return .language
        case "stickers": return .stickers
        case "filters": return .filters
        case "update": return source.updateText != nil ? .update : nil
        case "passport": return source.passport.map { SettingsRootAction.passport($0) }
        case "premium": return source.showsPremium ? .premium : nil
        case "business": return source.showsPremium ? .business : nil
        case "gift": return source.showsPremium ? .gift : nil
        case "stars": return source.stars != nil ? .stars : nil
        case "ton": return source.ton != nil ? .ton : nil
        case "faq": return .faq
        case "ask": return .ask
        case "dictator": return source.dictatorStatus != nil ? .dictator : nil
        case "about": return .about
        default:
            if id.hasPrefix("account:"), let accountId = Int64(id.dropFirst("account:".count)), let info = source.account(id: accountId) {
                return .account(info)
            }
            if id.hasPrefix("bot:"), let bot = source.bots.first(where: { "bot:\($0.bot.peer.id.toInt64())" == id }) {
                return .bot(bot.bot)
            }
            return nil
        }
    }
}

extension SettingsRootLoom {
    func presentController(_ controller: ViewController, main: Bool) {
        let navigation = context.bindings.rootNavigation()
        navigation.push(controller, !main || context.layout == .single, clearStack: main)
    }

    func openEditAccount() {
        let first: Atomic<Bool> = Atomic(value: true)
        let present: (ViewController) -> Void = { [weak self] controller in
            self?.presentController(controller, main: first.swap(false))
        }
        if let controller = LoomScreens.controller("settings.editAccountInfo", context: context, native: ["push": present]) {
            present(controller)
        }
    }

    func openQrStudio(anchorId: String) {
        let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: host.inheritedAnalyticsContext())
        SettingsAppActions.openQrStudioObserved(context, modalMorphSource(anchorId), analyticsContext: analyticsContext)
    }

    func openStory(_ initialId: StoryInitialIndex?) {
        let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: host.inheritedAnalyticsContext())
        SettingsAppActions.showStoriesObserved(context, false, initialId, true, analyticsContext: analyticsContext)
    }

    func openWebBot(_ bot: AttachMenuBot) {
        let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: host.inheritedAnalyticsContext())
        SettingsAppActions.openWebBotObserved(context, bot, analyticsContext: analyticsContext)
    }

    func setStatus(_ control: Control, _ peer: TelegramUser) {
        let context = self.context
        let callback: (TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?) -> Void = { file, starGift, timeout, fromRect in
            SettingsHooks.shared.setReactionStatus(context, file, peer, context.timestamp, timeout, fromRect, starGift)
        }
        if control.popover == nil, let controller = LoomScreens.controller(
            "premium.status",
            context: context,
            state: ["mode": .string("status")],
            native: ["peer": peer, "callback": callback]
        ) {
            controller.bar = .init(height: 0)
            controller._frameRect = NSMakeRect(0, 0, 350, 300)
            showPopover(for: control, with: controller, edge: .maxY, inset: NSMakePoint(-80, -35), static: true, animationMode: .reveal)
        }
    }

    func openTwoStep(_ configuration: TwoStepVeriticationAccessConfiguration?) {
        let context = self.context
        let twoStep = TwoStepLoomLibrary.screen(.access(configuration))
        let presentController: (ViewController, Bool, Bool) -> Void = { controller, isRoot, animated in
            let navigation = context.bindings.rootNavigation()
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
            context.bindings.rootNavigation().push(controller)
        }
    }

    func openPremium(business: Bool) {
        let context = self.context
        let navigation = context.bindings.rootNavigation()
        if business, context.isPremium {
            if (navigation.controller as? LoomScreenController)?.screenId != "premium.boarding", let controller = AppActions.perform(.settingsMakePremiumBoardingController, context, .businessStandalone) ?? nil {
                navigation.push(controller, false)
            }
        } else {
            AppActions.perform(.settingsShowPremiumBoarding, context, (business ? .business : .settings, false, context.window, modalMorphSource(business ? "business" : "premium")))
        }
    }

    func giftPremium() {
        AppActions.perform(.settingsShowMultigift, context, modalMorphSource("gift"))
    }

    func addAccount(_ accounts: [AccountWithInfo]) {
        let context = self.context
        let testingEnvironment = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        let hasPremium = accounts.contains(where: { $0.peer.isPremium })
        if accounts.count == normalAccountsLimit {
            if hasPremium {
                context.sharedContext.beginNewAuth(testingEnvironment: testingEnvironment)
            } else {
                AppActions.perform(.settingsShowPremiumLimit, context, .accounts(accounts.count))
            }
        } else {
            context.sharedContext.beginNewAuth(testingEnvironment: testingEnvironment)
        }
    }

    func openWallet() {
        let context = self.context
        if #available(macOS 10.15, *) {
            AppActions.perform(.settingsWithWalletAvailability, context, { [weak self, weak context] available in
                guard let self, let context else { return }
                guard available else {
                    showModalText(for: context.window, text: L.account.viewControllerWalletUnavailable)
                    return
                }
                AppActions.perform(.settingsShowWallet, context, (context.window, self.modalMorphSource("wallet")))
            })
        }
    }

    func perform(_ action: SettingsRootAction) {
        let context = self.context
        switch action {
        case .editAccount:
            openEditAccount()
        case .setStatus:
            showStatusPopover()
        case let .setProfileColor(peer):
            if let controller = LoomScreens.controller("settings.selectcolor.parent", context: context, native: ["peer": peer]) {
                context.bindings.rootNavigation().push(controller)
            }
        case let .set2Fa(configuration):
            openTwoStep(configuration)
        case let .account(info):
            if info.account.id == context.account.id {
                AppActions.perform(.hiddenChatsLeave, context)
            } else {
                context.sharedContext.switchToAccount(id: info.account.id, action: nil)
            }
        case let .addAccount(accounts):
            addAccount(accounts)
        case .stories:
            AppActions.perform(.settingsPushPeerInfo, context, (context.bindings.rootNavigation(), context.peerId, false))
        case .wallet:
            openWallet()
        case let .bot(bot):
            openWebBot(bot)
        case .proxy:
            let push: (ViewController) -> Void = { [weak self] controller in
                self?.presentController(controller, main: false)
            }
            if let controller = LoomScreens.controller("proxy.list", context: context, native: ["pushController": push]) {
                presentController(controller, main: true)
            }
        case .general:
            if let controller = LoomScreens.controller("settings.general", context: context) {
                presentController(controller, main: true)
            }
        case .notifications:
            if let controller = LoomScreens.controller("settings.notifications", context: context) {
                presentController(controller, main: true)
            }
        case let .privacy(privacySettings, twoStep):
            if let controller = LoomScreens.controller("settings.privacy", context: context, state: ["focus": .string(LockdownMode.isEnabled ? "lockdown" : "")], native: ["initialSettings": privacySettings as Any, "twoStep": twoStep as Any]) {
                presentController(controller, main: true)
            }
        case .data:
            if let controller = LoomScreens.controller("settings.data_storage", context: context) {
                presentController(controller, main: true)
            }
        case .sessions:
            if let controller = LoomScreens.controller("settings.sessions", context: context) {
                presentController(controller, main: true)
            }
        case .appearance:
            if let controller = AppAppearanceViewController(context: context) {
                presentController(controller, main: true)
            }
        case .language:
            if let controller = LoomScreens.controller("settings.language", context: context) {
                presentController(controller, main: true)
            }
        case .stickers:
            if let controller = LoomScreens.controller("stickers.installed", context: context) {
                presentController(controller, main: true)
            }
        case .filters:
            if let controller = AppActions.perform(.settingsMakeChatListFiltersListController, context) {
                presentController(controller, main: true)
            }
        case .update:
            SettingsHooks.shared.pushAppUpdate(context.bindings.rootNavigation())
        case let .passport(peer):
            if let controller = AppActions.perform(.settingsMakePassportController, context, peer) ?? nil {
                presentController(controller, main: true)
            }
        case .premium:
            openPremium(business: false)
        case .business:
            openPremium(business: true)
        case .gift:
            giftPremium()
        case .stars:
            AppActions.perform(.settingsShowStarsList, context, (.stars, modalMorphSource("stars")))
        case .ton:
            AppActions.perform(.settingsShowStarsList, context, (.ton, modalMorphSource("ton")))
        case .faq:
            AppActions.perform(.settingsOpenFaq, context)
        case .ask:
            showSettingsAskQuestion(for: context.window, completion: { [weak self] result in
                switch result {
                case .basic:
                    _ = showModalProgress(signal: context.engine.peers.supportPeerId(), for: context.window).start(next: { peerId in
                        if let peerId = peerId {
                            confirmLockdownChatNavigation(context: context, peerId: peerId) {
                                if let controller = AppActions.perform(.settingsMakeChatController, context, .peer(peerId)) {
                                    self?.presentController(controller, main: true)
                                }
                            }
                        }
                    })
                case .thrid:
                    AppActions.perform(.settingsOpenFaq, context)
                }
            })
        case .dictator:
            AppActions.perform(.settingsDictatorOpen, context)
        case .about:
            copyToClipboard(APP_VERSION_STRING)
            showModalText(for: context.window, text: L.context.alertCopied)
        }
    }

    func accountMenuItems(_ info: AccountWithInfo) -> [ContextMenuItem] {
        let context = self.context
        if info.account.id == context.account.id {
            return []
        }
        var items: [ContextMenuItem] = []
        items.append(ContextMenuItem(L.account.openInWindow, handler: {
            AppActions.perform(.settingsOpenAccount, context, info.account.id)
        }, itemImage: MenuAnimation.menu_open_profile.value))
        items.append(ContextSeparatorItem())
        items.append(ContextMenuItem(L.accountSettings.deleteAccount, handler: {
            verifyAlert_button(for: context.window, information: L.account.confirmLogoutText, successHandler: { _ in
                _ = logoutFromAccount(id: info.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
            })
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        return items
    }
}

func showSettingsAskQuestion(for window: Window, completion: @escaping (ConfirmResult) -> Void) {
    let data = ModalAlertData(title: appName, info: L.account.confirmAskQuestion, ok: L.alert.ok,
        mode: .confirm(text: L.account.confirmGoToFaq, isThird: true))
    _ = showDismissableModalAlert(for: window, data: data, layout: .init(horizontalInset: 0, usesFullHeaderInset: true), completion: { result in
        completion(result.selected[0] == true ? .thrid : .basic)
    })
}
