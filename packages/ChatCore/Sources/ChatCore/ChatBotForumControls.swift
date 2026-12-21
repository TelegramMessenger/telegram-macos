import TelegramLinks

enum ChatBotForumControls {
    static func showsStart(isBot: Bool, isScheduled: Bool, historyCount: Int?, threadId: Int64?, isBlocked: Bool, hasInteractiveStart: Bool = false, isInvitedBotChat: Bool = false) -> Bool {
        return isBot && !isScheduled && (isBlocked || (threadId == nil && (hasInteractiveStart || (!isInvitedBotChat && historyCount == 0))))
    }

    static func startsBotAutomatically(behavior: ChatInitialActionBehavior, historyCount: Int?) -> Bool {
        switch behavior {
        case .automatic:
            return true
        case .interactive:
            return false
        case .none:
            return (historyCount ?? 0) > 1
        }
    }
}
