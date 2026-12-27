import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramEngineBackend
import TelegramTheme

public final class PaidReactionTarget: LoomBoundLibrary, LoomPageBackend {
    private let environment: LoomUIEnvironment, images: any LoomPeerAvatarSource
    private let message: EngineMessage?
    private let stream: EnginePeer?
    private let leaders: [GroupCallMessagesContext.TopStarsItem]
    private let react: ((Int) -> Void)?
    private weak var context: (any AccountContextProtocol)?
    private var sent = false
    public private(set) var peer: Peer?
    let maximum: Int

    public init?(_ arguments: LoomScreenArguments) {
        let message = arguments.native("message", as: Message.self).map { EngineMessage($0) }
        let live: (EnginePeer, [GroupCallMessagesContext.TopStarsItem], (Int) -> Void)? = arguments.native("live")
        guard let context = arguments.context, (message == nil) != (live == nil), let provider = context as? LoomUIContextProviding,
              let environment = InputDataUIHooks.loomEnvironment(arguments.native("presentation") ?? theme) else { return nil }
        (self.context, self.environment) = (context, environment)
        images = LoomPeerAvatars.make(account: context.account, fallback: provider.loomImages, placeholderFont: { .avatar($0.width == 50 ? 18 : 13) })
        maximum = max(1, Int(context.appConfiguration.getGeneralValue("stars_paid_reaction_amount_max", orElse: 1)))
        self.message = message
        stream = live?.0
        leaders = live?.1 ?? []
        react = live?.2
        peer = live?.0._asPeer() ?? message.flatMap { $0.peers[$0.id.peerId] }
    }

    private func send(_ amount: Int, privacy: TelegramPaidReactionPrivacy, origin: String, call: LoomCall) {
        guard !sent, let context, (1...maximum).contains(amount) else { return }
        sent = true
        guard let message else {
            react?(amount)
            return
        }
        let view = call.origin as? LoomView
        let rect = view.flatMap { view in view.element(id: origin).map { view.convert(view.rect(of: $0), to: nil) } }
        context.reactions.sendStarsReaction(message.id, count: amount, privacy: privacy, fromRect: rect)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.environment, screen.images) = (environment, images)
        screen.state.merge(["live": .bool(stream != nil), "maximum": .int(maximum)]) { $1 }
    }

    public func attach(_ screen: LoomScreenController) {
        context?.reactions.forceSendStarReactions?()
        context?.starsContext.load(force: true)
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .paidReactions, let engine = context?.engine else { return nil }
        typealias Leader = (id: PeerId?, amount: Int64, mine: Bool, anonymous: Bool)
        let me = engine.account.peerId
        let messages = message.map { engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: $0.id)) } ?? .single(nil)
        let signal = messages |> mapToSignal { [self, engine] current -> Signal<LoomAppDataUpdate, NoError> in
            let current = current ?? message, target = current.flatMap { $0.peers[$0.id.peerId].map(EnginePeer.init) } ?? stream
            let rows: [Leader] = current.map {
                ($0._asMessage().reactionsAttribute?.topPeers ?? []).map { ($0.peerId, Int64($0.count), $0.isMy, $0.isAnonymous) }
            } ?? leaders.map { ($0.peerId, $0.amount, $0.isMy, $0.isAnonymous) }
            let ids = Set(rows.compactMap(\.id)).union([me]), peers = EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))
            return engine.data.get(peers) |> deliverOnMainQueue |> map { results in
                self.peer = target?._asPeer()
                func peer(_ item: EnginePeer?) -> Value { item.map { LoomAppDataInviteRecords.peerName($0, id: $0.id.toInt64(), avatar: $0.id.avatarName) } ?? .null }
                let list: [Value] = rows.map { leader in
                    ["peer": peer(leader.id.flatMap { results[$0] ?? nil }), "amount": .integer(leader.amount),
                     "mine": .bool(leader.mine), "anonymous": .bool(leader.anonymous)]
                }
                return LoomAppDataUpdate(["ready": true, "target": peer(target), "own": peer(results[me] ?? nil), "leaders": .list(list)],
                                         native: results.values.compactMap { $0?._asPeer() })
            }
        }
        return (signal |> deliverOnMainQueue).start(next: emit).dispose
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .reactionPrivacy(let key), .sendPaidReaction(_, let key, _):
            guard let engine = context?.engine else { return true }
            let privacy: TelegramPaidReactionPrivacy = key.flatMap(backend.peerId).map { $0 == engine.account.peerId ? .default : .peer($0) } ?? .anonymous
            if case .sendPaidReaction(let amount, _, let origin) = action.fields {
                send(amount, privacy: privacy, origin: origin, call: call)
            } else if let message {
                _ = engine.messages.updateStarsReactionPrivacy(id: message.id, privacy: privacy).startStandalone()
            }
            return true
        default: return false
        }
    }
}
