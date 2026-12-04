import Foundation

struct PeerId: Hashable {
    let value: Int64
    func toInt64() -> Int64 { value }
}

class Peer {
    let id: PeerId
    let displayTitle: String
    let compactDisplayTitle: String

    init(_ id: Int64, _ title: String, compact: String) {
        self.id = PeerId(value: id)
        self.displayTitle = title
        self.compactDisplayTitle = compact
    }

    func _asPeer() -> Peer { self }
}

enum TelegramChannelPermission {
    case banMembers, deleteAllMessages, pinMessages, manageTopics, changeInfo, banUsers
}

final class TelegramChannel: Peer {
    enum Flag { case isForum }
    struct Rights { let flags: TelegramChatBannedRightsFlags }
    var flags: Set<Flag> = []
    var defaultBannedRights: Rights?
    var permissions: Set<TelegramChannelPermission> = []
    func hasPermission(_ right: TelegramChannelPermission) -> Bool { permissions.contains(right) }
}

enum EnginePeer {
    case community(TelegramChannel)
}

struct Input {
    let channel: TelegramChannel
    let messages: [Int]
    let allPeers: [PeerId]
    let reactionAuthor: PeerId?
}

struct JoinedChats {
    var creatorChatIds: [PeerId] = []
    var joinedChatIds: [PeerId] = []
    var peers: [PeerId: Peer] = [:]
}
