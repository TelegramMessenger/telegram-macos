import AppAnalytics
import Foundation; import PlatformServices
import HiddenChats
import LockdownDialogs
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomUI

enum SettingsRootAction {
    case editAccount
    case setStatus
    case setProfileColor(EnginePeer)
    case set2Fa(TwoStepVeriticationAccessConfiguration?)
    case account(AccountWithInfo)
    case accountWindow(AccountWithInfo)
    case accountLogout(AccountWithInfo)
    case addAccount
    case accountLimit(Int)
    case profile(inSettings: Bool)
    case bot(AttachMenuBot)
    case proxy
    case privacy(AccountPrivacySettings?, TwoStepVeriticationAccessConfiguration?)
    case filters
    case update
    case premium
    case business
    case gift
    case stars
    case ton
    case dictator

    static func resolve(_ id: String, source: SettingsRootSource) -> SettingsRootAction? {
        switch id {
        case "info": return source.user != nil ? .editAccount : nil
        case "setStatus": return source.showsStatus ? .setStatus : nil
        case "setProfileColor": return source.peer.map { .setProfileColor(EnginePeer($0)) }
        case "set2Fa": return source.passwordSetupRequested && source.passwordNotConfigured ? .set2Fa(source.twoStep) : nil
        case "addAccount":
            let picker = source.accountPicker
            guard picker.canAdd else { return nil }
            return picker.requiresPremium ? .accountLimit(picker.accounts.count) : .addAccount
        case "beginAddingAccount":
            return source.accountPicker.canAdd && !source.accountPicker.requiresPremium ? .addAccount : nil
        case "showAccountLimit":
            let picker = source.accountPicker
            return picker.canAdd && picker.requiresPremium ? .accountLimit(picker.accounts.count) : nil
        case "stories", "myAccount": return .profile(inSettings: id == "myAccount")
        case "proxy": return source.proxy.servers > 0 ? .proxy : nil
        case "privacy": return .privacy(source.privacy, source.twoStep)
        case "filters": return .filters
        case "update": return source.accountPicker.support ? nil : .update
        case "premium": return source.showsPremium ? .premium : nil
        case "business": return source.showsPremium ? .business : nil
        case "gift": return source.showsPremium ? .gift : nil
        case "stars": return source.opensStars ? .stars : nil
        case "ton": return source.opensTon ? .ton : nil
        case "dictator": return source.dictator != nil ? .dictator : nil
        default:
            for (prefix, make): (String, (AccountWithInfo) -> Self) in [
                ("account:", Self.account), ("accountWindow:", Self.accountWindow), ("accountLogout:", Self.accountLogout),
            ] where id.hasPrefix(prefix) {
                return Int64(id.dropFirst(prefix.count)).flatMap(source.accountPicker.account(id:)).map(make)
            }
            if id.hasPrefix("bot:"), let bot = source.attachedBots.first(where: { "bot:\($0.bot.peer.id.toInt64())" == id && source.opensBot($0.bot) }) {
                return .bot(bot.bot)
            }
            return nil
        }
    }
}

extension SettingsRootLoom {
    private func capturedAnalyticsContext() -> AnalyticsContext {
        Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: screen?.analyticsContext)
    }

    func presentController(_ controller: LoomScreenHost, main: Bool) {
        if let navigation = modalNavigation {
            LoomScreens.open(controller, in: navigation)
            return
        }
        let pages = context.bindings.rootNavigation(), animated = context.layout == .single
        if main { pages.replacing { pages.push(controller, animated, clearStack: true) } } else { pages.push(controller) }
    }

    func openEditAccount() {
        if let controller = LoomScreens.controller("settings.editAccountInfo", context: context) as? LoomScreenHost {
            presentController(controller, main: true)
        }
    }

    func openQrStudio(anchorId: String) {
        SettingsAppActions.openQrStudioObserved(context, modalMorphSource(anchorId), analyticsContext: capturedAnalyticsContext())
    }

    func openStory(_ initialId: StoryInitialIndex?) {
        SettingsAppActions.showStoriesObserved(context, false, initialId, true, analyticsContext: capturedAnalyticsContext())
    }

    func setStatus(_ control: LoomPresentationHost, _ peer: TelegramUser) {
        LoomScreens.popover("premium.status", for: control, context: context, state: ["mode": .string("status")], native: ["peer": peer])
    }

    func openHelp(_ kind: String, fromSearch: Bool, call: LoomCall) {
        let context = self.context
        if kind == "support" {
            call.complete(context.engine.peers.supportPeerId() |> take(1), value: { [weak self] peerId in
                if let peerId { self?.openSupportChat(peerId, fromSearch: fromSearch) } else { LoomAppUI.info(L.unscoped.unknownError, for: context.window) }
                return .null
            })
        } else {
            call.complete(resolveFaq(context: context))
        }
    }

    private func openSupportChat(_ peerId: EnginePeer.Id, fromSearch: Bool) {
        let context = self.context
        confirmLockdownChatNavigation(context: context, peerId: peerId) { [weak self] in
            guard let controller = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as? LoomScreenController else { return }
            if fromSearch {
                presentSettingsSearchController(controller, context: context)
            } else {
                self?.presentController(controller, main: true)
            }
        }
    }

    func openWallet(call: LoomCall) {
        guard #available(macOS 10.15, *), source?.showsWallet == true else { return call.reply() }
        AppActions.perform(.settingsWithWalletAvailability, context, { [weak self] available in
            guard let self else { return call.reply() }
            guard available else { return call.fail(.string("unavailable")) }
            AppActions.perform(.settingsShowWallet, self.context, (self.context.window, self.modalMorphSource("wallet")))
            call.reply()
        })
    }

    func perform(_ action: SettingsRootAction, focus: String = "") {
        let context = self.context
        switch action {
        case .editAccount:
            openEditAccount()
        case .setStatus:
            showStatusPopover()
        case let .setProfileColor(peer):
            if let controller = LoomScreens.controller("settings.selectcolor.parent", context: context, native: ["peer": peer]) as? LoomScreenHost {
                presentController(controller, main: false)
            }
        case let .set2Fa(configuration):
            openSettingsTwoStep(configuration, context: context) { context.bindings.rootNavigation() }
        case let .account(info):
            if info.account.id == context.account.id {
                HiddenChatsEntry.shared.leave?(context.account)
            } else {
                context.sharedContext.switchToAccount(id: info.account.id, action: nil)
            }
        case let .accountWindow(info):
            if info.account.id != context.account.id {
                context.sharedContext.openAccount(id: info.account.id)
            }
        case let .accountLogout(info):
            if info.account.id != context.account.id {
                _ = logoutFromAccount(id: info.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
            }
        case .addAccount:
            let testingEnvironment = Platform.current.input.currentEvent?.modifiers.contains(.command) == true
            context.sharedContext.beginNewAuth(testingEnvironment: testingEnvironment)
        case let .accountLimit(count):
            AppActions.perform(.featureShowPremiumLimit, context, (.accounts(count), nil))
        case let .profile(inSettings):
            let navigation = inSettings ? modalNavigation : nil
            context.openProfile(context.peerId, in: navigation, animated: navigation != nil)
        case let .bot(bot):
            SettingsAppActions.openWebBotObserved(context, bot, analyticsContext: capturedAnalyticsContext())
        case .proxy:
            let push: (LoomScreenHost) -> Void = { [weak self] in self?.presentController($0, main: false) }
            if let controller = LoomScreens.controller("proxy.list", context: context, native: ["pushController": push]) as? LoomScreenHost {
                presentController(controller, main: true)
            }
        case let .privacy(privacySettings, twoStep):
            if let controller = LoomScreens.controller("settings.privacy", context: context, state: ["focus": .string(focus)], native: ["initialSettings": privacySettings as Any, "twoStep": twoStep as Any]) as? LoomScreenHost {
                presentController(controller, main: true)
            }
        case .filters:
            if let controller = LoomScreens.controller("settings.folders", context: context, native: ["environment": context]) as? LoomScreenHost {
                presentController(controller, main: true)
            }
        case .update:
            if let controller = LoomScreens.controller("settings.appupdate", context: context) as? LoomScreenHost {
                presentController(controller, main: true)
            }
        case .premium, .business:
            let business = { if case .business = action { return true }; return false }()
            let navigation = context.bindings.rootNavigation()
            if business, context.isPremium {
                if (navigation.controller as? LoomScreenController)?.screenId != "premium.boarding", let controller = LoomScreens.controller("premium.boarding", context: context, state: ["sourceName": "businessStandalone"]) as? LoomScreenHost {
                    LoomScreens.open(controller, in: navigation, animated: false)
                }
            } else {
                context.showPremium(business ? .business : .settings, from: loomView.map { .element(business ? "business" : "premium", in: $0) } ?? .automatic)
            }
        case .gift:
            AppActions.perform(.featureShowMultigift, context, ([], { [source = modalMorphSource("gift")] in source()?.appKitView }))
        case .stars:
            context.showStars(from: loomView.map { .element("stars", in: $0) } ?? .automatic)
        case .ton:
            context.showStars(currency: .ton, from: loomView.map { .element("ton", in: $0) } ?? .automatic)
        case .dictator:
            AppActions.perform(.settingsDictatorOpen, context)
        }
    }
}

