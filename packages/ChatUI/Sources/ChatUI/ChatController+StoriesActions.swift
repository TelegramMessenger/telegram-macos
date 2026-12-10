import TGUIKit
import Postbox
import AppAnalytics

extension ChatController {
    func installStoriesActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        let captureStoryOrigin: (MessageId?, PeerId) -> AnalyticsContext = { [weak self] messageId, peerId in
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

        let openStory: (MessageId, StoryId, AnalyticsContext?) -> Void = { [weak self] messageId, storyId, inherited in
            let source = captureStoryOrigin(messageId, storyId.peerId)
            let origin: AnalyticsContext
            if let inherited, inherited.isExcluded || (!source.isExcluded && source.scope?.isValid == true) {
                origin = Analytics.shared.captureContext(engine: context.engine, peerId: storyId.peerId, inherited: inherited)
            } else {
                origin = source
            }
            ChatUIHooks.shared.showSingleStoryObserved(context, storyId, .init(peerId: peerId, id: nil, messageId: messageId, takeControl: { peerId, messageId, storyId in
                return self?.findStoryControl(messageId, storyId, peerId)
            }), {
                showModalText(for: context.window, text: L.story.errorNotExist)
            }, analyticsContext: origin)
        }

        chatInteraction.openStory = { messageId, storyId in
            openStory(messageId, storyId, nil)
        }

        chatInteraction.openStoryWithAnalytics = { messageId, storyId, origin in
            openStory(messageId, storyId, origin)
        }

        chatInteraction.openChatPeerStories = { [weak self] messageId, peerId, setProgress in
            ChatUIHooks.shared.showStoriesObserved(context, false, .init(peerId: peerId, id: nil, messageId: messageId, takeControl: { peerId, messageId, storyId in
                return self?.findStoryControl(messageId, storyId, peerId, useAvatar: true)
            }, setProgress: setProgress), true, analyticsContext: captureStoryOrigin(messageId, peerId))
        }

        chatInteraction.openStories = { [weak self] f, setProgress in
            let state = self?.uiState.with ({ $0.storyState })
            if let _ = state {
                ChatUIHooks.shared.showStoriesObserved(context, false, .init(peerId: peerId, id: nil, messageId: nil, takeControl: f, setProgress: setProgress), true, analyticsContext: captureStoryOrigin(nil, peerId))
            }
        }
    }
}
