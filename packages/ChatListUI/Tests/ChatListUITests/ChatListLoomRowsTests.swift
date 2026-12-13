import XCTest
import AppKit
import DateUtils
import Postbox
import TelegramCore
import TGUIKit
import LoomCore
import TelegramTheme
import InAppSettings
import ColorPalette
import TelegramUtils
import InlineStickerLayer
@testable import ChatListUI

final class ChatListLoomRowsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        if !ChatListUIHooks.isInstalled { ChatListUIHooks.install(.placeholder) }
        TelegramUtilsHooks.install(TelegramUtilsHooks(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { _ in "" }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { PeerId(0) }))
    }

    func testAuctionNoticeTitleResolvesLoopingGiftStickersAndForumChipsKeepOneFrame() throws {
        let gift = stickerFile(id: 40102, mimeType: "application/x-tgsticker")
        let topic = stickerFile(id: 40103, mimeType: "bundle/lottie")
        let title = NSMutableAttributedString(attributedString: .embeddedAnimated(gift))
        title.append(NSAttributedString(string: " Auction"))
        let giftFiles = ChatListLoomRows.Cache().auctionGiftFiles
        giftFiles.update(title: title)

        guard case let .spans(parsedTitle) = ChatListLoomRows.chipSpans(title, base: .black, block: nil, anyFile: true) else { return XCTFail("no spans") }
        let titleRuns = parsedTitle.rich.runs
        let lastRun = try XCTUnwrap(titleRuns.last)
        XCTAssertEqual((parsedTitle.string as NSString).substring(with: lastRun.range), " Auction")
        let giftRun = try XCTUnwrap(titleRuns.first)
        let giftID = try XCTUnwrap(giftRun.emoji)
        XCTAssertEqual(giftID, "gift.40102")
        XCTAssertEqual(giftRun.size, Double(CGFloat.text))
        XCTAssertEqual(giftRun.weight, "regular")
        let resolvedGift = try XCTUnwrap(ChatListLoomRows.RowImages.inlineSticker(for: giftID))
        XCTAssertEqual(resolvedGift.file.fileId, gift.fileId)
        XCTAssertEqual(resolvedGift.playPolicy, .loop)

        guard case let .spans(parsedTopic) = ChatListLoomRows.chipSpans(.embeddedAnimated(topic), base: .black, block: nil) else { return XCTFail("no spans") }
        let topicID = try XCTUnwrap(parsedTopic.rich.runs.first?.emoji)
        XCTAssertEqual(topicID, "topic." + topic.resource.id.stringRepresentation)
        let resolvedTopic = try XCTUnwrap(ChatListLoomRows.RowImages.inlineSticker(for: topicID))
        XCTAssertEqual(resolvedTopic.file.fileId, topic.fileId)
        XCTAssertEqual(resolvedTopic.playPolicy, .framesCount(1))
        giftFiles.update(title: nil)
        XCTAssertNil(ChatListLoomRows.RowImages.inlineSticker(for: giftID))
    }

    func testAuctionGiftRegistrationEndsWithTheRowOrItsCache() {
        let gift = stickerFile(id: 40104, mimeType: "application/x-tgsticker")
        let title = NSAttributedString.embeddedAnimated(gift)
        let giftID = "gift.40104"
        var cache: ChatListLoomRows.Cache? = ChatListLoomRows.Cache()
        let secondCache = ChatListLoomRows.Cache()
        cache?.auctionGiftFiles.update(title: title)
        secondCache.auctionGiftFiles.update(title: title)
        XCTAssertNotNil(ChatListLoomRows.RowImages.inlineSticker(for: giftID))
        secondCache.auctionGiftFiles.update(title: nil)
        XCTAssertNotNil(ChatListLoomRows.RowImages.inlineSticker(for: giftID))
        cache = nil
        XCTAssertNil(ChatListLoomRows.RowImages.inlineSticker(for: giftID))
    }

    private func stickerFile(id: Int64, mimeType: String) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: [], alternativeRepresentations: [])
    }

    func testMonoforumRowsBelowTheFirstWindowPassTheirChannelToTheAvatars() {
        let items = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(60), base: 1_700_000_000, mix: "mono")
        let window = ChatListLoomBody.windowRows(viewport: 900)
        let below = items.dropFirst(window)
        let monoforums = below.filter { $0.renderedPeer.chatMainPeer?._asPeer().isMonoForum == true }
        XCTAssertGreaterThan(monoforums.count, 8)
        for item in monoforums {
            let peers = ChatListLoomRows.avatarPeers(item)
            let mono = peers.first as? TelegramChannel
            XCTAssertEqual(peers.count, 2)
            XCTAssertEqual(peers.last?.id, mono?.linkedMonoforumId)
            XCTAssertEqual(peers.last?.id, item.renderedPeer.chatOrMonoforumMainPeer?.id)
        }
        for item in below where item.renderedPeer.chatMainPeer?._asPeer().isMonoForum != true {
            XCTAssertEqual(ChatListLoomRows.avatarPeers(item).map(\.id), [item.renderedPeer.peerId])
        }
    }

    func testCommunityAndForumRowsCarryTheirAuthorsForTheInlineAvatar() {
        let items = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(12), base: 1_700_000_000, mix: "community")
        let communities = items.filter { $0.renderedPeer.chatMainPeer?._asPeer() is TelegramCommunity }
        XCTAssertFalse(communities.isEmpty)
        for item in communities {
            let message = item.messages.first?._asMessage()
            XCTAssertNotEqual(message?.id.peerId, item.renderedPeer.peerId)
            XCTAssertEqual(ChatListLoomRows.embeddedAuthors(item).map(\.id), [message?.author?.id].compactMap { $0 })
        }
        let spans = ChatListLoomRows.senderSpans("Dan", author: communities.first?.messages.first?._asMessage().author)
        XCTAssertEqual(spans.count, 3)
        XCTAssertEqual(ChatListLoomRows.senderSpans("You", author: nil).count, 1)
    }

    func testBoldSpansKeepLegacysSemiboldWeight() {
        XCTAssertEqual(ChatListLoomRows.spanWeight(NSFont.systemFont(ofSize: 10, weight: .semibold)), "semibold")
        XCTAssertEqual(ChatListLoomRows.spanWeight(NSFont.systemFont(ofSize: 10, weight: .bold)), "bold")
        let tag = NSAttributedString(string: "WORK", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold)])
        guard case let .spans(parsed) = ChatListLoomRows.spans(tag, base: .black) else { return XCTFail("no spans") }
        XCTAssertEqual(parsed.rich.runs.first?.weight, "semibold")
    }

    func testCommunityDropdownImageIsCachedPerPaletteAndAppearance() {
        let day = ChatListLoomRows.communityDropdownImage(palette: dayClassicPalette)
        XCTAssertTrue(day === ChatListLoomRows.communityDropdownImage(palette: dayClassicPalette))
        XCTAssertNotEqual(ChatListLoomRows.communityDropdownKey(dayClassicPalette), ChatListLoomRows.communityDropdownKey(nightAccentPalette))
        let night = ChatListLoomRows.communityDropdownImage(palette: nightAccentPalette)
        XCTAssertFalse(day === night)
        XCTAssertTrue(night === ChatListLoomRows.communityDropdownImage(palette: nightAccentPalette))
    }

    func testInlineAvatarSitsAtTheTopLeftOfTheEmojiBox() throws {
        let side: CGFloat = 4
        let source = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        source.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        source.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = try XCTUnwrap(source.makeImage())
        let placed = try XCTUnwrap(ChatListLoomRows.RowImages.place(image, side: side, canvas: CGSize(width: 11, height: 11), scale: 2))
        XCTAssertEqual(placed.width, 22)
        XCTAssertEqual(placed.height, 22)
    }

    func testBirthdayAvatarMaskClearsTheLegacyEllipseAtBothScales() throws {
        for scale in [1, 2] {
            let image = try XCTUnwrap(ChatListLoomRows.RowImages.birthdayAvatarMask(scale: CGFloat(scale)))
            XCTAssertEqual(image.width, 30 * scale)
            XCTAssertEqual(image.height, 30 * scale)
            let bitmap = NSBitmapImageRep(cgImage: image)
            XCTAssertEqual(bitmap.colorAt(x: 10 * scale, y: 15 * scale)?.alphaComponent, 0)
            XCTAssertEqual(bitmap.colorAt(x: 13 * scale, y: 15 * scale)?.alphaComponent, 1)
            XCTAssertEqual(bitmap.colorAt(x: 30 * scale - 1, y: 15 * scale)?.alphaComponent, 1)
            XCTAssertEqual(bitmap.colorAt(x: 11 * scale, y: 5 * scale)?.alphaComponent, 1)
            XCTAssertEqual(bitmap.colorAt(x: 11 * scale, y: 25 * scale)?.alphaComponent, 1)
        }
    }

    func testCacheInvalidatesOnlyExpiredPresenceRowsAndClearsOnDayRollover() {
        let items = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(50), base: 1_700_000_000)
        let entries = ChatListLoomBench.entries(items)
        let cache = ChatListLoomRows.Cache()
        let baseNow: Double = 1_700_000_000
        let day0: Double = 1_699_920_000
        let day1: Double = day0 + 86_400

        for (i, entry) in entries.enumerated() {
            let key = ChatListLoomRows.key(entry.entry.stableId)
            let expiry: Double? = i == 0 ? baseNow + 10 : (i == 1 ? baseNow + 120 : nil)
            cache.storePending(entry, key: key, expiresAt: expiry)
        }
        let key0 = ChatListLoomRows.key(entries[0].entry.stableId)
        let key1 = ChatListLoomRows.key(entries[1].entry.stableId)

        XCTAssertEqual(cache.invalidateExpired(now: baseNow + 5, dayStart: day0), 0)
        XCTAssertEqual(cache.recordCount, 50)

        XCTAssertEqual(cache.invalidateExpired(now: baseNow + 10, dayStart: day0), 1)
        XCTAssertEqual(cache.recordCount, 49)
        XCTAssertFalse(cache.hasRecord(for: key0))
        XCTAssertTrue(cache.hasRecord(for: key1))
        XCTAssertNil(cache.presenceExpiries[key0])
        XCTAssertEqual(cache.presenceExpiries[key1], baseNow + 120)

        XCTAssertEqual(cache.invalidateExpired(now: baseNow + 200, dayStart: day1), 49)
        XCTAssertEqual(cache.recordCount, 0)
        XCTAssertTrue(cache.presenceExpiries.isEmpty)

        let onlinePresence = TelegramUserPresence(status: .present(until: Int32(baseNow + 30)), lastActivity: Int32(baseNow))
        let offlinePresence = TelegramUserPresence(status: .present(until: Int32(baseNow - 5)), lastActivity: Int32(baseNow - 60))
        let recentlyActive = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: Int32(baseNow - 10))
        XCTAssertEqual(ChatListLoomRows.presenceOfflineAt(onlinePresence, timeDifference: 0, now: baseNow), baseNow + 31)
        XCTAssertNil(ChatListLoomRows.presenceOfflineAt(offlinePresence, timeDifference: 0, now: baseNow))
        XCTAssertEqual(ChatListLoomRows.presenceOfflineAt(recentlyActive, timeDifference: 0, now: baseNow), baseNow + 21)
    }

    func testEveryUsedEntryHasALoomRow() throws {
        let items = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(4), base: 1_700_000_000)
        let first = try XCTUnwrap(items.first)
        let short = ChatListLoomBench.sampleEntry(first, index: 0, mix: "shortChats")
        guard case let .chat(_, _, _, _, _, _, appearMode, _, _, _, _, _) = short else { return XCTFail() }
        XCTAssertEqual(appearMode, .short)
        let anonymous = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(4), base: 1_700_000_000, mix: "anonSaved").first { $0.renderedPeer.peerId.isAnonymousSavedMessages }
        let peerless = EngineChatList.Item(id: .chatList(first.renderedPeer.peerId), index: first.index, messages: first.messages, readCounters: first.readCounters, isMuted: false, draft: nil, threadData: nil, renderedPeer: EngineRenderedPeer(peerId: first.renderedPeer.peerId, peers: [:], associatedMedia: [:]), presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
        XCTAssertNil(peerless.renderedPeer.chatMainPeer)
        let hiddenStatus: UIChatListEntry = .chat(first, [], nil, filter: .allChats, generalStatus: .hidden(false), selectedForum: nil, appearMode: .normal, hideContent: false, folders: nil, communityCategories: [:], canPreviewChat: false, assistantReply: false)
        let threaded = EngineChatList.Item(id: .chatList(first.renderedPeer.peerId), index: first.index, messages: first.messages, readCounters: first.readCounters, isMuted: false, draft: nil, threadData: ChatListLoomBench.sampleTopicItems(ChatListLoomBench.sampleUsers(2), base: 1_700_000_000).first?.threadData, renderedPeer: first.renderedPeer, presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: true, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
        XCTAssertNotNil(threaded.threadData)
        let noPeer = try XCTUnwrap(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(4), base: 1_700_000_000, mix: "noPeer").first { $0.renderedPeer.chatMainPeer == nil })
        let chats: [UIChatListEntry] = [ChatListLoomBench.sampleEntry(first, index: 0, mix: ""), short, hiddenStatus, ChatListLoomBench.sampleEntry(threaded, index: 0, mix: ""), ChatListLoomBench.sampleEntry(noPeer, index: 1, mix: "noPeer"), ChatListLoomBench.sampleEntry(try XCTUnwrap(anonymous), index: 1, mix: "anonSaved"), ChatListLoomBench.sampleEntry(peerless, index: 0, mix: "")]
        for entry in chats {
            XCTAssertTrue(ChatListLoomRows.isNative(entry))
            XCTAssertEqual(ChatListLoomRows.route(entry), .chat)
        }
        for mix in ["aiAssistant", "aiChat"] {
            let entry = try XCTUnwrap(ChatListLoomBench.sampleArchive(items, mix: mix), mix)
            XCTAssertEqual(ChatListLoomRows.route(entry), .synthetic, mix)
            XCTAssertFalse(ChatListLoomRows.isNative(entry), mix)
            XCTAssertNotNil(ChatListLoomRows.synthesized(entry), mix)
        }
        XCTAssertEqual(ChatListLoomRows.route(try XCTUnwrap(ChatListLoomBench.sampleArchive(items, mix: "archive"))), .archive)
        XCTAssertEqual(ChatListLoomRows.route(.space), .space)
        let states: [UIChatListEntry] = [.empty(.allChats, .plain, .dual, nil, hideContent: false, hiddenByFocus: false), .loading(.allChats), .grace(true), .birthdays([]), .systemDeprecated(.allChats), .suspicious(NewSessionReview(id: 1, device: "Mac", location: "Here", timestamp: 0))]
        for entry in states {
            XCTAssertEqual(ChatListLoomRows.route(entry), .state)
        }
        XCTAssertEqual(ChatListLoomRows.route(.group(0, EngineChatList.GroupItem(id: .root, topMessage: nil, items: [], unreadCount: 0), false, .normal, .normal, false, nil)), .none)
        XCTAssertEqual(ChatListLoomRows.route(.htmlDemo(0, "missing-demo")), .synthetic)
        XCTAssertNil(ChatListLoomRows.synthesized(.htmlDemo(0, "missing-demo")))
        let demo = ChatListLoomBench.sampleArchive(items, mix: "htmlDemo")
        XCTAssertEqual(demo == nil, ChatListLoomBench.htmlDemoIds.isEmpty)
        if let demo {
            XCTAssertEqual(ChatListLoomRows.synthesized(demo)?.synthetic, ChatListLoomRows.Synthetic(title: nil, pinned: false, card: false))
        }
    }

    func testFocusEmptyFolderUpdatesLoomTextAndRespectsHiddenContent() throws {
        let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil)
        let folder = ChatListFilter.filter(id: 1, title: ChatFolderTitle(text: "Work", entities: [], enableAnimations: false), emoticon: nil, data: data)
        let ordinary = UIChatListEntry.empty(folder, .plain, .dual, nil, hideContent: false, hiddenByFocus: false)
        let focused = UIChatListEntry.empty(folder, .plain, .dual, nil, hideContent: false, hiddenByFocus: true)
        XCTAssertNotEqual(ordinary, focused)
        let ordinaryState = try XCTUnwrap(ChatListChromeLoomLibrary.stateRecord(entry: ordinary))
        let focusState = try XCTUnwrap(ChatListChromeLoomLibrary.stateRecord(entry: focused))
        XCTAssertEqual(ordinaryState["hiddenByFocus"], .bool(false))
        XCTAssertEqual(ChatListChromeLoomLibrary.emptyText(filter: folder, mode: .plain), chatListEmptyFolderText())
        XCTAssertEqual(focusState["hiddenByFocus"], .bool(true))
        XCTAssertEqual(ChatListChromeLoomLibrary.emptyText(filter: folder, mode: .plain, hiddenByFocus: true), chatListFocusEmptyText())
        XCTAssertEqual(focusState["spokenText"], .string(chatListFocusEmptyText()))
        XCTAssertEqual(focusState["hideContent"], .bool(false))
        XCTAssertEqual(focusState["compactLayout"], .bool(false))
        for entry in [
            UIChatListEntry.empty(folder, .plain, .dual, nil, hideContent: true, hiddenByFocus: true),
            UIChatListEntry.empty(folder, .plain, .minimisize, nil, hideContent: false, hiddenByFocus: true)
        ] {
            let state = try XCTUnwrap(ChatListChromeLoomLibrary.stateRecord(entry: entry))
            XCTAssertTrue(state["hideContent"] == .bool(true) || state["compactLayout"] == .bool(true))
            XCTAssertEqual(state["spokenText"], .string(""))
        }
    }

    func testAIRowsBecomeChatsWithTheLegacyItemsTitlePinAndCounters() throws {
        let peer = EnginePeer(ChatListLoomBench.sampleUsers(1)[0])
        let assistant = try XCTUnwrap(ChatListLoomRows.synthesized(.aiAssistant(ChatListAIAssistantItem(peer: peer, preview: "Ask me anything", timestamp: 1_700_000_000, isOnline: true, unread: 2))))
        XCTAssertEqual(assistant.synthetic, ChatListLoomRows.Synthetic(title: nil, pinned: true, card: true))
        guard case let .chat(item, activities, addition, filter, status, forum, appearMode, hidden, folders, categories, preview, reply) = assistant.entry else { return XCTFail() }
        XCTAssertEqual(item.renderedPeer.peerId, peer.id)
        XCTAssertEqual(item.messages.first?._asMessage().text, "Ask me anything")
        XCTAssertEqual(item.messages.first?.timestamp, 1_700_000_000)
        XCTAssertEqual(item.readCounters?.count, 2)
        XCTAssertNil(item.threadData)
        XCTAssertTrue(item.isContact)
        XCTAssertNil(item.presence)
        XCTAssertNil(item.storyStats)
        XCTAssertTrue(activities.isEmpty)
        XCTAssertNil(addition)
        XCTAssertEqual(filter, .allChats)
        XCTAssertNil(status)
        XCTAssertNil(forum)
        XCTAssertEqual(appearMode, .normal)
        XCTAssertFalse(hidden)
        XCTAssertNil(folders)
        XCTAssertTrue(categories.isEmpty)
        XCTAssertFalse(preview)
        XCTAssertFalse(reply)
        XCTAssertNil(assistant.entry.index.pinningIndex)

        let silent = try XCTUnwrap(ChatListLoomRows.synthesized(.aiAssistant(ChatListAIAssistantItem(peer: peer, preview: "", timestamp: 1, isOnline: false))))
        guard case let .chat(silentItem, _, _, _, _, _, _, _, _, _, _, _) = silent.entry else { return XCTFail() }
        XCTAssertTrue(silentItem.messages.isEmpty)
        XCTAssertNil(silentItem.readCounters)

        let pinnedChat = ChatListAIChatItem(id: 7, peer: peer, title: "Trip planning", preview: "Draft itinerary", timestamp: 1_700_000_100, unread: 3, pinned: 1)
        let aiChat = try XCTUnwrap(ChatListLoomRows.synthesized(.aiChat(pinnedChat, appearMode: .short, hideContent: true)))
        XCTAssertEqual(aiChat.synthetic, ChatListLoomRows.Synthetic(title: "Trip planning", pinned: true, card: false))
        guard case let .chat(chatItem, _, _, _, _, _, chatAppear, chatHidden, _, _, _, _) = aiChat.entry else { return XCTFail() }
        XCTAssertEqual(chatAppear, .short)
        XCTAssertTrue(chatHidden)
        XCTAssertEqual(chatItem.readCounters?.count, 3)
        XCTAssertEqual(chatItem.messages.first?._asMessage().text, "Draft itinerary")
        let unpinned = ChatListAIChatItem(id: 8, peer: peer, title: "Notes", preview: "", timestamp: 1, unread: 0)
        XCTAssertEqual(ChatListLoomRows.synthesized(.aiChat(unpinned, appearMode: .normal, hideContent: false))?.synthetic.pinned, false)

        let shown = Message(stableId: 9, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: 9), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 42, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer._asPeer(), text: "Shown by the legacy item", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let reused = try XCTUnwrap(ChatListLoomRows.synthesized(.aiChat(pinnedChat, appearMode: .normal, hideContent: false), messages: [shown]))
        guard case let .chat(reusedItem, _, _, _, _, _, _, _, _, _, _, _) = reused.entry else { return XCTFail() }
        XCTAssertEqual(reusedItem.messages.first?.timestamp, 42)
    }

    func testSyntheticRowsTakeTheTitleAndDropSwipesMoveAndTags() {
        let record: Value = .record(["title": .string("Assistant"), "badge": .string("3"), "label": .string("Assistant, 3"), "pinned": .bool(false), "canMove": .bool(true), "tags": .list([.record(["text": .string("WORK")])]), "swipeLeading": .list([.record(["id": .string("read")])]), "swipeTrailing": .list([.record(["id": .string("pin")])])])
        guard case let .record(chat) = ChatListLoomRows.applySynthetic(record, .init(title: "Trip planning", pinned: true, card: false)) else { return XCTFail() }
        XCTAssertEqual(chat["title"], .string("Trip planning"))
        XCTAssertEqual(chat["badge"], .string("3"))
        XCTAssertNil(chat["label"])
        XCTAssertEqual(chat["pinned"], .bool(true))
        XCTAssertEqual(chat["card"], .bool(false))
        XCTAssertEqual(chat["canMove"], .bool(false))
        XCTAssertEqual(chat["tags"], .list([]))
        XCTAssertEqual(chat["swipeLeading"], .list([]))
        XCTAssertEqual(chat["swipeTrailing"], .list([]))
        guard case let .record(card) = ChatListLoomRows.applySynthetic(record, .init(title: nil, pinned: true, card: true)) else { return XCTFail() }
        XCTAssertEqual(card["title"], .string("Assistant"))
        XCTAssertEqual(card["label"], .string("Assistant, 3"))
        XCTAssertEqual(card["card"], .bool(true))
        XCTAssertNil(card["cardFill"])
        XCTAssertNil(card["cardStroke"])
    }

    func testDateCacheMatchesDateUtilsAndSpansProduceParsedValues() {
        let nowDate = Date()
        let dayStart = Calendar.current.startOfDay(for: nowDate).timeIntervalSince1970
        let dates = ChatListLoomRows.DateCache()
        dates.prepare(now: nowDate, dayStart: dayStart)
        let nowTs = Int32(nowDate.timeIntervalSince1970)
        for hoursAgo in stride(from: 0, through: 24 * 400, by: 5) {
            let ts = nowTs - Int32(hoursAgo * 3600)
            XCTAssertEqual(dates.format(ts), DateUtils.string(forMessageListDate: ts))
        }
        let attr = NSMutableAttributedString(string: "Hello ", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.gray])
        attr.append(NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.red]))
        let value = ChatListLoomRows.spans(attr, base: .gray)
        guard case let .spans(parsed) = value else { return XCTFail("expected parsed spans") }
        XCTAssertEqual(parsed.rich.string, "Hello bold")
        XCTAssertEqual(parsed.count, 2)
        XCTAssertNil(parsed.rich.runs[0].color)
        XCTAssertEqual(parsed.rich.runs[1].weight, "bold")
        XCTAssertNotNil(parsed.rich.runs[1].color)
    }
}

