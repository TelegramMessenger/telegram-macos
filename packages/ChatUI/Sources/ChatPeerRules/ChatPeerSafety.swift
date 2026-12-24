import Postbox
import SwiftSignalKit
import TelegramCore

package struct ChatPeerSafety {
    let blocks: (PeerId) -> Signal<Never, NoError>
    let reports: (PeerId) -> Signal<Void, NoError>
    let removes: (_ chat: PeerId, _ reportsSpam: Bool) -> Signal<Void, NoError>

    package func block(_ person: PeerId) -> Signal<Never, NoError> { blocks(person) }

    package func block(_ person: PeerId, in chat: PeerId, report: Bool, deleteChat: Bool) -> Signal<Never, NoError> {
        var signals = [blocks(person)]
        if deleteChat {
            signals.append(removes(chat, report) |> ignoreValues)
        } else if report {
            signals.append(reports(person) |> ignoreValues)
        }
        return combineLatest(signals) |> ignoreValues
    }

    package func reportSpam(_ chat: PeerId) -> Signal<Void, NoError> {
        reports(chat) |> deliverOnMainQueue |> mapToSignal { _ -> Signal<Void, NoError> in
            let removal = removes(chat, true)
            guard chat.namespace == Namespaces.Peer.CloudUser else { return removal }
            return removal |> deliverOnMainQueue |> mapToSignal { _ in blocks(chat) |> map { _ -> Void in } }
        } |> deliverOnMainQueue
    }
}

extension ChatPeerSafety {
    package init(_ engine: TelegramEngine, blocked: @autoclosure @escaping () -> BlockedPeersContext) {
        self.init(blocks: { blocked().add(peerId: $0) |> `catch` { _ in .complete() } }, reports: { engine.peers.reportPeer(peerId: $0) },
                  removes: { engine.peers.removePeerChat(peerId: $0, reportChatSpam: $1) })
    }
}

extension TelegramEngine {
    package func returnFromArchive(_ chat: PeerId, threadId: Int64?) -> Signal<Never, NoError> {
        let status = account.postbox.transaction { $0.updatePeerCachedData(peerIds: [chat]) { _, data in unarchived(data) } }
        return combineLatest([peers.updatePeersGroupIdInteractively(peerIds: [chat], groupId: .root),
                              peers.updatePeerMuteSetting(peerId: chat, threadId: threadId, muteInterval: nil) |> ignoreValues, status |> ignoreValues]) |> ignoreValues
    }
}

func unarchived(_ data: CachedPeerData?) -> CachedPeerData? {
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
