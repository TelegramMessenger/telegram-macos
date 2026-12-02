#if LOOM_BENCH
import Cocoa
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

enum ChatCompactReplyBench {
    static let enabled = ProcessInfo.processInfo.environment["SCREENLAB_REPLY_CORPUS"] != nil
    private static let photo = ChatLoomDrawnVisualCorpus.photo(3, family: .photo)
    private static let video = ChatLoomDrawnVisualCorpus.video(4, family: .video)
    private static let external = ChatBubbleLoomBench.user(9_105_322, "External", "Author")

    static func store(mediaBox: MediaBox) {
        ChatLoomDrawnVisualCorpus.store([photo, video], mediaBox: mediaBox)
    }

    static func message(_ index: Int32, chat: Peer, author: Peer, incoming: Bool, peers: SimpleDictionary<PeerId, Peer>,
                        attributes: [MessageAttribute]) -> Message {
        let timestamp = ChatBubbleCorpus.timestamp(index)
        let kind = ((index - 1) / 2) % 8
        let media: [Media]
        let text: String
        switch kind {
        case 0:
            media = []
            text = index % 2 == 0 ? "I’ll bring it tomorrow." : "This reply wraps onto a second line at a narrow width so we can check where the date goes."
        case 1:
            media = [index % 2 == 0 ? photo : video]
            text = "The media caption"
        case 2:
            media = ChatBubbleCorpus.audioMedia(index, family: .file)
            text = ""
        case 3:
            media = ChatBubbleCorpus.audioMedia(index, family: .voice)
            text = ""
        case 4:
            media = ChatBubbleCorpus.media(index, family: .stickers)
            text = ""
        case 5:
            media = Array(ChatLoomDrawnRichCorpus.contacts(index).prefix(1))
            text = ""
        case 6:
            media = ChatBubbleCorpus.audioMedia(index, family: .music)
            text = ""
        default:
            media = ChatBubbleCorpus.audioMedia(index, family: .round)
            text = ""
        }
        let id = MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: index)
        let reference = ((index - 1) / 16) % 6
        var associated = SimpleDictionary<MessageId, Message>()
        var associatedIds: [MessageId] = []
        var stories: [StoryId: CodableEntry] = [:]
        var allPeers = peers
        allPeers[author.id] = author
        allPeers[external.id] = external
        let quotedText = "Please bring the camera on Saturday. We should have enough time to take the long route."
        let quote = EngineMessageReplyQuote(text: quotedText, offset: 0, entities: [], media: reference == 1 ? photo : nil)
        let replyAttributes: [MessageAttribute]
        if reference == 2 || reference == 3 {
            let storyId = StoryId(peerId: external.id, id: 1)
            if reference == 2 {
                let story = Stories.Item(id: 1, timestamp: timestamp, expirationTimestamp: timestamp + 86400, media: photo,
                                         alternativeMediaList: [], mediaAreas: [], text: "A photo from the trip", entities: [],
                                         views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true,
                                         isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false,
                                         isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, authorId: nil, folderIds: nil)
                stories[storyId] = CodableEntry(Stories.StoredItem.item(story))
            } else {
                stories[storyId] = CodableEntry(data: Data())
            }
            replyAttributes = [ReplyStoryAttribute(storyId: storyId)]
        } else if reference == 4 {
            replyAttributes = [QuotedReplyMessageAttribute(peerId: external.id, authorName: "External Author", quote: quote, isQuote: true)]
        } else {
            let targetPeer = reference == 5 ? external : chat
            let targetId = MessageId(peerId: targetPeer.id, namespace: Namespaces.Message.Cloud, id: index + 30_000)
            let target = Message(stableId: UInt32(targetId.id), stableVersion: 0, id: targetId, globallyUniqueId: nil,
                                 groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp - 60, flags: [.Incoming],
                                 tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                 author: reference == 5 ? external : author, text: quotedText, attributes: [], media: reference == 0 ? [photo] : [],
                                 peers: allPeers, associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:],
                                 associatedThreadInfo: nil, associatedStories: [:])
            associated[targetId] = target
            associatedIds.append(targetId)
            replyAttributes = [ReplyMessageAttribute(messageId: targetId, threadMessageId: nil, quote: reference == 1 ? quote : nil,
                                                     isQuote: reference == 1, innerSubject: nil)]
        }
        return Message(stableId: UInt32(index), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil,
                       threadId: nil, timestamp: timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
                       customTags: [], forwardInfo: nil, author: author, text: text, attributes: attributes + replyAttributes, media: media,
                       peers: allPeers, associatedMessages: associated, associatedMessageIds: associatedIds, associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: stories)
    }
}
#endif
