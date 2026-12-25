import TelegramCore
import Postbox

public func messageForForwarding(_ message: Message) -> Message {
    return message.activeEphemeralReplacementMessage ?? message
}
