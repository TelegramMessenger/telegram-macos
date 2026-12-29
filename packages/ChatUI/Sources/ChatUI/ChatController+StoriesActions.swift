import InputDataUI
import TelegramCore
import AppAnalytics

extension ChatController {
    func installStoriesActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: EnginePeer.Id = self.chatInteraction.peerId
        let captureStoryOrigin: (EngineMessage.Id?, EnginePeer.Id) -> AnalyticsContext = { [weak self] messageId, peerId in
            guard let self else { return Analytics.shared.unresolvedContext() }
            var origin = self.chatInteraction.captureAnalyticsContext(sourcePeerId: peerId)
            if let messageId {
                origin = origin.restricting(peerId: messageId.peerId)
                guard let message = self.historyView?.originalView?.entries.first(where: { $0.message.id == messageId })?.message, !message.containsSecretMedia else {
                    return Analytics.shared.unresolvedContext()
                }
            }
            return origin
        }

        chatInteraction.showStory = { messageId, storyId, inherited in
            let source = captureStoryOrigin(messageId, storyId.peerId)
            let origin: AnalyticsContext
            if let inherited, inherited.isExcluded || (!source.isExcluded && source.scope?.isValid == true) {
                origin = Analytics.shared.captureContext(engine: context.engine, peerId: storyId.peerId, inherited: inherited)
            } else {
                origin = source
            }
            ChatUIHooks.showSingleStoryObserved(context, storyId, .init(peerId: peerId, id: nil, messageId: messageId), {
                LoomAppUI.toast(L.story.errorNotExist, for: context.window)
            }, analyticsContext: origin)
        }

        chatInteraction.openChatPeerStories = { [weak self] messageId, peerId, setProgress in
            ChatUIHooks.showStoriesObserved(context, false, .init(peerId: peerId, id: nil, messageId: messageId, transitionSlot: { _, messageId, _ in
                self?.genericView.loomHistoryList.pins.photos.storySlot(for: messageId)
            }, setProgress: setProgress), true, analyticsContext: captureStoryOrigin(messageId, peerId))
        }
    }
}
