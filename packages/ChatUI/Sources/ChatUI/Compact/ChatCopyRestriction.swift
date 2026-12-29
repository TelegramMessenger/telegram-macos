import ChatCore
import InputDataUI
import InputView
import TelegramCore

func showCopyRestriction(_ message: EngineMessage, chatInteraction: ChatInteraction) -> Bool {
    guard message._asMessage().isCopyProtected(cachedData: chatInteraction.presentation.cachedData) else {
        return false
    }
    showProtectedCopyAlert(message._asMessage(), for: chatInteraction.interactionContext.window)
    return true
}

func restrictCopying(_ interactions: TextViewInteractions, message: EngineMessage, chatInteraction: ChatInteraction, isBlocked: @escaping () -> Bool) {
    let copy = interactions.copy
    interactions.copy = { [weak chatInteraction] in
        guard isBlocked() else {
            return copy?() ?? false
        }
        if let chatInteraction {
            _ = showCopyRestriction(message, chatInteraction: chatInteraction)
        }
        return true
    }
    let processURL = interactions.processURL
    let makeLinkType = interactions.makeLinkType
    interactions.processURL = { [weak chatInteraction] link in
        if case .code = makeLinkType((link, "")), isBlocked() {
            if let chatInteraction {
                _ = showCopyRestriction(message, chatInteraction: chatInteraction)
            }
            return
        }
        processURL(link)
    }
}
