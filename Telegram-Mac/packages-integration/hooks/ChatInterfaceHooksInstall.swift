import Cocoa
import InstantPageRendering
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatUI
import TelegramContext
import TelegramMediaUtils
import NewsUI
import AuthUI
import ChatListUI
import PollResultsUI
import ShareUI
import TelegramCallsCore

extension ChatInteraction {
    var context: AccountContext {
        return self.interactionContext as! AccountContext
    }
}

extension SyntaxterTheme: @retroactive ChatInterfaceSyntaxTheme {

}

extension FWDNavigationAction: @retroactive ChatInterfaceForwardAction {

}

extension ShareInlineResultNavigationAction: @retroactive ChatInterfaceInlineResultAction {

}

private func mapChatInterfaceInAppLink(_ link: inAppLink) -> ChatInterfaceInAppLink {
    switch link {
    case let .external(link, confirm):
        return .external(link: link, confirm)
    case let .followResolvedName(link, username, postId, forceProfile, context, action, callback):
        return .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action, callback: callback)
    case let .botInvite(link, _, _, _):
        return .botInvite(link: link)
    case let .joinchat(link, hash, context, callback):
        return .joinchat(link: link, hash, context: context, callback: callback)
    case let .wallpaper(link, context, preview):
        return .wallpaper(link: link, context: context, preview: preview)
    case let .theme(link, context, name):
        return .theme(link: link, context: context, name: name)
    case let .instantView(link, webpage, anchor):
        return .instantView(link: link, webpage: webpage, anchor: anchor)
    default:
        return .other
    }
}

func installChatInterfaceUIHooks() {
    AppActions.register(.chatInterfaceFreezeAlert) { context, _ in
        guard let context = context as? AccountContext else {
            return
        }
        context.freezeAlert()
    }
    AppActions.register(.chatInterfaceResolveUsername) { context, username in
        guard let context = context as? AccountContext else {
            return .single(nil)
        }
        return resolveUsername(username: username, context: context)
    }
    AppActions.register(.chatInterfaceMakeGroupCallPanelData) { context, input in
        let (peerId, isChannel, data) = input
        guard let context = context as? AccountContext else {
            return .single(nil)
        }
        return context.sharedContext.groupCallContext |> take(1) |> mapToSignalPromotingError { groupCallContext in
            return .single(GroupCallPanelData(peerId: peerId, isChannel: isChannel, info: data.info, topParticipants: data.topParticipants, participantCount: data.info.participantCount, activeSpeakers: [], groupCall: groupCallContext))
        }
    }
    AppActions.register(.chatInterfaceSetTempState) { context, input in
        let (state, peerId, threadId) = input
        guard let context = context as? AccountContext else {
            return
        }
        context.setChatInterfaceTempState(state, for: peerId, threadId: threadId)
    }
    AppActions.register(.chatInterfaceInputSource) { context, _ in
        guard let context = context as? AccountContext else {
            preconditionFailure("input source requires a concrete AccountContext")
        }
        return context.sharedContext.inputSource
    }
    AppActions.register(.chatInterfaceShareSwitchInlineQuery) { context, input in
        let (peerTypes, text) = input
        guard let context = context as? AccountContext else {
            return
        }
        let object = ShareCallbackPeerTypesObject(context, peerTypes: peerTypes, callback: { peerIds in
            if let peerId = peerIds.first {
                confirmLockdownChatNavigation(context: context, peerId: peerId) {
                    let controller = ChatAdditionController(context: context, chatLocation: .peer(peerId), initialAction: .inputText(text: .init(inputText: text), behavior: .automatic))
                    context.bindings.rootNavigation().push(controller)
                }
            }
            return .complete()
        })
        if let modal = ShareModalController(object) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.chatInterfaceShowLoginWidgetConfirmation) { context, input in
        let (domain, bot, clientData, flags, subject, matchCodes, userIdHint) = input
        guard let context = context as? AccountContext else {
            return
        }
        let data = LoginWidgetData(
            domain: domain,
            bot: bot,
            clientData: clientData,
            flags: flags,
            subject: subject,
            matchCodes: matchCodes,
            userIdHint: userIdHint
        )
        showLoginWidgetConfirmation(context: context, sharedContext: context.sharedContext, data: data)
    }
    AppActions.register(.chatInterfaceUrlPreviewInAppLink) { context, detectedUrl in
        guard let context = context as? AccountContext else {
            return .other
        }
        let link = inApp(for: detectedUrl.nsstring, context: context, peerId: nil, openInfo: { _, _, _, _ in }, hashtag: { _ in }, command: { _ in }, applyProxy: { _ in }, confirm: false)
        return mapChatInterfaceInAppLink(link)
    }
    AppActions.register(.chatInterfaceNewsFeedEnabled) { context, _ in
        return newsFeedEnabled(context: context)
    }
    installChatInterfaceHooks(ChatInterfaceHooks(executeUrl: { chatInteraction, url in
        execute(inapp: inApp(for: url.nsstring, context: chatInteraction.context, openInfo: chatInteraction.openInfo, hashtag: chatInteraction.modalSearch, command: chatInteraction.sendPlainText, applyProxy: chatInteraction.applyProxy))
    }, executeConfirmedUrl: { chatInteraction, url in
        execute(inapp: inApp(for: url.nsstring, context: chatInteraction.context, openInfo: chatInteraction.openInfo, hashtag: chatInteraction.modalSearch, command: chatInteraction.sendPlainText, applyProxy: chatInteraction.applyProxy, confirm: true))
    }, makeNewPollController: { chatInteraction, isQuiz in
        return NewPollController(chatInteraction: chatInteraction, isQuiz: isQuiz)
    }, makeTopicIconFile: { title, iconColor, isGeneral in
        return ForumUI.makeIconFile(title: title, iconColor: iconColor, isGeneral: isGeneral)
    }, peerIsForum: { peer in
        return peer.isForum
    }))
}
