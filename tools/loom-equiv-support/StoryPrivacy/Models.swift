import LoomCore
import LoomTelegram

typealias PeerId = Int64

extension PeerId {
    func toInt64() -> Int64 { self }
}

struct EnginePeer {
    typealias Id = PeerId
    let id: Id
    let title: String
    func _asPeer() -> Self { self }
    var displayTitle: String { title }
    var compactDisplayTitle: String { title }
}

enum LoomPeerAvatars {
    static func name(_ id: PeerId) -> String { "peer:\(id)" }
}

struct EngineStoryPrivacy {
    enum Base: String { case everyone, contacts, closeFriends, nobody }
    let base: Base
    let additionallyIncludePeers: [PeerId]
}

struct StoryItem { var privacy: EngineStoryPrivacy? }
struct Story { var storyItem: StoryItem }
struct Submission { let captions: [String?] }
struct Blocked {
    struct Item { let peerId: PeerId }
    let peers: [Item]
}
struct Limits { let maxStoryCaptionLength = 6 }
struct Sender { let peer: EnginePeer }
struct Account { let peerId: PeerId = 80 }
enum Reason {
    case settings(Story), create(Submission), share, upload
}

public struct StoryPrivacyExample {
    let session: StoryPrivacyProjection.Session
    let preferences: StoryPosterResultPrivacy?
    let peers: [EnginePeer]
    let visibility: Visibility

    public init(mode: String, stored: Bool, rule: String?, names: [String], hidden: Set<Int64>,
                unlocked: Set<Int64>?, captions: [String?], sendAs: Int64?) {
        peers = names.enumerated().map { EnginePeer(id: Int64($0.offset + 1), title: $0.element) }
        let ids = peers.map(\.id)
        let base = rule.flatMap(EngineStoryPrivacy.Base.init(rawValue:))
        let reason: Reason
        switch mode {
        case "create": reason = .create(Submission(captions: captions))
        case "upload": reason = .upload
        case "share": reason = .share
        default: reason = .settings(Story(storyItem: StoryItem(privacy: base.map { .init(base: $0, additionallyIncludePeers: ids) })))
        }
        session = .init(reason: reason)
        preferences = stored ? .init(sendAsPeerId: sendAs, privacyEveryone: .init(base: .everyone, additionallyIncludePeers: [901]),
                                     privacyContacts: .init(base: .contacts, additionallyIncludePeers: ids.reversed()),
                                     privacyFriends: .init(base: .closeFriends, additionallyIncludePeers: []),
                                     privacyNobody: .init(base: .nobody, additionallyIncludePeers: ids),
                                     selectedPrivacy: .nobody, isForwardingDisabled: true, pin: false) : nil
        visibility = .init(hiddenPeerIds: hidden, privatePeerIds: unlocked, addHintDismissed: false)
    }

    public var opening: [String: Value] { StoryPrivacyProjection.opening(session) }

    public func libraries() -> LoomLibraries {
        let library = LoomTelegramLibraries.registry()
        library.implementSource("storyPrivacy.saved") { _, _, update in
            update(session.saved(preferences))
            return {}
        }
        library.implementSource("storyPrivacy.account") { _, _, update in
            update(session.account(friends: peers, blocked: Blocked(peers: peers.map { .init(peerId: $0.id) }), visibility: visibility))
            return {}
        }
        library.implementSource("storyPrivacy.names") { _, _, update in
            update(.record(Dictionary(uniqueKeysWithValues: peers.map { (String($0.id), .string($0.title)) })))
            return {}
        }
        return library
    }
}
