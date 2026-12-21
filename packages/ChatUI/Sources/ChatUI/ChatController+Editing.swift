import ChatModeTypes

extension ChatController {
    func findAndSetEditableMessage() -> Bool {
        if self.previousView.with({ $0?.originalView?.laterId == nil }) {
            
            var edited: Bool = false
            genericView.history.enumerateVisibleItems(with: { item in
                guard let item = item as? ChatHistoryMessageRow else {
                    return true
                }
                let message = item.messages.count > 1 ? item.messages.first(where: { !$0.text.isEmpty }) ?? item.messages.first : item.message
                if let message, canEditMessage(message, chatInteraction: chatInteraction, context: context) {
                    chatInteraction.beginEditingMessage(message)
                    edited = true
                    return false
                }
                return true
            })
            return edited
        }
        return false
    }
}
