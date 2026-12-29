import ChatModeTypes
import TelegramCore

final class HTMLMessageAttribute: HTMLContentAttribute {
    let state: HTMLBubbleState

    init(state: HTMLBubbleState) {
        self.state = state
    }

    init(decoder: EnginePostboxDecoder) {
        self.state = HTMLBubbleState(html: decoder.decodeStringForKey("h", orElse: ""), outgoing: decoder.decodeInt32ForKey("o", orElse: 0) != 0)
    }

    func encode(_ encoder: EnginePostboxEncoder) {
        encoder.encodeString(state.source, forKey: "h")
        encoder.encodeInt32(state.outgoing ? 1 : 0, forKey: "o")
    }
}

public extension EngineRawMessage {
    var htmlBubbleState: HTMLBubbleState? {
        for attribute in attributes {
            if let attribute = attribute as? HTMLMessageAttribute {
                return attribute.state
            }
        }
        return nil
    }
}
