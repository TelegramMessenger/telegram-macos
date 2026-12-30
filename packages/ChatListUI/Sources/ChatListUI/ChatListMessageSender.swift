import ChatModeTypes
import TelegramCore

struct ChatListMessageSender {
    let peer: EngineRawPeer
    let importedSignature: String?

    static func previewSender(_ message: EngineRawMessage, in peer: EngineRawPeer) -> ChatListMessageSender? {
        guard !(peer is TelegramUser), !peer.isChannel else { return nil }
        return author(of: message)
    }

    static func author(of message: EngineRawMessage) -> ChatListMessageSender? {
        guard !(message.extendedMedia is TelegramMediaAction) else { return nil }
        return resolve(message)
    }

    static func resolve(_ message: EngineRawMessage) -> ChatListMessageSender? {
        guard message.isImported, let forward = message.forwardInfo else {
            return message.author.map { Self(peer: $0, importedSignature: nil) }
        }
        return message.forwardSender.map { Self(peer: $0, importedSignature: forward.author == nil ? forward.authorSignature : nil) }
    }
}
