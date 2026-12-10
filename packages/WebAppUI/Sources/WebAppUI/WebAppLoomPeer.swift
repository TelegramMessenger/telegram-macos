import LoomCore
import Postbox
import TelegramCore
import TelegramUtils

enum WebAppLoomPeer {
    static func model(_ peer: Peer) -> Value {
        switch peer {
        case let user as TelegramUser:
            return .record(["user": .record([
                "firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null,
                "phone": user.phone.map(Value.string) ?? .null,
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
            ])])
        case let group as TelegramGroup:
            return .record(["title": .string(group.title)])
        case let channel as TelegramChannel:
            return .record(["title": .string(channel.title)])
        case let community as TelegramCommunity:
            return .record(["title": .string(community.title)])
        default:
            return .record(["fallbackTitle": .string(peer.displayTitle)])
        }
    }
}
