import Foundation
import InputView
import PlatformServices
import Postbox
import TelegramCore

public func copyPollText(_ text: String, entities: [MessageTextEntity]) {
    let length = text.utf16.count
    let emoji = entities.filter {
        guard case .CustomEmoji = $0.type else { return false }
        return !$0.range.isEmpty && $0.range.lowerBound >= 0 && $0.range.upperBound <= length
    }
    if !ChatTextCopy(text: text, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: emoji))).write() { Platform.current.pasteboard.copy(text) }
}
