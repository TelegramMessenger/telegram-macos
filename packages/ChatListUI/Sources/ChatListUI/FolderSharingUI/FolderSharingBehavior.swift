import TelegramCore

func folderSharingJoinedChannelIds(_ peers: [EnginePeer]) -> Set<EnginePeer.Id> {
    return Set(peers.filter { peer in
        if case let .channel(channel) = peer {
            return channel.participationStatus == .member
        }
        return false
    }.map { $0.id })
}
