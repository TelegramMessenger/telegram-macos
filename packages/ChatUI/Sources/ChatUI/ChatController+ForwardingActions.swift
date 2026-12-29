import ChatModeTypes
import InputDataUI
import SwiftSignalKit
import TelegramCore

extension ChatController {
    func installForwardingActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.forwardMessages = { [weak self] messages in
            guard let self else { return }
            self.chatInteraction.forwardMessagesObserved(messages, analyticsContext: self.chatInteraction.captureAnalyticsContext())
        }

        chatInteraction.presentForwardingPicker = { [weak self] messages, analyticsContext, entry, journey in
            guard let strongSelf = self else {
                journey?.discard()
                return
            }
            if let report = strongSelf.chatInteraction.presentation.reportMode {
                journey?.discard()
                strongSelf.chatInteraction.reportMessages(report, messages.map { $0.id })
                return
            }
            if let customChatContents = strongSelf.chatInteraction.mode.customChatContents, customChatContents.canForwardMessages {
                journey?.discard()
                if let object = customChatContents.forwardObject(messages.map { $0.id }) {
                    strongSelf.chatInteraction.update({ $0.withoutSelectionState() })
                    LoomScreens.present("share.modal", context: object.context, native: ["share": object], window: context.window)
                }
                return
            }
            let messages = messages.map { EngineMessage(messageForForwarding($0)) }
            ChatUIHooks.showForwardPicker(context, messages, { strongSelf.chatInteraction.getMessages($0, $1) |> map { $0.map(EngineMessage.init) } }, analyticsContext: analyticsContext, entry: entry, journey: journey)
        }
    }
}
