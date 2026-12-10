import TGUIKit
import Postbox
import MessageUtils
import AppAnalytics

extension ChatController {
    func installForwardingActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.forwardMessages = { [weak self] messages in
            guard let self else { return }
            self.chatInteraction.forwardMessagesObserved(messages, analyticsContext: self.chatInteraction.captureAnalyticsContext())
        }

        let presentForwardingPicker: ([Message], AnalyticsContext, AnalyticsFlows.ChatForwardPicker.EntryPoint?, AnalyticsForwardPickerJourney?) -> Void = { [weak self] messages, analyticsContext, entry, journey in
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
                if let object = customChatContents.forwardObject(messages.map { $0.id }), let modal = ChatUIHooks.shared.makeShareModal?(object) {
                    strongSelf.chatInteraction.update({ $0.withoutSelectionState() })
                    showModal(with: modal, for: context.window)
                }
                return
            }
            let messages = messages.map(messageForForwarding)
            if let modal = ChatUIHooks.shared.makeForwardMessagesShareModalObserved(context, messages, strongSelf.chatInteraction.getMessages, analyticsContext: analyticsContext, entry: entry, journey: journey) {
                showModal(with: modal, for: context.window)
            }
        }

        chatInteraction.forwardMessagesWithContext = { messages, origin in
            presentForwardingPicker(messages, origin, nil, nil)
        }

        chatInteraction.forwardMessagesWithSource = { messages, origin, entry in
            presentForwardingPicker(messages, origin, entry, nil)
        }

        chatInteraction.forwardMessagesWithJourney = { messages, origin, entry, journey in
            presentForwardingPicker(messages, origin, entry, journey)
        }
    }
}
