import AppKit

struct PeerId: Hashable {
    let id: Int64
    func toInt64() -> Int64 { id }
}

enum Flag { case hasWebApp, manageLinkedPeers, banManageLinkedPeers }
struct Rights { var flags: Set<Flag> = [] }

struct TelegramCommunity {
    var title: String
    var collapsedInDialogs: Bool?
    var admin: Bool
    var defaultBannedRights: Rights?
    func hasPermission(_ permission: Flag) -> Bool { admin }
}

enum Participation: Int32 { case member, left, kicked }

struct Peer {
    var id: PeerId
    var displayTitle: String
    var addressName: String?
    var botInfo: Rights?
    var participationStatus: Participation = .left
}

enum EnginePeer {
    case user(Peer), channel(Peer), group(Peer)
    func _asPeer() -> Peer {
        switch self {
        case let .user(value), let .channel(value), let .group(value): return value
        }
    }
    var addressName: String? { _asPeer().addressName }
    var id: PeerId { _asPeer().id }
}

struct CachedCommunityData {
    struct Link {
        let peerId: PeerId
        let visible: Bool?
        let canViewHistory: Bool
    }
    var linkedPeers: [Link]
    var pendingRequests: Int32?
}

struct EnginePeerReadCounters {
    var count: Int32
    var markedUnread: Bool
    var isMuted: Bool
}

struct Message {
    let timestamp: Int32
    let text: String
    let preview: NSAttributedString
}

struct EngineRenderedPeer { let peer: EnginePeer }
protocol AccountContextProtocol {
    var account: Int { get }
    var isPremium: Bool { get }
    var timeDifference: Double { get }
}

struct Context: AccountContextProtocol {
    let account = 1
    let isPremium = false
    let timeDifference = 15.0
}

enum DateUtils {
    static func string(forMessageListDate date: Int32) -> String { String(date) }
}

func chatListText(account: Int, for message: Message, messagesCount: Int, renderedPeer: EngineRenderedPeer, isPremium: Bool) -> NSAttributedString {
    message.preview
}

extension NSAttributedString {
    var trimmed: NSAttributedString { self }
}

let XTR_ICON = "Icon_Peer_Premium"
struct LocalBundleResource { let name: String }
struct File { let resource: Any }
struct Emoji {
    let emoji: String
    let fileId: Int64
    let file: File?
}
final class EmbeddedCustomEmojiAttributeValue: NSObject {
    let customEmojiAttribute: Emoji?
    init(_ emoji: Emoji) { customEmojiAttribute = emoji }
}
enum TextInputAttributes {
    static let embedded = NSAttributedString.Key("embedded")
}
