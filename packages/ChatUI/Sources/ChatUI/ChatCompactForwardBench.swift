#if LOOM_BENCH
import Cocoa
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

enum ChatCompactForwardBench {
    enum Corpus: String {
        case text, album, music, mixed, voice, media
    }

    static let corpus = ProcessInfo.processInfo.environment["SCREENLAB_FORWARD_CORPUS"].flatMap(Corpus.init(rawValue:))
    static let sender = ChatBubbleLoomBench.user(7_770_264, "Alexandra", "From the Archives")
    static let source = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_265)), accessHash: nil,
                                        title: "Museum of Natural History", username: "museum", photo: [], creationDate: 0, version: 0, participationStatus: .member,
                                        info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
                                        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)

    static let plain = ProcessInfo.processInfo.environment["SCREENLAB_FORWARD_PLAIN"] == "1"

    static func forward(_ index: Int32) -> MessageForwardInfo? {
        guard !plain else { return nil }
        let group = (index - 1) / 2
        let date = ChatBubbleCorpus.timestamp(2 * group + 1) - 86_400
        switch group % 4 {
        case 0:
            return MessageForwardInfo(author: sender, source: nil, sourceMessageId: nil, date: date, authorSignature: nil, psaType: nil, flags: [])
        case 1:
            return MessageForwardInfo(author: sender, source: source, sourceMessageId: MessageId(peerId: source.id, namespace: Namespaces.Message.Cloud, id: 32),
                                      date: date, authorSignature: nil, psaType: nil, flags: [])
        case 2:
            return MessageForwardInfo(author: source, source: source, sourceMessageId: MessageId(peerId: source.id, namespace: Namespaces.Message.Cloud, id: 55),
                                      date: date, authorSignature: nil, psaType: nil, flags: [])
        default:
            return MessageForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: date, authorSignature: "Hidden Archivist", psaType: nil, flags: [])
        }
    }

    static func media(_ index: Int32) -> [Media] {
        switch corpus {
        case .album:
            if index % 4 == 0 {
                return [ChatLoomDrawnVisualCorpus.video(index, family: .album)]
            }
            return [ChatLoomDrawnVisualCorpus.photo((index - 1) % 48 + 1, family: .album)]
        case .music:
            return ChatBubbleCorpus.audioMedia(index, family: .music)
        case .mixed:
            let musicFirst = ((index - 1) / 2).isMultiple(of: 2)
            let isMusic = musicFirst != index.isMultiple(of: 2)
            return ChatBubbleCorpus.audioMedia(index, family: isMusic ? .music : .voice)
        case .voice:
            return ChatBubbleCorpus.audioMedia(index, family: .voice)
        case .media:
            let chat = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_200))
            switch ((index - 1) / 2) % 9 {
            case 0: return [ChatLoomDrawnVisualCorpus.photo((index - 1) % 48 + 1, family: .photo)]
            case 1: return [ChatLoomDrawnVisualCorpus.video((index - 1) % 48 + 1, family: .video)]
            case 2: return ChatBubbleCorpus.audioMedia(index, family: .file)
            case 3: return ChatBubbleCorpus.audioMedia(index, family: .voice)
            case 4: return ChatBubbleCorpus.audioMedia(index, family: .music)
            case 5: return Array(ChatLoomDrawnRichCorpus.contacts(index).prefix(1))
            case 6: return ChatLoomDrawnPoll.corpusMedia(index, chat: chat)
            case 7: return ChatLoomDrawnTodo.corpusMedia(index, chat: chat)
            default: return ChatLoomDrawnInvoice.corpusMedia(index, chat: chat)
            }
        default:
            return []
        }
    }
}
#endif
