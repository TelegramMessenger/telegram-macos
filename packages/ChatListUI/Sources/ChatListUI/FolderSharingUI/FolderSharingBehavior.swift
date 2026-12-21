import Postbox
import TelegramCore

func folderSharingJoinedChannelIds(_ peers: [EnginePeer]) -> Set<PeerId> {
    return Set(peers.filter { peer in
        if let channel = peer._asPeer() as? TelegramChannel {
            return channel.participationStatus == .member
        }
        return false
    }.map { $0.id })
}
