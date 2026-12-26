#if DEBUG || SAMPLE_ACCOUNT
import Foundation
import Postbox
import TelegramCore

extension OfflineAccountSeed {
    static let messageGroupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_300))

    private struct Line {
        var author = friendId
        var text = ""
        var entities: [(String, MessageTextEntityType)] = []
        var media: [Media] = []
        var tags: MessageTags = []
        var attributes: [MessageAttribute] = []
        var album: Int64?
        var forwardedFrom: PeerId?

        var allAttributes: [MessageAttribute] {
            let source = text as NSString
            let entities = entities.map { part, type in
                let range = source.range(of: part)
                return MessageTextEntity(range: range.lowerBound ..< range.upperBound, type: type)
            }
            return (entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)]) + attributes
        }
    }

    static func populateMessageGroup(transaction: Transaction, timestamp: Int32) {
        storeReactions(transaction: transaction)
        let id = messageGroupId, lines = linesOfEveryKind(timestamp: timestamp)
        let messages = lines.enumerated().map { index, line in
            StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), customStableId: nil, globallyUniqueId: nil, groupingKey: line.album, threadId: nil,
                         timestamp: timestamp - Int32(lines.count - index) * 60 - (index < 14 ? 86_400 : 0), flags: line.author == selfId ? [] : [.Incoming], tags: line.tags, globalTags: [], localTags: [],
                         forwardInfo: line.forwardedFrom.map { StoreMessageForwardInfo(authorId: $0, sourceId: nil, sourceMessageId: nil, date: timestamp - 172_800, authorSignature: nil, psaType: nil, flags: []) },
                         authorId: line.author, text: line.text, attributes: line.allAttributes, media: line.media)
        }
        let group = TelegramGroup(id: id, title: "Message Lab", photo: [], participantCount: 3, role: .creator(rank: nil), membership: .Member, flags: [],
                                  defaultBannedRights: .init(flags: [], untilDate: .max), migrationReference: nil, creationDate: timestamp - 172_800, version: 0)
        transaction.updatePeersInternal([group], update: { _, updated in updated })
        storeMembers(of: id, about: "One message of every kind", transaction: transaction, timestamp: timestamp)
        transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        for tag in [nil, .pinned, .photoOrVideo, .photo, .polls, .webPage] as [MessageTags?] {
            transaction.closeHistoryRange(peerId: id, threadId: nil, namespace: Namespaces.Message.Cloud, space: tag.map { .tag($0) } ?? .everywhere, range: 1 ... Int32.max)
        }
    }

    private static func linesOfEveryKind(timestamp: Int32) -> [Line] {
        func reply(_ index: Int32, quote: String? = nil) -> ReplyMessageAttribute {
            ReplyMessageAttribute(messageId: MessageId(peerId: messageGroupId, namespace: Namespaces.Message.Cloud, id: index), threadMessageId: nil,
                                  quote: quote.map { EngineMessageReplyQuote(text: $0, offset: nil, entities: [], media: nil) }, isQuote: quote != nil, innerSubject: nil)
        }
        func photo(_ id: Int64, _ item: Int) -> TelegramMediaImage {
            TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id),
                               representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 360), resource: resource(items[item]), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
                               immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        let code = "let rig = Rig()\nrig.start()\nprint(rig.state)"
        let quote = (1 ... 6).map { "Line \($0) of a long quote" }.joined(separator: "\n")
        let options = ["Monday", "Tuesday", "Friday"].enumerated().map { TelegramMediaPollOption(text: $1, entities: [], opaqueIdentifier: Data([UInt8($0)]), date: nil, addedBy: nil) }
        func poll(_ id: Int64, _ question: String, votes: [Int32]?) -> TelegramMediaPoll {
            let voters = votes?.enumerated().map { TelegramMediaPollOptionVoters(selected: $0 == 0, opaqueIdentifier: options[$0].opaqueIdentifier, count: $1, isCorrect: false, recentVoters: $1 == 0 ? [] : [friendId]) }
            return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .public, kind: .poll(multipleAnswers: votes != nil), text: question, textEntities: [], options: options, correctAnswers: nil,
                                     results: TelegramMediaPollResults(voters: voters, totalVoters: votes?.reduce(0, +) ?? 2, recentVoters: [friendId, secondFriendId], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        }
        func voter(_ peerId: PeerId, _ value: MessageReaction.Reaction) -> ReactionsMessageAttribute.RecentPeer {
            .init(value: value, isLarge: false, isUnseen: false, isMy: peerId == selfId, peerId: peerId, timestamp: timestamp - 90)
        }
        let reactions = ReactionsMessageAttribute(canViewList: true, isTags: false,
                                                  reactions: [MessageReaction(value: .builtin("👍"), count: 2, chosenOrder: nil), MessageReaction(value: .builtin("🔥"), count: 1, chosenOrder: 0)],
                                                  recentPeers: [voter(friendId, .builtin("👍")), voter(secondFriendId, .builtin("👍")), voter(selfId, .builtin("🔥"))], topPeers: [])
        let page = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 9_501), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "https://example.org/rig", displayUrl: "example.org/rig", hash: 0, type: "article", websiteName: "Example", title: "How the rig works", text: "A short text about the rig and its samples.",
            embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: photo(9_304, 0), file: nil, story: nil, attributes: [], instantPage: nil)))
        let place = TelegramMediaMap(latitude: 50, longitude: 14.4, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Lab Building", address: "1 Sample Street", provider: nil, id: nil, type: nil))
        let list = TelegramMediaTodo(flags: [.othersCanComplete], text: "Before the visit", textEntities: [], items: [.init(text: "Clean the bench", entities: [], id: 1), .init(text: "Label the samples", entities: [], id: 2)],
                                     completions: [.init(id: 1, date: timestamp - 500, completedBy: friendId)])
        return [
            Line(text: "Bold, italic, struck, under, mono and a secret word", entities: [("Bold", .Bold), ("italic", .Italic), ("struck", .Strikethrough), ("under", .Underline), ("mono", .Code), ("secret word", .Spoiler)]),
            Line(author: secondFriendId, text: "See https://example.org or our page, mail lab@example.org, call +1 555 0100, ask @alice_lab about #samples",
                 entities: [("https://example.org", .Url), ("our page", .TextUrl(url: "https://example.org/page")), ("lab@example.org", .Email), ("+1 555 0100", .PhoneNumber), ("@alice_lab", .Mention), ("#samples", .Hashtag)]),
            Line(text: code, entities: [(code, .Pre(language: "swift"))]),
            Line(author: secondFriendId, text: quote + "\nMy answer", entities: [(quote, .BlockQuote(isCollapsed: true))]),
            Line(author: selfId, text: "I agree with you", attributes: [reply(2), reactions]),
            Line(text: "We meet tomorrow at noon, Bob", entities: [("tomorrow at noon", .FormattedDate(format: .relative, date: timestamp + 80_000)), ("Bob", .TextMention(peerId: secondFriendId))]),
            Line(text: "Three photos", media: [photo(9_301, 0)], tags: [.photoOrVideo, .photo], album: 1),
            Line(media: [photo(9_302, 1)], tags: [.photoOrVideo, .photo], album: 1),
            Line(media: [photo(9_303, 0)], tags: [.photoOrVideo, .photo], album: 1),
            Line(media: [poll(9_401, "When do we calibrate the rig?", votes: nil)], tags: [.polls]),
            Line(author: secondFriendId, media: [poll(9_402, "Which samples do we keep?", votes: [3, 1, 0])], tags: [.polls]),
            Line(author: selfId, media: [place]),
            Line(text: "The article https://example.org/rig", entities: [("https://example.org/rig", .Url)], media: [page], tags: [.webPage]),
            Line(author: secondFriendId, text: "A forwarded note", forwardedFrom: friendId),
            Line(author: selfId, media: [list]),
            Line(text: "The first pinned note about the samples", tags: [.pinned]),
            Line(author: secondFriendId, text: "The second pinned note about the rig", tags: [.pinned]),
            Line(media: [TelegramMediaAction(action: .pinnedMessageUpdated)], attributes: [reply(17)]),
            Line(author: selfId, text: "😀"),
            Line(author: selfId, text: "A longer answer of mine that goes over more than one line, so that the time stands at the end of the last line and the bubble keeps its width",
                 attributes: [EditedMessageAttribute(date: timestamp - 30, isHidden: false), reply(16, quote: "pinned note")]),
            Line(text: "Thanks, see the list", attributes: [reactions])
        ]
    }

    private static func storeReactions(transaction: Transaction) {
        let icon = file(items[1], mimeType: "image/png", size: 0, attributes: [.FileName(fileName: "photo.png"), .ImageSize(size: PixelDimensions(width: 100, height: 100))])
        let motion = file(items[6], mimeType: "application/x-tgsticker", size: 0, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .FileName(fileName: "sticker.tgs")])
        let names = [("👍", "Thumbs Up"), ("👎", "Thumbs Down"), ("❤", "Red Heart"), ("🔥", "Fire"), ("🎉", "Party Popper"), ("😁", "Beaming Face"), ("🤔", "Thinking Face")]
        let list = AvailableReactions(hash: 0, reactions: names.map { emoji, title in
            AvailableReactions.Reaction(isEnabled: true, isPremium: false, value: .builtin(emoji), title: title, staticIcon: icon, appearAnimation: motion, selectAnimation: motion,
                                        activateAnimation: motion, effectAnimation: motion, aroundAnimation: motion, centerAnimation: motion)
        })
        guard let entry = CodableEntry(list) else { return }
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: 0)
        transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.availableReactions, key: key), entry: entry)
    }
}
#endif
