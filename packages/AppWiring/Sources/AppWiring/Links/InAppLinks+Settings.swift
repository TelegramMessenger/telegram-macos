import CallsUI
import Foundation
import InputDataUI
import SettingsUI
import StarsUI
import SwiftSignalKit
import TelegramCore
import TelegramLinks
import TelegramUtils

extension LinkResolver {
    func settings(_ section: InAppSettingsSection, afterComplete: @escaping (Bool) -> Void) {
        let navigation = context.bindings.rootNavigation()
        func page(_ id: String, focus: String? = nil, native: [String: Any] = [:]) {
            afterComplete(LoomScreens.open(id, context: context, state: focus.map { ["focus": .string($0)] } ?? [:], native: native, presentation: .push, navigation: navigation) != nil)
        }
        func refused(_ text: String = L.unscoped.unknownError) { LoomAppUI.info(text, for: window) }
        func loaded<T, E>(_ signal: Signal<T, E>, _ show: @escaping (T) -> Void) {
            let answer = signal |> map(Optional.init) |> `catch` { _ -> Signal<T?, NoError> in .single(nil) } |> then(.single(nil)) |> take(1)
            _ = pending(answer).start(next: { $0.map(show) ?? refused() })
        }
        switch section {
        case let .page(id, focus): return page(id, focus: focus)
        case let .category(category, focus, stories):
            return afterComplete(LoomScreens.open("settings.notificationcategory", context: context, state: ["category": .string(category), "stories": .bool(stories), "focus": .string(focus)], presentation: .push, navigation: navigation) != nil)
        case .wallpapers: present(LoomScreens.modal("wallpaper.picker", context: context))
        case .terminateSessions:
            LoomAppUI.ask(L.recentSessions.confirmTerminateOthers, for: window) { answer in
                if answer.ok { _ = pending(context.activeSessionsContext.removeOther()).start(error: { refused($0 == .freshReset ? L.recentSessions.errorFreshReset : L.unscoped.unknownError) }) }
            }
        case .folders: return page("settings.folders", native: ["environment": context])
        case .newFolder: return page("settings.folders.folder", native: ["environment": context, "filter": ChatListFilter.new(excludeIds: []), "isNew": true])
        case .password:
            let reset: () -> Void = { [context] in context.bindings.rootNavigation().removeUntil { ($0 as? LoomScreenController)?.screenId == "settings.privacy" } }
            return page("settings.twostep", native: ["resetRoot": reset])
        case .loginEmail:
            loaded(context.engine.auth.twoStepAuthData()) {
                LoomScreens.open("passkeys.setup_email", context: context, state: ["hasPattern": .bool($0.loginEmailPattern != nil)], presentation: .modal)
            }
        case .autoDelete:
            loaded(context.engine.privacy.requestAccountPrivacySettings()) { _ in LoomScreens.open("settings.autoremove", context: context, presentation: .push, navigation: navigation) }
        case let .selectivePrivacy(rule):
            guard let kind = SelectivePrivacySettingsKind(rawValue: rule) else { break }
            loaded(context.engine.privacy.requestAccountPrivacySettings()) {
                LoomScreens.open("settings.privacy.selective", context: context, native: ["rule": PrivacyRuleInput(shortcut: kind, settings: $0)], presentation: .push, navigation: navigation)
            }
        case .enable_log:
            if !Logger.shared.logToFile {
                LoomAppUI.ask(L.log.restartInfo, ok: L.common.restart, for: window) { answer in
                    if answer.ok { _ = pending(updateLoggingSettings(accountManager: context.sharedContext.accountManager) { $0.withUpdatedLogToFile(true) }).start(completed: restartApp) }
                }
            } else {
                LoomAppUI.toast(L.logs.enabled, for: window)
            }
        case .sendGift: multigift(context: context)
        case .giftToSelf: present(LoomScreens.modal("stars.gifting", context: context, native: ["peerId": context.peerId]))
        case .askQuestion:
            loaded(context.engine.peers.supportPeerId() |> mapToSignal { $0.map(Signal.single) ?? .complete() }) { context.pushChat($0, in: navigation) }
        case .faq: _ = pending(resolveFaq(context: context)).start()
        case .privacyPolicy: execute(inapp: .external(link: "https://telegram.org/privacy", true))
        case .search:
            guard let main = context.mainShell else { break }
            main.showPreferences()
            let account = main.settings
            _ = (account.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak account] _ in
                DispatchQueue.main.async { account?.focusSearch(animated: true) }
            })
        case let .business(focus):
            LoomScreens.open("premium.boarding", context: context,
                state: ["sourceName": "businessStandalone", "focus": .string(focus)], presentation: .push, navigation: navigation)
        case .stars: context.showStars(in: window)
        case .topUp: context.showStars(.buy(), in: window)
        case .starStats: return page("monetization.stars", native: ["peerId": context.peerId])
        case .giftStars: multigift(context: context, type: .stars)
        case .earnStars:
            LoomScreens.open("affiliate.programs", context: context, state: ["peerId": .string(String(context.peerId.toInt64()))], presentation: .push, navigation: navigation)
        case .premium: context.showPremium(in: window)
        case .ton: context.showStars(currency: .ton, in: window)
        case .proxy, .addProxy:
            LoomScreens.open("proxy.list", context: context, presentation: .push, navigation: navigation)
            if section == .addProxy {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    LoomScreens.open("proxy.edit", context: context, presentation: .push, navigation: navigation)
                }
            }
        case .calls: context.mainShell?.showCalls()
        case .startCall: showNewCallModal(context: context)
        case let .editProfile(focus):
            return afterComplete(LoomScreens.open("settings.editAccountInfo", context: context, state: ["focus": .string(focus)], presentation: .push) != nil)
        case .changeNumber:
            return afterComplete(LoomScreens.open("settings.phone.intro", context: context, presentation: .modal) != nil)
        case .myStories:
            return page("stories.media.grid", native: ["peerId": context.peerId, "standalone": true])
        case .myProfile: context.openProfile(context.peerId, in: navigation)
        case .qrCode: showQrStudio(context: context, peerId: context.peerId)
        case .general: context.mainShell?.showPreferences()
        case .chat: context.mainShell?.showChatList()
        }
        afterComplete(true)
    }
}
