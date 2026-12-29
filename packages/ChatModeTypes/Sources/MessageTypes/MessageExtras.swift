import TelegramCore

public func messageForForwarding(_ message: EngineRawMessage) -> EngineRawMessage {
    return message.activeEphemeralReplacementMessage ?? message
}
