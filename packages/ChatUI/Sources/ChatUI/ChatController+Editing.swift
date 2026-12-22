import ChatModeTypes

extension ChatController {
    func findAndSetEditableMessage() -> Bool {
        guard historyView?.originalView?.laterId == nil else { return false }
        let messages = historyMessages().compactMap { row in row.messages.count > 1 ? row.messages.first { !$0.text.isEmpty } ?? row.messages.first : row.message }
        guard let message = messages.first(where: { canEditMessage($0, chatInteraction: chatInteraction, context: context) }) else { return false }
        chatInteraction.beginEditingMessage(message)
        return true
    }
}
