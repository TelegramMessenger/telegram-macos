import LoomCore
import SwiftSignalKit

struct PeerId: Equatable {
    let value: Int64

    func toInt64() -> Int64 { value }
}

struct Peer {
    let id: PeerId
    let displayTitle: String
}

enum EnginePeer {
    case user(Peer)
    case other(Peer)

    init(_ user: Peer) { self = .user(user) }

    var id: PeerId { _asPeer().id }

    func _asPeer() -> Peer {
        switch self {
        case let .user(peer), let .other(peer): return peer
        }
    }
}

struct RenderedChannelParticipant {
    enum Participant {
        case creator
        case member(id: PeerId, invitedAt: Int, adminInfo: Int?, banInfo: Int?, rank: String?, subscriptionUntilDate: Int?)
    }

    let participant: Participant
    let peer: EnginePeer
}

enum TelegramEngine {
    enum EngineData {
        enum Item {
            enum Peer {
                struct Peer { let id: PeerId }
            }
        }
    }
}

struct EngineData {
    let response: Signal<EnginePeer?, NoError>

    func get(_ item: TelegramEngine.EngineData.Item.Peer.Peer) -> Signal<EnginePeer?, NoError> { response }
}

struct Engine {
    let data: EngineData
}

struct AntiSpamBotConfiguration {
    let antiSpamBotId: PeerId?

    static func with(appConfiguration: PeerId?) -> Self { Self(antiSpamBotId: appConfiguration) }
}

protocol AccountContextProtocol {
    var account: Int { get }
    var appConfiguration: PeerId? { get }
    var engine: Engine { get }
}

protocol LoomUIContextProviding {
    var loomImages: Int? { get }
}

final class LoomPeerAvatars {
    init(account: Int, fallback: Int?) {}

    static func name(_ id: PeerId) -> String { "peer:\(id.toInt64())" }

    func update(_ peers: [Peer]) {}
}

struct FixtureAccount: AccountContextProtocol {
    let account = 0
    let appConfiguration: PeerId?
    let engine: Engine
}

public struct FilterAdmin {
    public let id: Int64
    public let title: String
    public let creator: Bool

    public init(_ id: Int64, _ title: String, creator: Bool = false) {
        self.id = id
        self.title = title
        self.creator = creator
    }

    fileprivate var peer: Peer { Peer(id: PeerId(value: id), displayTitle: title) }
}

public enum FilterBot {
    case unconfigured
    case pending
    case missing
    case otherPeer
    case user(FilterAdmin)
}

public func filterLibrary(channel: Bool, admins: [FilterAdmin], bot: FilterBot) -> LoomLibraries {
    let botId: PeerId?
    let response: Signal<EnginePeer?, NoError>
    switch bot {
    case .unconfigured:
        botId = nil
        response = .never()
    case .pending:
        botId = PeerId(value: 80)
        response = .never()
    case .missing:
        botId = PeerId(value: 80)
        response = .single(nil)
    case .otherPeer:
        let peer = FilterAdmin(80, "Other peer").peer
        botId = peer.id
        response = .single(.other(peer))
    case let .user(bot):
        botId = bot.peer.id
        response = .single(.user(bot.peer))
    }
    let context = FixtureAccount(appConfiguration: botId, engine: Engine(data: EngineData(response: response)))
    let participants = admins.map { admin -> RenderedChannelParticipant in
        let peer = admin.peer
        return RenderedChannelParticipant(
            participant: admin.creator ? .creator : .member(id: peer.id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil),
            peer: .user(peer)
        )
    }
    return ChannelEventFilterLoomLibrary.make(context: context, isChannel: channel, admins: participants).libraries
}
