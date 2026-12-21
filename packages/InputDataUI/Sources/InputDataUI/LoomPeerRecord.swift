import LoomCore
import Postbox
import TelegramCore

public enum LoomPeerRecord {
    @inlinable
    public static func user(_ user: TelegramUser, anonymousKey: String = "anonymous") -> LoomRecord {
        [
            "firstName": user.firstName.map(Value.string) ?? .null,
            "lastName": user.lastName.map(Value.string) ?? .null,
            "phone": user.phone.map(Value.string) ?? .null,
            anonymousKey: .bool(user.id.isAnonymousSavedMessages),
        ]
    }

    public static func name(_ peer: Peer) -> LoomRecord? {
        switch peer {
        case let peer as TelegramUser: return ["user": .record(user(peer))]
        case let peer as TelegramGroup: return ["title": .string(peer.title)]
        case let peer as TelegramChannel: return ["title": .string(peer.title)]
        case let peer as TelegramCommunity: return ["title": .string(peer.title)]
        default: return nil
        }
    }

    public static func name(_ peer: EnginePeer) -> LoomRecord {
        var fields: [String: Value] = [:]
        addName(peer, to: &fields)
        return LoomRecord(fields)
    }

    @inlinable
    public static func addName(_ peer: EnginePeer, to fields: inout [String: Value]) {
        switch peer {
        case let .user(peer): fields["user"] = .record(user(peer))
        case let .legacyGroup(peer): fields["title"] = .string(peer.title)
        case let .channel(peer): fields["title"] = .string(peer.title)
        case let .community(peer): fields["title"] = .string(peer.title)
        case .secretChat: break
        }
    }
}
