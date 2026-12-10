#if DEBUG || LOOM_BENCH
import Cocoa
import FoundationUtils
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
import InAppSettings
import TelegramUtils
import ChatHistoryModel

public final class ChatListLoomBench {
    public let controller: ViewController
    private let body: ChatListLoomBody
    private let context: any AccountContextProtocol
    private let width: CGFloat

    private var mix: String
    private let leadingEntry: UIChatListEntry?

    public init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, items: [EngineChatList.Item], width: CGFloat, mix: String = "", leadingEntry: UIChatListEntry? = nil) {
        let saved = mix == "saved"
        guard let body = ChatListLoomBody(context: context, savedMessages: saved, environment: environment) else { return nil }
        body.makeItem = { entry in ChatListLoomBench.legacyItem(entry.entry, size: NSMakeSize(width, 70), context: context, savedMessages: saved) }
        self.body = body
        self.context = context
        self.width = width
        self.mix = mix
        self.leadingEntry = leadingEntry
        self.controller = body.screen
        body.screen.view.wantsLayer = true
        body.screen.view.layer?.backgroundColor = theme.colors.background.cgColor
        update(items)
    }

    public func update(_ items: [EngineChatList.Item]) {
        let context = self.context
        let width = self.width
        let preparation = body.preparation
        let entries = ChatListLoomBench.entries(items, mix: mix, leadingEntry: leadingEntry)
        let saved = mix == "saved"
        let done = DispatchSemaphore(value: 0)
        prepareQueue.async {
            preparation.prepare(entries, width: width, makeItem: { entry in
                ChatListLoomBench.legacyItem(entry.entry, size: NSMakeSize(width, 70), context: context, savedMessages: saved)
            })
            done.signal()
        }
        done.wait()
        body.flush()
    }

    public func update(_ items: [EngineChatList.Item], mix: String) {
        self.mix = mix
        update(items)
    }

    public func scroll(by dy: CGFloat) {
        body.scroll(by: dy)
    }

    public var onLoadMore: ((_ top: Bool) -> Void)? {
        didSet {
            let handler = onLoadMore
            body.onLoadMore = handler.map { h in { direction in if direction != .none { h(direction == .top) } } }
        }
    }

    public var loadBlockedUntil: (() -> CFTimeInterval?)? {
        didSet { body.loadBlockedUntil = loadBlockedUntil }
    }

    #if LOOM_BENCH
    public static func startupFailure(context: any AccountContextProtocol, environment: LoomUIEnvironment, in container: NSView, chatCount: Int) -> String? {
        let size = container.bounds.size
        guard let body = ChatListLoomBody(context: context, environment: environment) else { return "chat list host missing" }
        let makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow = { entry in
            legacyItem(entry.entry, size: NSSize(width: size.width, height: 70), context: context)
        }
        body.makeItem = makeItem
        body.view.frame = container.bounds
        container.addSubview(body.view)
        defer { body.view.removeFromSuperview() }
        guard let view = body.screen.loomView, let scroll = view.firstScroll() else { return "chat list view missing" }
        let headerHeight: CGFloat = 130
        body.setSpace(height: headerHeight)
        view.updateNow()

        func publish(_ entries: [UIChatListEntry]) -> [String] {
            let preparation = body.preparation
            let wrapped = entries.sorted().reversed().map { AppearanceWrapperEntry(entry: $0, appearance: appAppearance) }
            let done = DispatchSemaphore(value: 0)
            prepareQueue.async {
                preparation.prepare(wrapped, width: size.width, makeItem: makeItem)
                done.signal()
            }
            done.wait()
            body.flush()
            return wrapped.map { ChatListLoomRows.key($0.entry.stableId) }
        }

        let peers = sampleUsers(chatCount)
        let first = sampleItems(peers, base: 1_790_000_000, mix: "tags", me: context.peerId)
        let next = sampleItems(peers, base: 1_790_000_000, moved: 8, mix: "tags", me: context.peerId)
        guard let archive = sampleArchive(first, mix: "archive") else { return "Archive fixture missing" }
        func entries(_ items: [EngineChatList.Item]) -> [UIChatListEntry] {
            [.space, archive] + items.enumerated().map { sampleEntry($0.element, index: $0.offset, mix: "tags") }
        }

        func hasVisibleLayer(_ row: Element) -> Bool {
            if let layer = row.renderObject as? CALayer, layer.superlayer != nil, !layer.isHidden, layer.opacity > 0 { return true }
            return row.children.contains(where: hasVisibleLayer)
        }

        _ = publish([.space, archive, .loading(.allChats)])
        view.updateNow()
        for (index, batch) in [entries(first), entries(next)].enumerated() {
            let expected = publish(batch)
            if index > 0 { view.updateNow() }
            guard body.order == expected, scroll.scrollOffset.y == 0 else { return "snapshot \(index + 1) order or scroll offset is wrong" }
            for (rowIndex, key) in expected.dropFirst().prefix(6).enumerated() {
                guard let row = view.element(id: key), view.rect(of: row).minY == headerHeight + CGFloat(rowIndex) * 70, hasVisibleLayer(row) else {
                    return "snapshot \(index + 1) row \(rowIndex) missing or misplaced"
                }
            }
        }

        let topKeys = Array(body.order.dropFirst().prefix(6))
        for height in [headerHeight + 15, headerHeight + 75, headerHeight + 32, headerHeight] {
            body.setSpace(height: height)
            guard scroll.scrollOffset.y == 0, view.element(id: "space")?.frame.height == height else {
                return "story reveal did not immediately update the header space to \(height)"
            }
            for (index, key) in topKeys.enumerated() {
                guard let row = view.element(id: key), abs(view.rect(of: row).minY - height - CGFloat(index) * 70) < 0.5 else {
                    return "story reveal left row \(index) behind the header at \(height)"
                }
            }
        }

        let bottomInset: CGFloat = 48
        body.setBottomInset(bottomInset)
        guard scroll.contentInsetBottom == bottomInset else {
            return "chat list scroll content was not inset above the bottom controls"
        }
        return nil
    }

    public static func backgroundTeardownFailure(context: any AccountContextProtocol, environment: LoomUIEnvironment, peers: [Peer], size: CGSize) -> String? {
        let items = sampleItems(peers, base: 1_790_000_000, me: context.peerId)
        guard let list = ChatListLoomBench(context: context, environment: environment, items: items, width: size.width, mix: "archive") else {
            return "chat list host missing"
        }
        let archiveKey = ChatListLoomRows.key(.groupId(.archive))
        var archive: ChatListLoomBody?
        list.body.onOpen = { key in
            if key == archiveKey {
                archive = ChatListLoomBody(context: context, groupId: .archive, environment: environment)
            }
        }
        list.body.view.frame = CGRect(origin: .zero, size: size)
        guard let listView = list.body.screen.loomView else { return "chat list view missing" }
        listView.updateNow()
        guard let archiveRow = listView.element(id: archiveKey), let open = archiveRow.style.onTap else {
            return "Archive action missing"
        }
        listView.runtime.perform(action: open, on: archiveRow)
        list.body.onOpen = nil
        guard let preparation = archive?.preparation else { return "Archive host did not open" }

        archive?.view.frame = CGRect(origin: .zero, size: size)
        let releasedOnMain = Atomic<Bool?>(value: nil)
        archive?.screen.onDeinit = { _ = releasedOnMain.swap(Thread.isMainThread) }
        weak var releasedBody = archive
        weak var releasedScreen = archive?.screen

        let selectedFolder = ValuePromise(false, ignoreRepeated: true)
        let updates = ValuePipe<[AppearanceWrapperEntry<UIChatListEntry>]>()
        let prepared = DispatchSemaphore(value: 0)
        let finishDelivery = DispatchSemaphore(value: 0)
        let released = DispatchSemaphore(value: 0)
        let backgroundOwner = Atomic<ChatListLoomBody?>(value: nil)
        let delivery = combineLatest(queue: prepareQueue, selectedFolder.get(), updates.signal()) |> mapToQueue { [weak preparation] folder, entries -> Signal<Void, NoError> in
            preparation?.prepare(folder ? Array(entries.prefix(3)) : entries, width: size.width, makeItem: { entry in
                legacyItem(entry.entry, size: NSMakeSize(size.width, 70), context: context)
            })
            prepared.signal()
            if folder, finishDelivery.wait(timeout: .now() + 5) == .success {
                autoreleasepool { _ = backgroundOwner.swap(nil) }
                released.signal()
            }
            return .complete()
        }
        let disposable = delivery.start()
        defer {
            finishDelivery.signal()
            disposable.dispose()
        }
        updates.putNext(entries(items))
        guard prepared.wait(timeout: .now() + 5) == .success else { return "Archive rows did not prepare" }
        archive?.flush()
        selectedFolder.set(true)
        guard prepared.wait(timeout: .now() + 5) == .success else { return "folder rows did not prepare" }
        archive?.flush()
        guard archive?.order.count == 3 else { return "folder rows did not apply" }
        guard let search = ChatListSearchBench(context: context, environment: environment, size: size) else {
            return "search host did not open"
        }

        _ = backgroundOwner.swap(archive)
        archive = nil
        finishDelivery.signal()
        guard released.wait(timeout: .now() + 5) == .success, releasedBody == nil else {
            return "background delivery retained the Archive body"
        }
        search.update(peers, messages: [], query: "chat")
        let deadline = Date().addingTimeInterval(2)
        while releasedOnMain.with({ $0 }) == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        guard releasedScreen == nil, releasedOnMain.with({ $0 }) == true else {
            return "Archive screen did not deallocate on main"
        }
        return nil
    }
    #endif

    public static func legacyItem(_ item: EngineChatList.Item, size: NSSize, context: any AccountContextProtocol) -> ChatListRow {
        legacyItem(.chat(item, [], nil, filter: .allChats, generalStatus: nil, selectedForum: nil, appearMode: .normal, hideContent: false, folders: nil, communityCategories: [:], canPreviewChat: false, assistantReply: false), size: size, context: context)
    }

    static func entries(_ items: [EngineChatList.Item], mix: String = "", leadingEntry: UIChatListEntry? = nil) -> [AppearanceWrapperEntry<UIChatListEntry>] {
        var result = items.enumerated().map { i, item in
            AppearanceWrapperEntry(entry: sampleEntry(item, index: i, mix: mix), appearance: appAppearance)
        }
        if let leadingEntry = leadingEntry ?? sampleArchive(items, mix: mix) {
            result.insert(AppearanceWrapperEntry(entry: leadingEntry, appearance: appAppearance), at: 0)
        }
        return result
    }

    static var htmlDemoIds: [String] { ChatHTMLDemoHooks.shared.chatIds() }

    public static func sampleArchive(_ items: [EngineChatList.Item], mix: String) -> UIChatListEntry? {
        if mix == "banner" { return .grace(true) }
        if mix == "bannerBirthday" || mix == "bannerBirthdays" {
            let peers = items.prefix(mix == "bannerBirthday" ? 1 : 3).compactMap { $0.renderedPeer.chatMainPeer }
            return .birthdays(peers.map { UIChatListBirthday(birthday: TelegramBirthday(day: 22, month: 11, year: nil), peer: $0) })
        }
        if mix == "bannerAddBirthday" { return .birthdays([]) }
        if mix == "bannerSession" { return .suspicious(NewSessionReview(id: 1, device: "Telegram Desktop, MacBook Pro", location: "Amsterdam, Netherlands", timestamp: 0)) }
        if mix == "bannerDeprecated" { return .systemDeprecated(.allChats) }
        if mix == "bannerIcon" { return .custom(SampleTextAction()) }
        if mix == "aiAssistant", let peer = items.first?.renderedPeer.chatMainPeer {
            return .aiAssistant(ChatListAIAssistantItem(peer: peer, preview: "Ask me anything about your chats", timestamp: items.first?.messages.first?.timestamp ?? 0, isOnline: true, unread: 2))
        }
        if mix == "aiChat", let peer = items.first?.renderedPeer.chatMainPeer {
            return .aiChat(ChatListAIChatItem(id: 1, peer: peer, title: "Trip planning", preview: "Here is a draft itinerary for the weekend", timestamp: items.first?.messages.first?.timestamp ?? 0, unread: 0, pinned: 1), appearMode: .normal, hideContent: false)
        }
        if mix == "htmlDemo", let id = htmlDemoIds.first { return .htmlDemo(0, id) }
        guard mix.hasPrefix("archive") else { return nil }
        let peers = items.prefix(4).enumerated().map { i, item in EngineChatList.GroupItem.Item(peer: item.renderedPeer, isUnread: i % 2 == 0) }
        let status: ItemHideStatus = mix == "archiveAutohidden" ? .hidden(true) : (mix == "archiveVisible" ? .hidden(false) : .normal)
        var stories: EngineStorySubscriptions?
        if mix == "archiveStories" {
            stories = EngineStorySubscriptions(accountItem: nil, items: items.prefix(3).enumerated().compactMap { i, item in
                item.renderedPeer.chatMainPeer.map { EngineStorySubscriptions.Item(peer: $0, hasUnseen: i == 0, hasUnseenCloseFriends: false, hasLiveItems: false, hasPending: false, storyCount: 2, unseenCount: i == 0 ? 1 : 0, lastTimestamp: 0) }
            }, hasMoreToken: nil)
        }
        let group = EngineChatList.GroupItem(id: .archive, topMessage: items.first?.messages.first, items: peers, unreadCount: 3)
        return .group(0, group, false, status, .normal, mix == "archiveHidden", stories)
    }

    public static func sampleEntry(_ item: EngineChatList.Item, index: Int, mix: String) -> UIChatListEntry {
        var addition: UIChatAdditionalItem?
        if mix == "ads", index < 2 {
            let content: EngineChatList.AdditionalItem.PromoInfo.Content = index == 0 ? .psa(type: "psa", message: nil) : .proxy
            addition = UIChatAdditionalItem(item: EngineChatList.AdditionalItem(item: item, promoInfo: .init(content: content)), index: index)
        }
        let openForum = mix == "hiddenOpen" && index == 4 ? item.renderedPeer.peerId : nil
        return .chat(item, [], addition, filter: .allChats, generalStatus: nil, selectedForum: openForum, appearMode: mix == "topicsShort" || mix == "shortChats" ? .short : .normal, hideContent: mix.hasPrefix("hidden") || mix == "archiveHidden", folders: mix == "tags" ? sampleFolders : nil, communityCategories: [:], canPreviewChat: false, assistantReply: mix == "marks" && index % 6 == 4)
    }

    public static func legacyItem(_ entry: UIChatListEntry, size: NSSize, context: any AccountContextProtocol, savedMessages: Bool = false) -> ChatListRow {
        if case let .grace(canClose) = entry {
            return ChatListGraceRowItem(size, stableId: entry.stableId, context: context, canClose: canClose)
        }
        switch entry {
        case let .birthdays(birthdays) where birthdays.isEmpty:
            return ChatListAddBirthdayItem(size, stableId: entry.stableId, context: context)
        case let .birthdays(birthdays):
            return ChatListBirthdayItem(size, stableId: entry.stableId, birthdays: birthdays, context: context)
        case let .suspicious(session):
            return SuspiciousAuthRowItem(size, stableId: entry.stableId, context: context, session: session, accept: { _ in }, revoke: { _ in })
        case .systemDeprecated:
            return ChatListSystemDeprecatedItem(size, stableId: entry.stableId, hideAction: {})
        #if DEBUG
        case let .sharedFolderUpdated(updates):
            return ChatListFolderUpdatedRowItem(size, stableId: entry.stableId, updates: updates, action: {}, hide: {})
        #endif
        case let .custom(action):
            return ChatListTextActionRowItem(size, stableId: entry.stableId, context: context, title: action.text, info: action.info, icon: action.icon, canDismiss: action.canDismiss, action: action.action, dismiss: action.dismiss)
        case let .aiAssistant(item):
            return AIAssistantChatListRowItem(size, context: context, stableId: entry.stableId, item: item)
        case let .aiChat(item, appearMode, hideContent):
            return AIChatListRowItem(size, context: context, stableId: entry.stableId, item: item, appearMode: appearMode, hideContent: hideContent)
        case let .htmlDemo(_, id):
            if let chat = ChatHTMLDemoHooks.shared.chatPreview(id) { return HTMLDemoChatListRowItem(size, context: context, stableId: entry.stableId, chat: chat) }
        default:
            break
        }
        if case let .group(_, group, _, hideStatus, appearMode, hideContent, storyState) = entry {
            return ChatListRowItem(size, context: context, stableId: entry.stableId, pinnedType: .none, groupId: group.id, groupItems: group.items, messages: group.topMessage.map { [$0._asMessage()] } ?? [], unreadCount: group.unreadCount, hideStatus: hideStatus, appearMode: appearMode, hideContent: hideContent, storyState: storyState)
        }
        guard case let .chat(item, activities, _, filter, hideStatus, selectedForum, appearMode, hideContent, filterData, communityCategories, previewChat, assistantReply) = entry else {
            return ChatListBenchPlaceholderItem(size, stableId: entry.stableId)
        }
        guard case let .chat(_, _, addition, _, _, _, _, _, _, _, _, _) = entry else {
            return ChatListBenchPlaceholderItem(size, stableId: entry.stableId)
        }
        let pinnedType: ChatListPinnedType = addition.map { .ad($0.item) } ?? (entry.index.pinningIndex == nil ? .none : .some)
        let mode: ChatListRowItem.Mode
        if savedMessages {
            mode = .savedMessages(item.renderedPeer.peerId.toInt64())
        } else if let data = item.threadData, case let .forum(threadId) = item.id {
            mode = .topic(threadId, data)
        } else {
            mode = .chat
        }
        return ChatListRowItem(size, context: context, stableId: entry.stableId, mode: mode, messages: item.messages.map { $0._asMessage() }, index: entry.index, readState: item.readCounters, draft: item.draft, pinnedType: pinnedType, renderedPeer: item.renderedPeer, forumTopicData: item.forumTopicData, forumTopicItems: item.topForumTopicItems, activities: activities, associatedGroupId: .root, isMuted: item.isMuted, hasFailed: item.hasFailed, hasUnreadMentions: item.hasUnseenMentions, hasUnreadReactions: item.hasUnseenReactions, hasUnreadVotes: item.hasUnseenPollVotes, hasAssistantReply: assistantReply, filter: filter, hideStatus: hideStatus, appearMode: appearMode, hideContent: hideContent, selectedForum: selectedForum, autoremoveTimeout: item.autoremoveTimeout, story: item.storyStats, isContact: item.isContact, displayAsTopics: item.displayAsTopicList, folders: filterData, communityCategories: communityCategories, canPreviewChat: previewChat)
    }

    public static let sampleNames = ["Alice", "Bob", "Carol", "Dmitry", "Eve", "Frank", "Grace", "Heidi", "Ivan", "Judy"]
    public static let sampleTexts = ["See you tomorrow at the station", "A much longer message that certainly needs two lines of preview text in the chat list row to show it", "Short", "Did you see the photos from the trip?", "The quarterly report is attached, please review the numbers before Friday"]

    public static func sampleUsers(_ count: Int) -> [Peer] {
        (0 ..< count).map { i in
            TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_772_000 + Int64(i))), accessHash: nil, firstName: sampleNames[i % sampleNames.count], lastName: "Lab \(i)", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: i % 11 == 0 ? [.isVerified] : [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        }
    }

    public static func sampleItems(_ users: [Peer], base: Int32, moved: Int? = nil, mix: String = "", me: PeerId? = nil) -> [EngineChatList.Item] {
        if ["topics", "topicsShort", "hiddenTopics", "monoTopics"].contains(mix) {
            return sampleTopicItems(users, base: base, moved: moved, mono: mix == "monoTopics")
        }
        let forums = mix == "forum" || mix == "peerChips" || mix.hasPrefix("hidden")
        var items: [EngineChatList.Item] = []
        items.reserveCapacity(users.count)
        for (i, user) in users.enumerated() {
            let mono: (Peer, Peer)? = mix == "mono" && i % 3 == 1 ? sampleMonoforum(user, index: i) : nil
            let community: (Peer, Peer)? = mix == "community" && i % 3 == 1 ? sampleCommunity(user, index: i) : nil
            let special: Peer?
            if forums && i % 3 == 1 {
                special = sampleForum(user, index: i)
            } else if let commPeer = community?.0 {
                special = commPeer
            } else if (mix == "community" || forums) && i % 3 == 2 {
                special = sampleGroup(user, index: i)
            } else {
                special = nil
            }
            let saved: Peer?
            if mix == "saved" && i < 2 {
                saved = sampleSavedPeer(i == 0 ? me : nil, user: user)
            } else if mix == "anonSaved" && i == 1 {
                saved = sampleSavedPeer(nil, user: user)
            } else {
                saved = nil
            }
            let peer: Peer
            if let saved {
                peer = saved
            } else if let special {
                peer = special
            } else if let monoPeer = mono?.0 {
                peer = monoPeer
            } else if mix == "miniapp" && i % 3 == 1 {
                peer = sampleBot(user)
            } else if mix == "marks" {
                peer = sampleMarkPeer(user, index: i)
            } else if mix == "emoji" {
                peer = sampleEmojiPeer(user, index: i)
            } else {
                peer = user
            }
            let isMoved = moved == i
            let timestamp: Int32 = isMoved ? base - 5 : base - Int32(i) * 3_600
            let incoming = i % 4 != 1 || special != nil
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[peer.id] = peer
            let author: Peer = peer is TelegramUser ? peer : user
            peers[author.id] = author
            if let child = community?.1 { peers[child.id] = child }
            let id = MessageId(peerId: community?.1.id ?? peer.id, namespace: Namespaces.Message.Cloud, id: 1000 + Int32(i))
            let messageText: String
            let messageAttributes: [MessageAttribute]
            if isMoved {
                messageText = "A new message arrived just now"
                messageAttributes = []
            } else if mix == "emoji" {
                let sample = sampleEmojiText(i)
                messageText = sample.text
                messageAttributes = sample.attributes
            } else {
                messageText = sampleTexts[i % sampleTexts.count]
                messageAttributes = []
            }
            let messageFlags: MessageFlags = incoming ? [.Incoming] : []
            let message = Message(stableId: UInt32(1000 + i), stableVersion: isMoved ? 1 : 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: messageFlags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? author : nil, text: messageText, attributes: messageAttributes, media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let unread: Int32 = isMoved ? 7 : (i % 3 == 0 ? Int32(i % 9 + 1) : 0)
            let outgoingRead: Int32 = i % 8 == 1 ? 0 : 2000
            let readState = CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: unread > 0 ? 0 : 2000, maxOutgoingReadId: outgoingRead, maxKnownId: 2000, count: unread, markedUnread: false))])
            let muted = i % 5 == 2
            let pinned: UInt16? = i < 3 ? UInt16(3 - i) : nil
            let index = ChatListIndex(pinningIndex: pinned, messageIndex: MessageIndex(message))
            let renderedPeer: EngineRenderedPeer
            if mix == "noPeer" && i == 1 {
                renderedPeer = EngineRenderedPeer(peerId: peer.id, peers: [:], associatedMedia: [:])
            } else if let mono {
                renderedPeer = EngineRenderedPeer(peerId: mono.0.id, peers: [mono.0.id: EnginePeer(mono.0), mono.1.id: EnginePeer(mono.1)], associatedMedia: [:])
            } else {
                renderedPeer = EngineRenderedPeer(peer: EnginePeer(peer))
            }
            let presence: EnginePeer.Presence? = mix == "online" && i % 2 == 0 ? EnginePeer.Presence(status: .present(until: Int32.max), lastActivity: 0) : nil
            let forumTopicData: EngineChatList.ForumTopicData? = forums && i % 6 == 4 ? sampleTopics(i, peerId: peer.id).first : nil
            let topForumTopicItems: [EngineChatList.ForumTopicData] = forums && i % 6 == 1 ? sampleTopics(i, peerId: peer.id, threadPeers: mix == "peerChips" ? users : []) : []
            let autoremoveTimeout: Int32?
            if mix == "marks" && (i % 6 == 0 || i % 12 == 3) {
                autoremoveTimeout = i % 12 == 0 ? 86_400 : 604_800
            } else {
                autoremoveTimeout = nil
            }
            let item = EngineChatList.Item(id: .chatList(peer.id), index: .chatList(index), messages: [EngineMessage(message)], readCounters: EnginePeerReadCounters(state: readState, isMuted: muted), isMuted: muted, draft: nil, threadData: nil, renderedPeer: renderedPeer, presence: presence, hasUnseenMentions: i % 13 == 6, hasUnseenReactions: i % 17 == 8, hasUnseenPollVotes: mix == "marks" && i % 6 == 2, forumTopicData: forumTopicData, topForumTopicItems: topForumTopicItems, hasFailed: false, isContact: true, autoremoveTimeout: autoremoveTimeout, storyStats: sampleStories(i, mix: mix), displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
            items.append(item)
        }
        return items.sorted { $0.index > $1.index }
    }

    public static let sampleTopicNames = ["General", "Design review", "Releases", "Random", "Support", "Announcements", "Weekend plans", "Bugs and crashes", "Music", "Off-topic"]

    public static func sampleTopicItems(_ users: [Peer], base: Int32, moved: Int? = nil, mono: Bool = false) -> [EngineChatList.Item] {
        guard let first = users.first else { return [] }
        let forum: Peer = mono ? sampleMonoforum(first, index: 0).0 : TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_781_000)), accessHash: nil, title: first.compactDisplayTitle + " Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum, .isCreator], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let colors: [Int32] = [0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98, 0xFF93B2, 0xFB6F5F]
        var items: [EngineChatList.Item] = []
        items.reserveCapacity(users.count)
        for (i, user) in users.enumerated() {
            let threadId: Int64 = i == 0 ? 1 : 100 + Int64(i)
            let isMoved = moved == i
            let timestamp: Int32 = isMoved ? base - 5 : base - Int32(i) * 3_600
            let incoming = i % 4 != 1
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[forum.id] = forum
            peers[user.id] = user
            let messageFlags: MessageFlags = incoming ? [.Incoming] : []
            let messageText: String = isMoved ? "A new message arrived just now" : sampleTexts[i % sampleTexts.count]
            let message = Message(stableId: UInt32(5000 + i), stableVersion: isMoved ? 1 : 0, id: MessageId(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 1000 + Int32(i)), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: threadId, timestamp: timestamp, flags: messageFlags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? user : nil, text: messageText, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let unread: Int32 = isMoved ? 7 : (i % 3 == 0 ? Int32(i % 9 + 1) : 0)
            let muted = i % 5 == 2
            let title: String = i < sampleTopicNames.count ? sampleTopicNames[i] : "\(sampleTopicNames[i % sampleTopicNames.count]) \(i)"
            let maxIncomingReadId: Int32 = unread > 0 ? 0 : 2000
            let maxOutgoingReadId: Int32 = i % 8 == 1 ? 0 : 2000
            let data = MessageHistoryThreadData(creationDate: base - 86_400, isOwnedByMe: i % 2 == 0, author: user.id, info: .init(title: title, icon: nil, iconColor: colors[i % colors.count]), incomingUnreadCount: unread, isMarkedUnread: false, maxIncomingReadId: maxIncomingReadId, maxKnownMessageId: 2000, maxOutgoingReadId: maxOutgoingReadId, isClosed: i % 5 == 3, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
            let readState = CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: maxIncomingReadId, maxOutgoingReadId: maxOutgoingReadId, maxKnownId: 2000, count: unread, markedUnread: false))])
            let pinned: UInt16? = i < 2 ? UInt16(2 - i) : nil
            let itemIndex: EngineChatList.Item.Index = .forum(pinnedIndex: pinned.map { .index(Int($0)) } ?? .none, timestamp: timestamp, threadId: threadId, namespace: Namespaces.Message.Cloud, id: message.id.id)
            let item = EngineChatList.Item(id: .forum(threadId), index: itemIndex, messages: [EngineMessage(message)], readCounters: EnginePeerReadCounters(state: readState, isMuted: muted), isMuted: muted, draft: nil, threadData: data, renderedPeer: EngineRenderedPeer(peer: EnginePeer(forum)), presence: nil, hasUnseenMentions: i % 13 == 6, hasUnseenReactions: i % 17 == 8, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
            items.append(item)
        }
        return items.sorted { $0.index > $1.index }
    }

    static let sampleFolders: FilterData = {
        let names = ["Personal", "Work", "Friends and family", "Travel", "Projects"]
        let tabs: [ChatListFilter] = names.enumerated().map { i, name in
            .filter(id: Int32(10 + i), title: .init(text: name, entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: i % 2 == 0 ? [.contacts] : [.contacts, .nonContacts], excludeMuted: i == 3, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: PeerNameColor(rawValue: Int32(i))))
        }
        return FilterData(filter: .allChats, tabs: [.allChats] + tabs, showTags: true)
    }()

    static func sampleMonoforum(_ user: Peer, index i: Int) -> (Peer, Peer) {
        let mainId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_778_000 + Int64(i)))
        let monoId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id)
        let main = TelegramChannel(id: mainId, accessHash: nil, title: user.compactDisplayTitle + " News", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: PeerNameColor(rawValue: Int32(i % 7)), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: monoId)
        let mono = TelegramChannel(id: monoId, accessHash: nil, title: user.compactDisplayTitle + " News", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isMonoforum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: mainId)
        return (mono, main)
    }

    static let sampleTopicTitles = ["General", "Design review", "Releases", "Random"]

    static func sampleTopics(_ i: Int, peerId: PeerId, threadPeers: [Peer] = []) -> [EngineChatList.ForumTopicData] {
        (0 ..< 3).map { k in
            let threadPeer = threadPeers.isEmpty ? nil : threadPeers[(i + k + 1) % threadPeers.count]
            let title = threadPeer?.compactDisplayTitle ?? sampleTopicTitles[(i + k) % sampleTopicTitles.count]
            return EngineChatList.ForumTopicData(id: Int64(k == 0 ? 1 : 10 + k), title: title, iconFileId: nil, iconColor: Int32([0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98][(i + k) % 4]), maxOutgoingReadMessageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 0), isUnread: k == 0 ? i % 12 == 1 : k == 1, threadPeer: threadPeer.map { EnginePeer($0) })
        }
    }

    static func sampleForum(_ user: Peer, index i: Int) -> Peer {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id), accessHash: nil, title: user.compactDisplayTitle + " Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    static func sampleGroup(_ user: Peer, index i: Int) -> Peer {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id), accessHash: nil, title: user.compactDisplayTitle + " Team", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    static func sampleCommunity(_ user: Peer, index i: Int) -> (Peer, Peer) {
        let communityId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id)
        let community = TelegramCommunity(id: communityId, accessHash: nil, title: user.compactDisplayTitle + " Community", photo: [], creationDate: 0, participationStatus: .member, flags: TelegramCommunityFlags(), collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        let childId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_780_000 + Int64(i)))
        let child = TelegramChannel(id: childId, accessHash: nil, title: ["Announcements", "Off-topic", "Support desk"][i % 3], username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: communityId)
        return (community, child)
    }

    public static let sampleEmojiFileIds: [Int64] = (0 ..< 8).map { 7_790_000 + Int64($0) }

    static func sampleEmojiPeer(_ user: Peer, index i: Int) -> Peer {
        guard i % 2 == 0, let user = user as? TelegramUser else { return user }
        let status = PeerEmojiStatus(content: .emoji(fileId: sampleEmojiFileIds[(i / 2) % sampleEmojiFileIds.count]), expirationDate: nil)
        return TelegramUser(id: user.id, accessHash: nil, firstName: user.firstName, lastName: user.lastName, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: user.flags.union(.isPremium), emojiStatus: status, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func sampleEmojiText(_ i: Int) -> (text: String, attributes: [MessageAttribute]) {
        let base = sampleTexts[i % sampleTexts.count]
        guard i % 3 != 2 else { return (base, []) }
        let count = i % 3 == 0 ? 2 : 1
        var text = ""
        var entities: [MessageTextEntity] = []
        for k in 0 ..< count {
            let start = (text as NSString).length
            text += "\u{1F600}"
            entities.append(MessageTextEntity(range: start ..< (text as NSString).length, type: .CustomEmoji(stickerPack: nil, fileId: sampleEmojiFileIds[(i + k * 3) % sampleEmojiFileIds.count])))
            text += " "
        }
        text += base
        return (text, [TextEntitiesMessageAttribute(entities: entities)])
    }

    static func sampleMarkPeer(_ user: Peer, index i: Int) -> Peer {
        guard i % 2 == 1 else { return user }
        let id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: user.id.id)
        let kind = i % 6
        let info: TelegramChannelInfo = kind == 3 ? .broadcast(.init(flags: [])) : .group(.init(flags: []))
        let community = kind == 5 ? PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_779_000)) : nil
        return TelegramChannel(id: id, accessHash: nil, title: user.displayTitle + " Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: kind == 1 ? [.hasActiveVoiceChat] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: kind == 3 ? Int32.max : nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: community)
    }

    static func sampleSavedPeer(_ me: PeerId?, user: Peer) -> Peer {
        let id = me ?? PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(anonymousSavedMessagesId))
        return TelegramUser(id: id, accessHash: nil, firstName: me == nil ? "Author Hidden" : user.compactDisplayTitle, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func sampleBot(_ user: Peer) -> Peer {
        TelegramUser(id: user.id, accessHash: nil, firstName: user.compactDisplayTitle, lastName: "Bot", username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [.hasWebApp], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func sampleStories(_ i: Int, mix: String) -> EngineChatList.StoryStats? {
        if mix == "marks" {
            return i % 12 == 4 ? EngineChatList.StoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false) : nil
        }
        if mix == "live" {
            return i % 3 == 0 ? EngineChatList.StoryStats(totalCount: 2, unseenCount: i % 6 == 0 ? 1 : 0, hasUnseenCloseFriends: false, hasLiveItems: i % 6 == 0) : nil
        }
        guard mix == "stories", i % 3 == 0 else { return nil }
        return EngineChatList.StoryStats(totalCount: i % 9 == 0 ? 3 : 1, unseenCount: i % 6 == 0 ? 1 : 0, hasUnseenCloseFriends: i % 18 == 0, hasLiveItems: false)
    }

    public func highlight(_ item: EngineChatList.Item?) {
        body.highlight(item.map { ChatListLoomRows.key(UIChatListEntry.chat($0, [], nil, filter: .allChats, generalStatus: nil, selectedForum: nil, appearMode: .normal, hideContent: false, folders: nil, communityCategories: [:], canPreviewChat: false, assistantReply: false).stableId) })
    }

    public func select(_ item: EngineChatList.Item?) {
        body.select(item.map { ChatListLoomRows.key(UIChatListEntry.chat($0, [], nil, filter: .allChats, generalStatus: nil, selectedForum: nil, appearMode: .normal, hideContent: false, folders: nil, communityCategories: [:], canPreviewChat: false, assistantReply: false).stableId) })
    }
}

private struct SampleTextAction: UIChatListTextAction {
    var text: NSAttributedString { .initialize(string: "Hidden chats", color: theme.colors.text, font: .medium(.text)) }
    var info: NSAttributedString { .initialize(string: "Add a chat to the hidden list to keep it out of sight.", color: theme.colors.grayText, font: .normal(.text)) }
    func action() {}
    func dismiss() {}
    var canDismiss: Bool { true }
    var icon: CGImage? { theme.icons.chat_filter_archive_avatar }
    func isEqual(_ rhs: any UIChatListTextAction) -> Bool { rhs is SampleTextAction }
}

private final class ChatListBenchPlaceholderItem: ChatListRow {
    override var height: CGFloat { 70 }
}
#endif
