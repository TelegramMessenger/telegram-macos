import AppAnalytics
import ChatUI
import LockdownDialogs
import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import LoomAppKit; import TelegramTheme
import TelegramContext
import ChatHistoryModel
import ChatModeTypes
import ChatListUI
import DataUsageUI
import InputDataUI
import PremiumUI
import TelegramCoreBackend
import SettingsUI
import StarsUI
import TelegramMedia
import TelegramUtils

extension AccountContextBindings {
    var mainViewController: MainShellSession? {
        return MainShellSession.binding(mainController())
    }
    var entertainmentViewController: LoomScreenHost {
        return entertainment() as! LoomScreenHost
    }
}

extension AccountContext {
    var privacy: Signal<AccountPrivacySettings?, NoError> {
        return bindings.mainViewController?.settingsRoot?.privacySettings ?? .single(nil)
    }

    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {
        bindings.mainViewController?.settingsRoot?.updateMessagesPrivacy(noPaidMessages: noPaidMessages, globalSettings: globalSettings)
    }

    func updatePrivacy(_ updated: SelectivePrivacySettings, kind: SelectivePrivacySettingsKind) {
        bindings.mainViewController?.settingsRoot?.updatePrivacy(updated, kind: kind)
    }

    func freezeAlert() {
        LoomScreens.open("passkeys.frozenaccount", context: self, presentation: .modal)
    }

    func presentStarsTopup(peer: EnginePeer, amount: Int64) {
        showStarsTopup(context: self, source: .reactions(peer, amount), for: self.window)
    }

    func presentStarsDisabledAlert() {
        LoomAppUI.toast(L.chatReaction.starsDisabled, for: self.window)
    }

    func presentOutOfMemoryWarning(freeSpace: UInt64) {
        showOutOfMemoryWarning(window, freeSpace: freeSpace, context: self)
    }

    func navigateToThread(_ threadId: MessageId, fromId: MessageId) {
        let signal = fetchAndPreloadReplyThreadInfo(context: self, subject: .channelPost(threadId))
        _ = withLoomSpinner(signal |> take(1), progress: LoomSpinnerBinding.current, window: window).start(next: { [weak self] result in
            self?.pushReplyThread(result, fromId: fromId)
        })
    }

    func pushReplyThread(_ result: ThreadInfo, fromId: MessageId) {
        let mode: ReplyThreadMode = result.isChannelPost ? .comments(origin: fromId) : .replies(origin: fromId)
        LoomScreens.open("chat.screen", context: self, native: ["location": ChatLocation.thread(result.message), "mode": ChatMode.thread(mode: mode), "focus": ChatFocusTarget(messageId: fromId) as Any, "holder": result.contextHolder as Any], presentation: .push)
    }

    func composeCreateGroup(selectedPeers: Set<PeerId> = Set()) {
        guard !isFrozen else { return freezeAlert() }
        createGroup(with: self, selectedPeers: selectedPeers)
    }

    func composeCreateChannel() {
        guard !isFrozen else { return freezeAlert() }
        createChannel(with: self)
    }

    func composeCreateSecretChat() {
        if isFrozen {
            self.freezeAlert()
        } else {
            let account = self.account
            let window = self.window
            let engine = self.engine
            let confirmationImpl: ([PeerId]) -> Signal<Bool, NoError> = { peerIds in
                if let first = peerIds.first, peerIds.count == 1 {
                    return account.postbox.loadedPeerWithId(first) |> deliverOnMainQueue |> mapToSignal { peer in
                        return LoomAppUI.confirmed(L.compose.confirmStartSecretChat(peer.displayTitle), for: window)
                    }
                }
                return LoomAppUI.confirmed(L.peerInfo.confirmAddMembers1(peerIds.count), for: window)
            }
            let select = LoomPeerPicker.present(window: window, context: self, title: L.compose.selectSecretChat, limit: 1, confirmation: confirmationImpl)

            let authorized = select |> mapToSignal { peerIds -> Signal<PeerId, NoError> in
                guard let peerId = peerIds.first else { return .complete() }
                return confirmLockdownChatSignal(context: self, peerId: peerId, scope: .extended) |> mapToSignal { confirmed in
                    confirmed ? .single(peerId) : .complete()
                }
            }
            let create = authorized |> castError(CreateSecretChatError.self) |> mapToSignal { peerId in
                return engine.peers.createSecretChat(peerId: peerId)
            } |> deliverOnMainQueue

            _ = create.start(next: { [weak self] peerId in
                guard let `self` = self else { return }
                confirmLockdownChat(context: self, peerId: peerId, scope: .extended) { [weak self] in
                    guard let self else { return }
                    LoomScreens.open("chat.screen", context: self, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .push)
                }
            }, error: { [weak self] error in
                guard let context = self else {
                    return
                }
                switch error {
                case .generic:
                    LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
                case .limitExceeded:
                    LoomAppUI.toast(L.login.floodWait, for: context.window)
                case let .premiumRequired(peer):
                    LoomAppUI.toast(L.chat.secretChatPremiumRequired(peer._asPeer().compactDisplayTitle), button: L.alert.learnMore, for: context.window, callback: { _ in
                        prem(with: LoomScreens.controller("premium.boarding", context: context), for: context.window)
                    })
                }
            })
        }
    }
}

func navigateToChat(navigation: LoomNavigationHost?, context: AccountContext, chatLocation:ChatLocation, mode: ChatMode = .history, focusTarget:ChatFocusTarget? = nil, initialAction: ChatInitialAction? = nil, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>? = nil, additional: Bool = false, animated: Bool = true, navigationStyle: ViewControllerStyle? = nil, callback:@escaping(ChatController)->Void = { _ in }, analyticsContext inheritedAnalyticsContext: AnalyticsContext? = nil, newsRecommendationVisit: NewsRecommendationVisit? = nil, instantSelection: Bool = false, canPresent: (() -> Bool)? = nil, present: ((LoomNavigationHost, LoomScreenHost) -> Void)? = nil) {

    let context = appDelegate?.supportAccountContextValue?.getExternalContext(peerId: chatLocation.peerId, accountId: context.account.id) ?? context

    let analyticsContext = inheritedAnalyticsContext.map {
        Analytics.shared.captureContext(engine: context.engine, peerId: chatLocation.peerId, inherited: $0)
    }
    let presentation = analyticsContext?.beginPresentation()
    defer { presentation?.end() }
    let navigation = context.isExternal ? context.bindings.rootNavigation() : navigation
    context.window.makeKeyAndOrderFront(nil)

    let open = { [weak navigation] in
        let delivery = analyticsContext?.beginPresentation()
        defer { delivery?.end() }
        guard let navigation, canPresent?() != false else { return }
        let current = ChatController.binding(navigation.controller)
        if newsRecommendationVisit == nil, current?.newsRecommendationVisit == nil, current?.chatLocation == chatLocation, additional, current?.mode == .history || current?.mode.threadMode != nil {
            if let analyticsContext { current?.inheritAnalyticsContext(analyticsContext) }
            current?.scrollup(force: true)
            current?.chatInteraction.invokeInitialAction(action: initialAction)
            return
        }
        let controller = chatNavigationChild(analyticsContext: analyticsContext) {
            return LoomScreens.controller("chat.screen", context: context, state: ["additional": .bool(additional)], native: ["location": chatLocation, "mode": mode, "focus": focusTarget as Any, "action": initialAction as Any, "holder": chatLocationContextHolder as Any]) as! LoomScreenController
        }
        guard let chat = ChatController.binding(controller) else { return }
        chat.newsRecommendationVisit = newsRecommendationVisit
        if let present {
            present(navigation, controller)
        } else if let canPresent {
            navigation.push(controller, animated, style: navigationStyle, while: canPresent)
        } else {
            navigation.push(controller, animated, style: navigationStyle)
        }
        callback(chat)
    }
    var signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: chatLocation.peerId)) |> take(1) |> deliverOnMainQueue
    if let analyticsContext { signal = analyticsContext.preservingPresentation(signal) }
    _ = signal.start(next: { peer in
        guard canPresent?() != false, let peer = peer?._asPeer() else { return }
        if peer.isCommunity {
            if let controller = LoomScreens.controller("chatlist.community", context: context, state: ["communityId": .string(String(peer.id.toInt64()))]) as? LoomScreenHost {
                let child = chatNavigationChild(analyticsContext: analyticsContext) { controller }
                context.bindings.mainViewController?.chatList.navigationController?.push(child, !instantSelection)
            }
            return
        }
        let openIfAllowed = {
            if ChatController.binding(navigation?.controller)?.chatLocation.peerId == chatLocation.peerId {
                open()
            } else {
                confirmLockdownChat(context: context, peerId: chatLocation.peerId, open: open)
            }
        }
        guard peer.hasSensitiveContent(platform: "ios", contentSettings: context.contentSettings), !context.contentConfig.sensitiveContentEnabled else {
            openIfAllowed()
            return
        }
        let adjustable = context.contentConfig.canAdjustSensitiveContent
        if adjustable, context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false) {
            guard let modal = LoomScreens.modal("account.verifyage", context: context, state: ["country": .string(context.appConfiguration.getStringValue("verify_age_country", orElse: ""))]) else { return }
            LoomScreens.present(chatNavigationChild(analyticsContext: analyticsContext) { modal }, for: context.window)
            return
        }
        let consent = analyticsContext?.beginPresentation()
        LoomAppUI.ask(L.chat.sensitiveContentConfirm, title: L.chat.sensitiveContent, ok: L.chat.sensitiveContentConfirmOk, option: adjustable ? L.chat.sensitiveContentConfirmThird : nil, for: context.window) { answer in
            defer { DispatchQueue.main.async { consent?.end() } }
            guard answer.ok else { return }
            if answer.checked {
                _ = updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: true).start()
            }
            openIfAllowed()
        }
    })
}

private func chatNavigationChild<T: LoomPresentable>(analyticsContext: AnalyticsContext?, create: () -> T) -> T {
    let presentation = analyticsContext?.beginPresentation()
    let controller = create()
    guard let analyticsContext else { return controller }
    if let chat = ChatController.binding(controller as? LoomScreenHost) {
        chat.inheritAnalyticsContext(analyticsContext)
        presentation?.end()
    } else {
        controller.analyticsContext = analyticsContext
        (controller as? LoomScreenModal)?.screen.analyticsContext = analyticsContext
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            presentation?.end()
        }
    }
    return controller
}
