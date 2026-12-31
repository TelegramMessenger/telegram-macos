import LoomApp
import TelegramCore
import TelegramUtils

public enum LoomPeerRecord {
    public static func marks(_ peer: EngineRawPeer, includeLiteMode: Bool = false) -> LoomRecord {
        let status = peer.emojiStatus
        var facts: LoomRecord = ["isVerified": .bool(peer.isVerified), "isScam": .bool(peer.isScam), "isFake": .bool(peer.isFake), "isPremium": .bool(peer.isPremium),
                                 "hasEmojiStatus": .bool(status != nil), "hasVerificationIcon": .bool(peer.verificationIconFileId != nil),
                                 "emojiStatusId": status.map { .string(String($0.fileId)) } ?? .null,
                                 "verificationIconId": peer.verificationIconFileId.map { .string(String($0)) } ?? .null]
        if includeLiteMode && (status != nil || peer.verificationIconFileId != nil) {
            facts["liteEmoji"] = .bool(isLite(.emoji))
        }
        if case let .starGift(_, _, _, _, _, innerColor, _, _, _)? = status?.content {
            facts["emojiStatusGiftColor"] = .int(Int(innerColor))
        }
        return facts
    }

    @inlinable
    public static func user(_ user: TelegramUser, anonymousKey: String = "anonymous") -> LoomRecord {
        [
            "firstName": user.firstName.map(Value.string) ?? .null,
            "lastName": user.lastName.map(Value.string) ?? .null,
            "phone": user.phone.map(Value.string) ?? .null,
            anonymousKey: .bool(user.id.isAnonymousSavedMessages),
        ]
    }

    public static func name(_ peer: EngineRawPeer) -> LoomRecord? {
        switch peer {
        case let peer as TelegramUser: return ["user": .record(user(peer))]
        case let peer as TelegramGroup: return ["title": .string(peer.title)]
        case let peer as TelegramChannel: return ["title": .string(peer.title)]
        case let peer as TelegramCommunity: return ["title": .string(peer.title)]
        default: return nil
        }
    }

    public static func name(_ peer: EnginePeer) -> LoomRecord { name(peer._asPeer()) ?? [:] }
}
