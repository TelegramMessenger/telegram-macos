import Foundation
import InputView
import Postbox
import TelegramCore

func pollTextInputForSending(_ state: ChatTextInputState, isPremium: Bool) -> ChatTextInputState {
    if isPremium { return state }
    let attributes = state.attributes.filter { attribute in
        if case let .animated(_, _, fileId, file, _) = attribute {
            guard let file = file, file.fileId == MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), file.isCustomEmoji else {
                return false
            }
        }
        return true
    }
    return ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes).unique(isPremium: false)
}

public func copyPollTextWithEmoji(_ text: String, entities: [MessageTextEntity]) -> Bool {
    let length = text.utf16.count
    let emoji = entities.filter {
        guard case .CustomEmoji = $0.type else { return false }
        return !$0.range.isEmpty && $0.range.lowerBound >= 0 && $0.range.upperBound <= length
    }
    return ChatTextCopy(text: text, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: emoji))).write()
}
