#if LOOM_BENCH
import Cocoa
import ChatHistoryModel
import InAppSettings
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

enum ChatCompactListBench {
    static let legacy = ProcessInfo.processInfo.environment["SCREENLAB_NO_COMPACT"] == "1"
    static let mixed = ProcessInfo.processInfo.environment["SCREENLAB_LIST_MEDIA_CORPUS"] == "1"
    static let autoplay = AutoplayMediaPreferences.defaultSettings.withUpdatedAutoplayVideos(false).withUpdatedAutoplayPreloadVideos(false)

    static func message(_ id: Int32, chat: Peer, me: Peer, members: [Peer], albums: Bool) -> Message {
        let block = (id - 1) / 14
        let position = (id - 1) % 14
        let grouped = albums && position < 3
        let isChannel = (chat as? TelegramChannel)?.isChannel == true
        let outgoing = !isChannel && (block + (grouped ? 0 : position / 3)).isMultiple(of: 2)
        let author = isChannel ? chat : outgoing ? me : members.isEmpty ? chat : members[Int(block) % members.count]
        let groupKey = grouped ? 7_900_000 + Int64(block) : nil
        let text: String
        let media: [Media]
        let seed: Int32 = 1 + (id - 1) % 48
        switch position {
        case 0, 2, 3:
            media = [ChatLoomDrawnVisualCorpus.photo(seed, family: grouped ? .album : .photo)]
            text = position == 2 ? "A caption that wraps at narrow widths and stays attached to the photo." : ""
        case 1, 4:
            media = [ChatLoomDrawnVisualCorpus.video(seed, family: grouped ? .album : .video)]
            text = position == 4 ? "Video with a caption" : ""
        case 5, 6:
            media = ChatBubbleCorpus.audioMedia(id, family: position == 5 ? .file : .voice)
            text = ""
        case 7:
            media = ChatBubbleCorpus.audioMedia(id, family: .music)
            text = ""
        case 8, 13:
            media = ChatLoomDrawnPoll.corpusMedia(id, chat: chat.id)
            text = ""
        case 9:
            media = ChatLoomDrawnTodo.corpusMedia(block * 2 + 2, chat: author.id)
            text = ""
        case 10, 12:
            media = ChatLoomDrawnInvoice.corpusMedia(position == 10 ? block * 2 + 2 : block * 2 + 1, chat: chat.id)
            text = ""
        default:
            let contacts = ChatLoomDrawnRichCorpus.contacts(id)
            media = [contacts[Int(block) % contacts.count]]
            text = ""
        }
        var peers = SimpleDictionary<PeerId, Peer>()
        for peer in [chat, me, author, ChatLoomDrawnRichCorpus.contactPeer] + members {
            peers[peer.id] = peer
        }
        var attributes: [MessageAttribute] = []
        if isChannel {
            attributes.append(ViewCountMessageAttribute(count: Int(1200 + id * 7)))
            if (grouped ? block : id).isMultiple(of: 2) {
                attributes.append(AuthorSignatureMessageAttribute(signature: "Bubble Author"))
            }
        }
        if position == 10 {
            let payment = ReplyMarkupButton(title: "Pay", titleWhenForwarded: nil, action: .payment, style: nil)
            attributes.append(ReplyMarkupMessageAttribute(rows: [.init(buttons: [payment])], flags: [.inline], placeholder: nil))
        }
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id),
                       globallyUniqueId: nil, groupingKey: groupKey, groupInfo: groupKey.map { MessageGroupInfo(stableId: UInt32($0)) },
                       threadId: nil, timestamp: 1_700_000_000 + block * 3600 + position * 60,
                       flags: outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                       author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: SimpleDictionary(),
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}
#endif
