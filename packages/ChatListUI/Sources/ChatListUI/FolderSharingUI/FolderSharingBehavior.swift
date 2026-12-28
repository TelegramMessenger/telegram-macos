import TelegramCore

func folderSharingJoinedChannelIds(_ peers: [EnginePeer]) -> Set<EnginePeer.Id> {
    return Set(peers.filter { peer in
        if let channel = peer._asPeer() as? TelegramChannel {
            return channel.participationStatus == .member
        }
        return false
    }.map { $0.id })
}
