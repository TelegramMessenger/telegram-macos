import Postbox
import TelegramCore

enum SamplePeers {
    static func id(_ number: Int64, _ space: PeerId.Namespace = Namespaces.Peer.CloudUser) -> PeerId { PeerId(namespace: space, id: PeerId.Id._internalFromInt64Value(number)) }

    static func user(_ number: Int64, _ name: String? = "Person", isBot: Bool = false) -> TelegramUser {
        TelegramUser(id: id(number), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: isBot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [],
                     emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
