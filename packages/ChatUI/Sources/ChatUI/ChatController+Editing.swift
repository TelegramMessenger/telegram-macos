import Postbox
import MessageUtils

extension ChatController {
    func findAndSetEditableMessage() -> Bool {
        if self.previousView.with({ $0?.originalView?.laterId == nil }) {
            
            var edited: Bool = false
            genericView.history.enumerateVisibleItems(with: { item in
                guard let item = item as? ChatHistoryMessageRow else {
                    return true
                }
                if item.messages.count > 1 {
                    var effectiveMessage: Message?
                    for message in item.messages {
                        if !message.text.isEmpty {
                            effectiveMessage = message
                            break
                        }
                    }
                    effectiveMessage = effectiveMessage ?? item.messages.first
                    
                    if let message = effectiveMessage {
                        if canEditMessage(message, chatInteraction: chatInteraction, context: context)  {
                            chatInteraction.beginEditingMessage(message)
                            edited = true
                            return false
                        }
                    }
                } else if let message = item.message {
                    if canEditMessage(message, chatInteraction: chatInteraction, context: context)  {
                        chatInteraction.beginEditingMessage(message)
                        edited = true
                        return false
                    }
                }
                
                
                return true
            })
            return edited
        }
        return false
    }
}
