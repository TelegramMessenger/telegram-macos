import AppWiring
import LoomUI
import ImageDecodeXPC
import TelegramContext
import Foundation
import WalletUI
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import CallsUI
import ChatUI
import TelegramCoreBackend
import ChatHistoryModel
import ChatListUI
import WebAppUI
import WidgetSandbox
import InputDataUI
import LoomCore
import PeerInfoUI
import HTMLBubbles
import TelegramCallsCore
import StarsUI
import FeatureScreensUI
import ChatExportUI
import EntertainmentUI
import GalleryUI
import InputView
import TelegramMedia
import TelegramUtils
import GroupCallScreenUI

extension WidgetRequestFailure: @retroactive WalletWidgetFailure {}

extension WalletCall {
    var checked: WalletWidgetCall {
        switch self {
        case let .sendTransaction(transaction, data): return (method, data, transaction.json)
        case let .signData(signature, data): return (method, data, signature.json)
        }
    }
}

private func mapGroupCallJoinResult(_ result: RequestOrJoinGroupCallResult) -> ChatGroupCallJoinResult {
    switch result {
    case let .success(callContext): return .success(callContext)
    case .fail: return .fail
    case let .samePeer(callContext): return .samePeer(callContext)
    }
}

func installChatUIHooks() {
    ChatNavigationHooks.install(makeChatNavigationHooks())
    var hooks = AppHooks.chat
    hooks.pushPeerInfo = { source, context, peerId, threadInfo, stories, mediaMode, albumId, origin in
        PeerInfoSession.push(navigation: source?.navigationController ?? context.bindings.rootNavigation(), context: context.concrete, peerId: peerId, threadInfo: threadInfo, stories: stories, mediaMode: mediaMode, albumId: albumId, analyticsContext: origin)
    }
    hooks.requestOrJoinGroupCall = { context, peerId, joinAs, initialCall, initialInfo, joinHash, reference in
        requestOrJoinGroupCall(context: context.concrete, peerId: peerId, joinAs: joinAs, initialCall: initialCall, initialInfo: initialInfo, joinHash: joinHash, reference: reference) |> map(mapGroupCallJoinResult)
    }
    hooks.createVoiceChat = { context, peerId, canBeScheduled in createVoiceChat(context: context.concrete, peerId: peerId, canBeScheduled: canBeScheduled) }
    hooks.getGroupCallPanelData = { context, peerId in getGroupCallPanelData(context: context.concrete, peerId: peerId) }
    hooks.appIsLocked = { appDelegate.map { $0.lock.map { $0.states |> map(\.isScreenLocked) |> distinctUntilChanged } ?? .single(false) } }
    hooks.appIsLockedValue = { appDelegate.map { $0.lock?.state.isLocked ?? false } }
    hooks.showSingleStory = { StoryModalController.ShowSingleStory(context: $0.concrete, storyId: $1, initialId: $2, emptyCallback: $3, analyticsContext: $4, waiting: ambientInlineWait($0.window)) }
    hooks.updateForumSidebarPane = { context, owner, controller, open in
        if context.isExternal {
            appDelegate?.supportAccountContextValue?.chats.setForumSidebar(context: context.concrete, owner: owner, controller: controller, open: open)
            return
        }
        appDelegate?.enumerateApplicationContexts { applicationContext in
            if applicationContext.context.window === context.window {
                applicationContext.panes.setTopics(owner: owner, page: controller, open: open)
            }
        }
    }
    ChatUIHooks.install(hooks)
}

private func makeOnchainGiftOfferActions(context: any AccountContextProtocol, message: Message) -> ChatOnchainGiftOfferActions? {
    guard let card = StarGiftOnchainOfferCard(message: message) else { return nil }
    let timestamp = context.timestamp
    func action(_ decision: StarGiftOnchainOfferDecision) -> (() -> Void)? {
        guard #available(macOS 10.15, *), card.allows(decision, at: timestamp) else { return nil }
        let action: WalletGiftOfferDecision
        switch decision {
        case .accept: action = .accept
        case .decline: action = .decline
        case .cancel: action = .cancel
        }
        return { WalletUI.resolveStarGiftOnchainOffer(context: context, messageId: card.messageId, decision: action, hooks: walletOnchainGiftHooks) }
    }
    let accept = StarsHooks.shared.restrictGiftResaleToStars ? nil : action(.accept)
    return ChatOnchainGiftOfferActions(originalMessageId: card.originalMessageId, accept: accept, decline: action(.decline), cancel: action(.cancel))
}

private func makeChatNavigationHooks() -> ChatNavigationHooks {
    var hooks = AppHooks.navigation
    hooks.onchainGiftOfferActions = makeOnchainGiftOfferActions
    hooks.widgetWalletAvailable = { context in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return false }
        return widgetWalletAvailable(context)
    }
    HTMLWidgetWallet.open = { context, message, call, complete in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { complete(.failure(.notAllowed)); return }
        openWidgetWallet(context: context, message: message, call: call.checked) { complete($0.map(WidgetRequestAnswer.init(result:))) }
    }
    hooks.requestConferenceCall = { requestOrJoinConferenceCall(context: $0, initialInfo: $1, reference: $2) |> map(mapGroupCallJoinResult) }
    hooks.selectGroupCallJoiner = { selectGroupCallJoiner(context: $0, peerId: $1, completion: $2, waiting: ambientInlineWait($0.window, bound: true)) }
    hooks.applyGroupCallResult = { sharedContext, call in
        guard let call = call as? any GroupCallContextProtocol else { return }
        PhoneCallUIHooks.shared.applyGroupCallResult(sharedContext, call)
    }
    return hooks
}
