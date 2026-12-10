import Cocoa
import IdentifiedEquatable
import Postbox
import TelegramCore
import MessageUtils
import TelegramUtils

public struct SearchMessagesResultState : ValueEquatable {
    public func isValueEqual(to other: SearchMessagesResultState) -> Bool {
        let lhs = self
        let rhs = other
        if lhs.query != rhs.query {
            return false
        }
        if lhs.messages.count != rhs.messages.count {
            return false
        } else {
            for i in 0 ..< lhs.messages.count {
                if !isEqualMessages(lhs.messages[i], rhs.messages[i]) {
                    return false
                }
            }
        }
        return true
    }

    public let query: String
    public let messages: [Message]
    public init(_ query: String, _ messages: [Message]) {
        self.query = query
        self.messages = messages
    }

    public func containsMessage(_ message: Message) -> Bool {
        return self.messages.contains(where: { $0.id == message.id })
    }
}
