import LoomAppKit
import TelegramUtils
import SwiftSignalKit
import ChatUI
import TelegramContext
import TelegramMedia
import NewsUI
import AuthUI
import FeatureScreensUI
import TelegramCallsCore
import InputDataUI

extension ChatInteraction {
    var context: AccountContext {
        return self.interactionContext as! AccountContext
    }
}

func installChatInterfaceUIHooks() {
    registerForAccount(.chatInterfaceFreezeAlert) { context, _ in
        context.freezeAlert()
    }
    registerForAccount(.chatInterfaceResolveUsername, whenUnavailable: .single(nil)) { context, username in
        return resolveUsername(username: username, context: context)
    }
    registerForAccount(.chatInterfaceMakeGroupCallPanelData, whenUnavailable: .single(nil)) { context, input in
        let (peerId, isChannel, data) = input
        return context.sharedContext.groupCallContext |> take(1) |> mapToSignalPromotingError { groupCallContext in
            return .single(GroupCallPanelData(peerId: peerId, isChannel: isChannel, info: data.info, topParticipants: data.topParticipants, participantCount: data.info.participantCount, activeSpeakers: [], groupCall: groupCallContext))
        }
    }
    registerForAccount(.chatInterfaceSetTempState) { context, input in
        let (state, peerId, threadId) = input
        context.setChatInterfaceTempState(state, for: peerId, threadId: threadId)
    }
    registerForConcreteAccount(.chatInterfaceInputSource) { context, _ in context.sharedContext.inputSource }
    registerForAccount(.chatInterfaceShareSwitchInlineQuery) { context, input in
        let (peerTypes, text) = input
        let object = ShareCallbackPeerTypesObject(context, peerTypes: peerTypes, callback: { peerIds in
            if let peerId = peerIds.first {
                openChatWithLockdown(context, peerId: peerId, initialAction: .inputText(text: .init(inputText: text), behavior: .automatic))
            }
            return .complete()
        })
        LoomScreens.present("share.modal", context: object.context, native: ["share": object], window: context.window)
    }
    registerForAccount(.chatInterfaceShowLoginWidgetConfirmation) { context, input in
        let (domain, bot, clientData, flags, subject, matchCodes, userIdHint) = input
        let data = LoginWidgetData(
            domain: domain,
            bot: bot,
            clientData: clientData,
            flags: flags,
            subject: subject,
            matchCodes: matchCodes,
            userIdHint: userIdHint
        )
        showLoginWidgetConfirmation(context: context, data: data)
    }
    AppActions.register(.chatInterfaceNewsFeedEnabled) { context, _ in
        return newsFeedEnabled(context: context)
    }
    ChatInterfaceHooks.install(ChatInterfaceHooks(executeUrl: { chatInteraction, url in
        execute(inapp: inApp(for: url.nsstring, context: chatInteraction.context, openInfo: chatInteraction.openInfo, hashtag: chatInteraction.modalSearch, command: chatInteraction.sendPlainText, applyProxy: chatInteraction.applyProxy))
    }, executeConfirmedUrl: { chatInteraction, url in
        execute(inapp: inApp(for: url.nsstring, context: chatInteraction.context, openInfo: chatInteraction.openInfo, hashtag: chatInteraction.modalSearch, command: chatInteraction.sendPlainText, applyProxy: chatInteraction.applyProxy, confirm: true), progress: LoomSpinnerBinding.current)
    }))
}
