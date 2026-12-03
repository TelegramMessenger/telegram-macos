import Postbox
import TelegramCore

public enum AudioPlayerListSource {
    case chat(PeerId, MessageIndex, [Message])
    case profile(EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext)

    public var peerId: PeerId {
        switch self {
        case let .chat(peerId, _, _):
            return peerId
        case let .profile(peer, _, _, _):
            return peer.id
        }
    }
    public var messageIndex: MessageIndex {
        switch self {
        case let .chat(_, messageIndex, _):
            return messageIndex
        case let .profile(peer, file, _, _):
            return MessageIndex(id: MessageId(peerId: peer.id, namespace: 0, id: Int32(clamping: file.fileId.id)), timestamp: Int32.max)
        }
    }
}
