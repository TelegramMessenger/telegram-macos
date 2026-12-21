import Postbox
import TelegramCore

struct ChatListMessageSender {
    let peer: Peer
    let importedSignature: String?

    static func previewSender(_ message: Message, in peer: Peer) -> ChatListMessageSender? {
        guard !(peer is TelegramUser), !peer.isChannel else { return nil }
        return author(of: message)
    }

    static func author(of message: Message) -> ChatListMessageSender? {
        guard !(message.extendedMedia is TelegramMediaAction) else { return nil }
        return resolve(message)
    }

    static func resolve(_ message: Message) -> ChatListMessageSender? {
        guard message.isImported, let forward = message.forwardInfo else {
            return message.author.map { Self(peer: $0, importedSignature: nil) }
        }
        if let author = forward.author {
            return Self(peer: author, importedSignature: nil)
        }
        guard let signature = forward.authorSignature else { return nil }
        return Self(peer: importedPeer(signature), importedSignature: signature)
    }

    static func importedPeer(_ signature: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(0)), accessHash: nil, firstName: signature, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
