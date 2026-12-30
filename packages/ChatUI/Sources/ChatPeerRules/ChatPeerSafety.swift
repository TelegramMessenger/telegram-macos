import SwiftSignalKit
import TelegramCore

package struct ChatPeerSafety {
    let blocks: (EnginePeer.Id) -> Signal<Bool, NoError>
    let reports: (EnginePeer.Id) -> Signal<Void, NoError>
    let removes: (_ chat: EnginePeer.Id, _ reportsSpam: Bool) -> Signal<Void, NoError>

    package func block(_ person: EnginePeer.Id, in chat: EnginePeer.Id, report: Bool, deleteChat: Bool) -> Signal<Void, NoError> {
        blocks(person) |> filter { $0 } |> mapToSignal { _ in
            (deleteChat ? removes(chat, report) : report ? reports(person) : .single(Void())) |> deliverOnMainQueue
        }
    }

    package func reportSpam(_ chat: EnginePeer.Id) -> Signal<Void, NoError> {
        reports(chat) |> deliverOnMainQueue |> mapToSignal { _ -> Signal<Void, NoError> in
            chat.namespace == Namespaces.Peer.CloudUser ? block(chat, in: chat, report: true, deleteChat: true) : removes(chat, true) |> deliverOnMainQueue
        } |> deliverOnMainQueue
    }
}

extension ChatPeerSafety {
    package init(_ engine: TelegramEngine, blocks: @escaping (EnginePeer.Id) -> Signal<Bool, NoError>) {
        self.init(blocks: blocks, reports: { engine.peers.reportPeer(peerId: $0) },
                  removes: { engine.peers.removePeerChat(peerId: $0, reportChatSpam: $1) })
    }
}

extension TelegramEngine {
    package func returnFromArchive(_ chat: EnginePeer.Id, threadId: Int64?) -> Signal<Never, NoError> {
        peers.returnFromArchive(peerId: chat, threadId: threadId)
    }
}

func unarchived(_ data: EngineCachedPeerData?) -> EngineCachedPeerData? {
    func cleared(_ status: PeerStatusSettings?, keepDetails: Bool = false) -> PeerStatusSettings {
        var result = keepDetails ? status ?? PeerStatusSettings() : PeerStatusSettings(flags: status?.flags ?? [], managingBot: nil)
        result.flags.subtract([.autoArchived, .canBlock, .canReport])
        return result
    }
    switch data {
    case let user as CachedUserData: return user.withUpdatedPeerStatusSettings(cleared(user.peerStatusSettings, keepDetails: true))
    case let channel as CachedChannelData: return channel.withUpdatedPeerStatusSettings(cleared(channel.peerStatusSettings))
    case let group as CachedGroupData: return group.withUpdatedPeerStatusSettings(cleared(group.peerStatusSettings))
    default: return data
    }
}
