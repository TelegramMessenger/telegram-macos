import Foundation
import ChatInputText

public enum ChatAgentMarkup {
    public static func encode(_ state: ChatTextInputState) -> String? {
        guard !state.attributes.isEmpty else {
            return state.inputText
        }
        return ChatAgentMarkupCodec.encode(state.inputText, ranges: state.attributes.map(\.range))
    }

    public static func decode(_ marked: String, original: ChatTextInputState) -> ChatTextInputState? {
        guard !original.attributes.isEmpty else {
            return ChatTextInputState(inputText: marked)
        }
        guard let decoded = ChatAgentMarkupCodec.decode(marked, count: original.attributes.count) else {
            return nil
        }
        let before = original.inputText as NSString
        let after = decoded.text as NSString
        for (attribute, range) in zip(original.attributes, decoded.ranges) {
            if case .animated = attribute {
                let old = before.substring(with: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
                let new = after.substring(with: NSRange(location: range.lowerBound, length: range.count))
                if old != new {
                    return nil
                }
            }
        }
        let attributes = zip(original.attributes, decoded.ranges).map { $0.updateRange($1) }
        return ChatTextInputState(inputText: decoded.text, selectionRange: after.length ..< after.length, attributes: attributes)
    }
}
