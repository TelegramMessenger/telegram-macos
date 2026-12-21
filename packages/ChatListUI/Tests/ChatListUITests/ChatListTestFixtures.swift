import Foundation
import TelegramUtils
import CoreGraphics
import FoundationUtils
import LoomAppKit; import Colors
import Postbox
import TelegramCore
import TelegramTheme
import InAppSettings
import ChatHistoryModel
@testable import ChatListUI

enum ChatListLoomBench {
    static func entries(_ items: [EngineChatList.Item], mix: String = "", leadingEntry: UIChatListEntry? = nil) -> [AppearanceWrapperEntry<UIChatListEntry>] {
        var result = items.enumerated().map { i, item in AppearanceWrapperEntry(entry: sampleEntry(item, index: i, mix: mix), appearance: appAppearance) }
        if let leadingEntry = leadingEntry ?? sampleArchive(items, mix: mix) {
            result.insert(AppearanceWrapperEntry(entry: leadingEntry, appearance: appAppearance), at: 0)
        }
        return result
    }

    static var htmlDemoIds: [String] { ChatHTMLDemoHooks.shared.chatIds() }

    static func sampleArchive(_ items: [EngineChatList.Item], mix: String) -> UIChatListEntry? {
        if mix == "aiAssistant", let peer = items.first?.renderedPeer.chatMainPeer {
            return .aiAssistant(ChatListAIAssistantItem(peer: peer, preview: "Ask me anything", timestamp: items.first?.messages.first?.timestamp ?? 0, isOnline: true, unread: 2))
        }
        if mix == "aiChat", let peer = items.first?.renderedPeer.chatMainPeer {
            return .aiChat(ChatListAIChatItem(id: 1, peer: peer, title: "Trip planning", preview: "Draft itinerary", timestamp: items.first?.messages.first?.timestamp ?? 0, unread: 0, pinned: 1), appearMode: .normal, hideContent: false)
        }
        if mix == "htmlDemo", let id = htmlDemoIds.first { return .htmlDemo(0, id) }
        guard mix == "archive" else { return nil }
        let peers = items.prefix(4).enumerated().map { i, item in EngineChatList.GroupItem.Item(peer: item.renderedPeer, isUnread: i % 2 == 0) }
        let group = EngineChatList.GroupItem(id: .archive, topMessage: items.first?.messages.first, items: peers, unreadCount: 3)
        return .group(0, group, false, .normal, .normal, false, nil)
    }

    static func sampleEntry(_ item: EngineChatList.Item, index: Int, mix: String) -> UIChatListEntry {
        var addition: UIChatAdditionalItem?
        if mix == "ads", index < 2 {
            let content: EngineChatList.AdditionalItem.PromoInfo.Content = index == 0 ? .psa(type: "psa", message: nil) : .proxy
            addition = UIChatAdditionalItem(item: EngineChatList.AdditionalItem(item: item, promoInfo: .init(content: content)), index: index)
        }
        let openForum = mix == "hiddenOpen" && index == 4 ? item.renderedPeer.peerId : nil
        return .chat(item, [], addition, filter: .allChats, generalStatus: nil, selectedForum: openForum, appearMode: mix == "shortChats" ? .short : .normal, hideContent: mix.hasPrefix("hidden"), folders: mix == "tags" ? sampleFolders : nil, communityCategories: [:], canPreviewChat: false, assistantReply: mix == "marks" && index % 6 == 4)
    }

    static let sampleNames = ["Alice", "Bob", "Carol", "Dmitry", "Eve", "Frank", "Grace", "Heidi", "Ivan", "Judy"]
    static let sampleTexts = ["See you tomorrow at the station", "A much longer message that certainly needs two lines of preview text in the chat list row to show it", "Short", "Did you see the photos from the trip?", "The quarterly report is attached, please review the numbers before Friday"]

    static func sampleUsers(_ count: Int) -> [Peer] {
        (0 ..< count).map { i in
            TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_772_000 + Int64(i))), accessHash: nil, firstName: sampleNames[i % sampleNames.count], lastName: "Lab \(i)", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: i % 11 == 0 ? [.isVerified] : [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        }
    }

    static func sampleItems(_ users: [Peer], base: Int32, mix: String = "") -> [EngineChatList.Item] {
        if mix == "topics" { return sampleTopicItems(users, base: base) }
        let forums = mix == "forum" || mix == "peerChips" || mix.hasPrefix("hidden")
        return users.enumerated().map { i, user in
            let mono: (Peer, Peer)? = mix == "mono" && i % 3 == 1 ? sampleMonoforum(user, index: i) : nil
            let community: (Peer, Peer)? = mix == "community" && i % 3 == 1 ? sampleCommunity(user, index: i) : nil
            let peer: Peer
            if mix == "anonSaved" && i == 1 {
                peer = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(anonymousSavedMessagesId)), accessHash: nil, firstName: "Author Hidden", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            } else if forums && i % 3 == 1 {
                peer = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id), accessHash: nil, title: user.compactDisplayTitle + " Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            } else if let commPeer = community?.0 {
                peer = commPeer
            } else if (mix == "community" || forums) && i % 3 == 2 {
                peer = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id), accessHash: nil, title: user.compactDisplayTitle + " Team", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            } else if let monoPeer = mono?.0 {
                peer = monoPeer
            } else {
                peer = user
            }
            let timestamp: Int32 = base - Int32(i) * 3_600
            let incoming = i % 4 != 1 || forums || community != nil
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[peer.id] = peer
            let author: Peer = peer is TelegramUser ? peer : user
            peers[author.id] = author
            if let child = community?.1 { peers[child.id] = child }
            let id = MessageId(peerId: community?.1.id ?? peer.id, namespace: Namespaces.Message.Cloud, id: 1000 + Int32(i))
            let message = Message(stableId: UInt32(1000 + i), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? author : nil, text: sampleTexts[i % sampleTexts.count], attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let unread: Int32 = i % 3 == 0 ? Int32(i % 9 + 1) : 0
            let readState = CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: unread > 0 ? 0 : 2000, maxOutgoingReadId: i % 8 == 1 ? 0 : 2000, maxKnownId: 2000, count: unread, markedUnread: false))])
            let muted = i % 5 == 2
            let pinned: UInt16? = i < 3 ? UInt16(3 - i) : nil
            let renderedPeer: EngineRenderedPeer
            if mix == "noPeer" && i == 1 {
                renderedPeer = EngineRenderedPeer(peerId: peer.id, peers: [:], associatedMedia: [:])
            } else if let mono {
                renderedPeer = EngineRenderedPeer(peerId: mono.0.id, peers: [mono.0.id: EnginePeer(mono.0), mono.1.id: EnginePeer(mono.1)], associatedMedia: [:])
            } else {
                renderedPeer = EngineRenderedPeer(peer: EnginePeer(peer))
            }
            let forumTopicData = forums && i % 6 == 4 ? sampleTopics(i, peerId: peer.id).first : nil
            let topForumTopicItems = forums && i % 6 == 1 ? sampleTopics(i, peerId: peer.id, threadPeers: mix == "peerChips" ? users : []) : []
            return EngineChatList.Item(id: .chatList(peer.id), index: .chatList(ChatListIndex(pinningIndex: pinned, messageIndex: MessageIndex(message))), messages: [EngineMessage(message)], readCounters: EnginePeerReadCounters(state: readState, isMuted: muted), isMuted: muted, draft: nil, threadData: nil, renderedPeer: renderedPeer, presence: nil, hasUnseenMentions: i % 13 == 6, hasUnseenReactions: i % 17 == 8, hasUnseenPollVotes: false, forumTopicData: forumTopicData, topForumTopicItems: topForumTopicItems, hasFailed: false, isContact: true, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
        }.sorted { $0.index > $1.index }
    }

    static let sampleTopicNames = ["General", "Design review", "Releases", "Random"]

    static func sampleTopicItems(_ users: [Peer], base: Int32) -> [EngineChatList.Item] {
        guard let first = users.first else { return [] }
        let forum: Peer = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_781_000)), accessHash: nil, title: first.compactDisplayTitle + " Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum, .isCreator], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let colors: [Int32] = [0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98]
        return users.enumerated().map { i, user in
            let threadId: Int64 = i == 0 ? 1 : 100 + Int64(i)
            let timestamp: Int32 = base - Int32(i) * 3_600
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[forum.id] = forum; peers[user.id] = user
            let message = Message(stableId: UInt32(5000 + i), stableVersion: 0, id: MessageId(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 1000 + Int32(i)), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: threadId, timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: sampleTexts[i % sampleTexts.count], attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let data = MessageHistoryThreadData(creationDate: base - 86_400, isOwnedByMe: i % 2 == 0, author: user.id, info: .init(title: sampleTopicNames[i % sampleTopicNames.count], icon: nil, iconColor: colors[i % colors.count]), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 2000, maxKnownMessageId: 2000, maxOutgoingReadId: 2000, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
            let readState = CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: 2000, maxOutgoingReadId: 2000, maxKnownId: 2000, count: 0, markedUnread: false))])
            let pinned: UInt16? = i < 2 ? UInt16(2 - i) : nil
            return EngineChatList.Item(id: .forum(threadId), index: .forum(pinnedIndex: pinned.map { .index(Int($0)) } ?? .none, timestamp: timestamp, threadId: threadId, namespace: Namespaces.Message.Cloud, id: message.id.id), messages: [EngineMessage(message)], readCounters: EnginePeerReadCounters(state: readState, isMuted: false), isMuted: false, draft: nil, threadData: data, renderedPeer: EngineRenderedPeer(peer: EnginePeer(forum)), presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
        }.sorted { $0.index > $1.index }
    }

    static let sampleFolders: FilterData = {
        let tabs: [ChatListFilter] = ["Personal", "Work"].enumerated().map { i, name in
            .filter(id: Int32(10 + i), title: .init(text: name, entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [.contacts], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: PeerNameColor(rawValue: Int32(i))))
        }
        return FilterData(filter: .allChats, tabs: [.allChats] + tabs, showTags: true)
    }()

    static func sampleMonoforum(_ user: Peer, index i: Int) -> (Peer, Peer) {
        let mainId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_778_000 + Int64(i)))
        let monoId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id)
        let main = TelegramChannel(id: mainId, accessHash: nil, title: user.compactDisplayTitle + " News", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: monoId)
        let mono = TelegramChannel(id: monoId, accessHash: nil, title: user.compactDisplayTitle + " News", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isMonoforum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: mainId)
        return (mono, main)
    }

    static func sampleTopics(_ i: Int, peerId: PeerId, threadPeers: [Peer] = []) -> [EngineChatList.ForumTopicData] {
        (0 ..< 3).map { k in
            let threadPeer = threadPeers.isEmpty ? nil : threadPeers[(i + k + 1) % threadPeers.count]
            return EngineChatList.ForumTopicData(id: Int64(k == 0 ? 1 : 10 + k), title: threadPeer?.compactDisplayTitle ?? sampleTopicNames[(i + k) % sampleTopicNames.count], iconFileId: nil, iconColor: 0x6FB9F0, maxOutgoingReadMessageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 0), isUnread: k == 1, threadPeer: threadPeer.map { EnginePeer($0) })
        }
    }

    static func sampleCommunity(_ user: Peer, index i: Int) -> (Peer, Peer) {
        let communityId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id)
        let community = TelegramCommunity(id: communityId, accessHash: nil, title: user.compactDisplayTitle + " Community", photo: [], creationDate: 0, participationStatus: .member, flags: TelegramCommunityFlags(), collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        let childId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_780_000 + Int64(i)))
        let child = TelegramChannel(id: childId, accessHash: nil, title: "Announcements", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: communityId)
        return (community, child)
    }
}
