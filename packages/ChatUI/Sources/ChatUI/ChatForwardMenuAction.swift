import AppAnalytics
import TelegramCore

final class ChatForwardMenuAction {
    let analyticsContext: AnalyticsContext
    private weak var chatInteraction: ChatInteraction?
    private let action: ChatDeferredSendAction

    init(chatInteraction: ChatInteraction, sources: [EngineMessage]) {
        self.chatInteraction = chatInteraction
        self.action = chatInteraction.captureDeferredSendAction()
        self.analyticsContext = chatInteraction.captureAnalyticsContext().restricting(messages: sources.map { $0._asMessage() })
    }

    func openPicker(messages: [EngineMessage], entry: AnalyticsFlows.ChatForwardPicker.EntryPoint) {
        guard let chatInteraction, action.takeIfCurrent() else { return }
        chatInteraction.forwardMessagesObserved(messages.map { $0._asMessage() }, analyticsContext: analyticsContext, entry: entry)
    }

    func forward(_ object: ChatHistoryForwardMessagesObject, peerId: EnginePeer.Id, threadId: Int64?) {
        guard let chatInteraction else { return }
        chatInteraction.quickForward(object, peerId: peerId, threadId: threadId, analyticsContext: analyticsContext, action: action)
    }
}
