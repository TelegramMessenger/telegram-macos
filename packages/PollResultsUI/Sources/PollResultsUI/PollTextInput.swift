import Foundation
import InputView
import Postbox
import TelegramCore

public func copyPollTextWithEmoji(_ text: String, entities: [MessageTextEntity]) -> Bool {
    let length = text.utf16.count
    let emoji = entities.filter {
        guard case .CustomEmoji = $0.type else { return false }
        return !$0.range.isEmpty && $0.range.lowerBound >= 0 && $0.range.upperBound <= length
    }
    return ChatTextCopy(text: text, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: emoji))).write()
}
