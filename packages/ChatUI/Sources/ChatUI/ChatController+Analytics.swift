import TelegramCore
import ChatModeTypes
import TelegramContext
import AppAnalytics

extension ChatController {
    static func resolveAnalyticsScreen(mode: ChatMode, chatLocation: ChatLocation, accountPeerId: EnginePeer.Id) -> AnalyticsScreen? {
        switch mode {
        case .history:
            if case let .thread(message) = chatLocation {
                if message.peerId == accountPeerId {
                    return AnalyticsScreen.chatSavedChat
                }
                return AnalyticsScreen.chatThread
            }
            return AnalyticsScreen.chat
        case .scheduled:
            return AnalyticsScreen.chatScheduled
        case .pinned:
            return AnalyticsScreen.chatPinned
        case .preview:
            return AnalyticsScreen.chatPreview
        case let .thread(threadMode):
            switch threadMode {
            case .replies, .comments, .topic:
                return AnalyticsScreen.chatThread
            case .savedMessages, .saved:
                return AnalyticsScreen.chatSavedChat
            }
        case let .customChatContents(contents):
            switch contents.kind {
            case .greetingMessageInput:
                return AnalyticsScreen.settingsBusinessGreetingMessages
            case .awayMessageInput:
                return AnalyticsScreen.settingsBusinessAwayMessages
            case .quickReplyMessageInput:
                return AnalyticsScreen.settingsBusinessQuickRepliesMessages
            case .welcomeMessages:
                return AnalyticsScreen.peerInfoWelcomeMessages
            case .searchHashtag:
                return AnalyticsScreen.searchHashtag
            case .htmlDemo, .aiAssistant:
                return nil
            }
        case .customLink:
            return AnalyticsScreen.settingsBusinessLinksMessage
        }
    }
}
