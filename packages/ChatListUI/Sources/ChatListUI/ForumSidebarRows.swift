import ChatHistoryModel
import PlatformServices; import FoundationUtils
import TelegramCore
import TelegramContext
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TelegramMedia

import InputDataUI
import InlineStickerLayer
import LoomCore
import LoomUI

public final class ForumSidebarRows<Context: AccountContextProtocol>: ForumSidebarRowsContent {
    private static var rootKey: String { "root" }

    private struct RowEntry {
        let threadId: Int64
        let item: EngineChatList.Item
        let mode: ChatListRowItem.Mode
    }

    public func control(for slot: String) -> LoomNativeControl? {
        switch slot {
        case "forum:rows", "forum:directory":
            screen?.view.set("directory", .bool(slot == "forum:directory"))
            return screen.map { LoomHostedControl($0.view, opacity: true) }
        case "forum:search": return searchResults().map { LoomHostedControl($0.view, opacity: true) }
        default: return nil
        }
    }

    private let context: Context
    private let onSelect: (Int64?, MessageId?) -> Void
    private var kind: ChatSidebarKind = .forum
    private var bottomInset: CGFloat = 88
    private var screen: LoomEmbeddedScreen?
    private let avatars: any LoomPeerAvatarSource
    private let rowMenu = ChatListRowLoomMenu()
    private let dateCache = ChatListLoomRows.DateCache()
    private var rowsById: [String: RowEntry] = [:]
    private var rootMessages: [EngineMessage] = []
    private var contextMenuRowId: String?
    private let menuDisposable = MetaDisposable()
    private var searchContainer: LoomEmbeddedScreen?
    private var searchController: LoomScreenController?
    private var searchSession: ChatListSearchSession<Context>? { ChatListSearchSession<Context>.binding(searchController) }
    private var searchPeerId: PeerId?
    private let topicIcons = MetaDisposable()
    private let inputActivities = MetaDisposable()
    private var activities: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = [:]
    private var content: (items: [EngineChatList.Item], selectedThreadId: Int64?, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer)?

    public typealias SavedMedia = (counts: Signal<[Int32: Int32], NoError>, open: (Int32) -> Void)
    private let savedMedia: () -> SavedMedia?
    private var openMedia: ((Int32) -> Void)?
    private let totals = MetaDisposable()
    private let appearance = MetaDisposable()

    public init(context: Context, onSelect: @escaping (Int64?, MessageId?) -> Void, savedMedia: @escaping () -> SavedMedia? = { nil }) {
        self.savedMedia = savedMedia
        self.context = context
        self.onSelect = onSelect
        let provider = context as? LoomUIContextProviding
        let rowImages = ChatListLoomRows.RowImages(account: context.account, fallback: provider?.loomImages)
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: rowImages, placeholderFont: ChatListLoomRows.avatarFont)
        avatars.loadsPlaceholdersSynchronously = true
        rowImages.avatars = avatars
        self.avatars = avatars
        rowImages.previewItem = { [weak self] name in self?.previewItem(for: name) }
        let nativeEmoji = ChatListLoomBody.nativeEmoji
        if nativeEmoji {
            avatars.inlineEmoji = { id, size, tint in
                LoomAnimatedEmoji.make(id, size: size, tint: tint, context: context)
            }
        }
        if let environment = provider?.loomUI {
            let smoothText = context.window.backingScaleFactor == 1
            if let screen = LoomEmbeddedScreen(
                .bundled(id: "forum.sidebar.rows", bundle: .module),
                environment: environment,
                account: context,
                frame: .zero,
                state: ["smoothText": .bool(smoothText)],
                images: avatars,
                layers: { [weak avatars] element in
                    let name = element.style.image
                    if name.hasPrefix(ChatListLoomBody.TopicIconLayer.prefix) { return ChatListLoomBody.TopicIconLayer(context: context) }
                    if nativeEmoji, name.hasPrefix(LoomEmojiStatusLayer.prefix) { return LoomEmojiStatusLayer.make(element, avatars: avatars as? any LoomPeerLookup, context: context) }
                    return nil
                },
                prefetchImages: false
            ) {
                self.screen = screen
                ChatListMessageCounters.observe(screen.view, tracker: context.account.viewTracker) { [weak self] key in
                    guard let self, self.kind == .forum else { return nil }
                    return self.rowsById[key]?.item
                }
                screen.view.preferLayerBackedListRendering()
                screen.view.pausesWhenInactive = true
                screen.view.rowHeightHint = { _, row in
                    if case let .record(fields) = row, let height = fields["directoryHeight"]?.asDouble { return CGFloat(height) }
                    return CGFloat(LoomSkinHost.chat?.chatRowHeight ?? 70)
                }
                screen.view.setScrollInsets(top: 0, bottom: bottomInset)
                screen.onEvent = { [weak self] name, args in self?.handleLoomEvent(name, args) }
            }
        }
        appearance.set(appearanceSignal.start(next: { [weak self] _ in
            guard let self, let content = self.content else { return }
            self.update(items: content.items, selectedThreadId: content.selectedThreadId, kind: content.kind, parentPeer: content.parentPeer)
        }))
        inputActivities.set((context.account.allPeerInputActivities() |> mapToSignal { values in
            context.engine.data.get(EngineDataMap(Set(values.values.joined().map(\.0)).map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map { peers -> [PeerActivitySpace: [PeerListState.InputActivities.Activity]] in
                values.mapValues { entries in
                    entries.compactMap { peerId, activity in
                        (peers[peerId] ?? nil).map { PeerListState.InputActivities.Activity($0._asPeer(), activity) }
                    }
                }
            }
        } |> deliverOnMainQueue).start(next: { [weak self] activities in
            guard let self else { return }
            let previous = self.activities
            self.activities = activities
            if let content = self.content {
                let parentId = content.parentPeer.peerId
                guard previous.filter({ $0.key.peerId == parentId }) != activities.filter({ $0.key.peerId == parentId }) else { return }
                self.update(items: content.items, selectedThreadId: content.selectedThreadId, kind: content.kind, parentPeer: content.parentPeer)
            }
        }))
    }

    public func setBackingScale(_ scale: CGFloat) { _ = screen?.handle("setSmoothText", [.bool(scale == 1)]) }

    private func searchResults() -> LoomEmbeddedScreen? {
        if let searchContainer { return searchContainer }
        guard let provider = context as? LoomUIContextProviding else { return nil }
        let container = LoomEmbeddedScreen(.bundled(id: "chatlist.search-tabs", bundle: .module),
                                           environment: provider.loomUI, account: context, frame: screen?.view.bounds ?? .zero,
                                           state: ["sidebar": .bool(true)], media: { [weak self] element, _ in
            guard element.style.image == "chatlist.search.results", let controller = self?.searchController else { return nil }
            return LoomHostedControl(controller.view, opacity: true)
        }, layers: { [context] element in
            guard element.style.image.hasPrefix(ChatListLoomBody.TopicIconLayer.prefix) else { return nil }
            return ChatListLoomBody.TopicIconLayer(context: context, isSidebarTag: true)
        })
        container?.onEvent = { [weak self] action, args in
            guard action == "selectIcon", let id = args.first?.asString, id.isEmpty || Int64(id) != nil else { return }
            self?.searchSession?.updateForumTopicIcon(Int64(id))
        }
        searchContainer = container
        return container
    }

    deinit {
        menuDisposable.dispose()
        topicIcons.dispose()
        inputActivities.dispose()
        totals.dispose()
        appearance.dispose()
    }

    public func selectSearchResult() { searchSession?.openKeyboardSelection() }

    public func search(query: String?, peerId: PeerId) {
        if query == nil || searchPeerId != peerId {
            if let controller = searchController {
                controller.viewWillDisappear(false)
                searchContainer?.handle("sidebarResults", [.bool(false)])
                controller.viewDidDisappear(false)
            }
            searchController = nil
            searchPeerId = nil
            topicIcons.set(nil)
            if query == nil { searchContainer = nil }
        }
        guard let query else { return }
        if searchController == nil {
            guard let container = searchResults() else { return }
            let session = ChatListSearchSession<Context>(context: context, open: { [weak self] id, messageId, _ in
                guard let self, let id, case let .chatId(itemId, _, _) = id else { return }
                switch itemId {
                case let .forum(threadId):
                    self.onSelect(threadId, messageId)
                case .chatList where self.kind.usesSourceChats:
                    if case let .chatList(sourcePeerId) = itemId {
                        self.onSelect(sourcePeerId.toInt64(), messageId)
                    }
                default:
                    break
                }
            }, options: [.chats, .messages], target: kind.usesSourceChats ? .savedMessages(peerId) : .forum(peerId))
            guard let controller = LoomScreens.controller("chatlist.search", context: context, native: ["results": session.loomSearch]) as? LoomScreenController else { return }
            session.attach(controller, frame: container.view.bounds)
            controller.navigationController = context.bindings.rootNavigation()
            controller.view.frame = container.view.bounds
            controller.updateContainerContentInsets(NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0))
            controller.viewWillAppear(false)
            searchController = controller
            container.handle("sidebarResults", [.bool(true)])
            controller.viewDidAppear(false)
            searchPeerId = peerId
            if kind == .forum {
                topicIcons.set(forumSearchTopicIconIDs(context: context, peerId: peerId).startStrict(next: { [weak self, weak controller, weak container] fileIds in
                    guard let self, let controller, let container, self.searchController === controller, !fileIds.isEmpty else { return }
                    container.handle("receiveIcons", [.list(fileIds.map { .string(String($0)) })])
                }))
            }
        }
        searchSession?.request(with: query)
    }

    public func update(items: [EngineChatList.Item], selectedThreadId: Int64?, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer) {
        let directory = kind == .savedMessages && LoomSkinHost.token("profileMediaList", screen: "forum.sidebar.rows") == 1
        if directory != (openMedia != nil) {
            let source = directory ? savedMedia() : nil
            openMedia = source?.open
            totals.set(((source?.counts ?? .single([:])) |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] counts in
                _ = self?.screen?.handle("mediaCounts", [.list((0...11).map { .int(Int(counts[Int32($0)] ?? 0)) })])
            }))
        }
        self.kind = kind
        self.content = (items, selectedThreadId, kind, parentPeer)
        let canCreate = kind.showsNewTopic && (parentPeer.peer?._asPeer() as? TelegramChannel)?.hasPermission(.createTopics) == true
        bottomInset = canCreate ? 88 : 0
        screen?.view.setScrollInsets(top: 0, bottom: bottomInset)
        searchController?.updateContainerContentInsets(NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0))

        let now = Date()
        dateCache.prepare(now: now, dayStart: Calendar.current.startOfDay(for: now).timeIntervalSince1970)
        let rowWidth = max(screen?.view.bounds.width ?? 0, 320)

        var built: [(id: String, record: Value)] = []
        built.reserveCapacity(items.count + 1)
        var nextRowsById: [String: RowEntry] = [:]
        nextRowsById.reserveCapacity(items.count)
        var peers: [Peer] = []
        var selectedId = selectedThreadId == nil ? Self.rootKey : ""

        let latest = Array(items.flatMap(\.messages).sorted { $0.index > $1.index }.prefix(1))
        rootMessages = latest
        let rootMessageIndex = latest.first.map { MessageIndex($0._asMessage()) } ?? MessageIndex.absoluteLowerBound()
        let rootItem = EngineChatList.Item(
            id: .chatList(parentPeer.peerId),
            index: .chatList(ChatListIndex(pinningIndex: nil, messageIndex: rootMessageIndex)),
            messages: latest,
            readCounters: nil, isMuted: false, draft: nil, threadData: nil, renderedPeer: parentPeer, presence: nil,
            hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil,
            topForumTopicItems: [], hasFailed: false, isContact: true, autoremoveTimeout: nil, storyStats: nil,
            displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil
        )
        let rootEntry: UIChatListEntry = .chat(rootItem, [], nil, filter: .allChats, generalStatus: nil, selectedForum: nil, appearMode: .normal, hideContent: false, folders: nil, communityCategories: [:], canPreviewChat: false, assistantReply: false)
        if let record = ChatListLoomRows.record(rootEntry, key: Self.rootKey, groupId: .root, savedMessages: false, context: context, width: rowWidth, dates: dateCache, topicsOverride: false) {
            let titleOverride = kind != .channelMessages ? localizedString("Chat.Sidebar.AllMessages") : nil
            built.append((Self.rootKey, Self.patchRow(record, titleOverride: titleOverride)))
            ChatListLoomRows.appendRowPeers(rootItem, to: &peers)
        }

        for item in items {
            let threadId: Int64
            let mode: ChatListRowItem.Mode
            if kind.usesSourceChats {
                threadId = item.renderedPeer.peerId.toInt64()
                mode = .savedMessages(threadId)
            } else {
                guard case let .forum(id) = item.id, let threadData = item.threadData else { continue }
                threadId = id
                mode = .topic(id, threadData)
            }
            let rowKey = "t.\(threadId)"
            let space = PeerActivitySpace(peerId: parentPeer.peerId, category: .thread(threadId))
            let entry: UIChatListEntry = .chat(item, activities[space] ?? [], nil, filter: .allChats, generalStatus: nil, selectedForum: nil, appearMode: .normal, hideContent: false, folders: nil, communityCategories: [:], canPreviewChat: false, assistantReply: false)
            guard let record = ChatListLoomRows.record(entry, key: rowKey, groupId: .root, savedMessages: kind == .savedMessages, context: context, width: rowWidth, dates: dateCache, topicsOverride: false) else {
                continue
            }
            let titleOverride = kind == .channelMessages ? item.renderedPeer.peer?._asPeer().displayTitle : nil
            built.append((rowKey, Self.patchRow(record, titleOverride: titleOverride)))
            nextRowsById[rowKey] = RowEntry(threadId: threadId, item: item, mode: mode)
            ChatListLoomRows.appendRowPeers(item, to: &peers)
            if threadId == selectedThreadId { selectedId = rowKey }
        }

        rowsById = nextRowsById
        if !peers.isEmpty { avatars.update(peers) }

        var rows: [Value] = []
        rows.reserveCapacity(built.count)
        for index in built.indices {
            let next = index + 1 < built.count ? built[index + 1].id : ""
            rows.append(Self.withNext(built[index].record, next))
        }

        guard let screen else { return }
        screen.view.set("tokens", LoomSkinHost.chat?.tokens ?? .record([:]))
        _ = screen.handle("update", [.list(rows), .string(selectedId), .bool(kind == .savedMessages), .bool(context.isLite(.animations)), .double(Double(rowWidth))])
        if let scroll = screen.view.firstScroll() {
            screen.view.updateNow(preservingScrollOffsetOf: scroll)
        } else {
            screen.view.updateNow()
        }
    }

    private func handleLoomEvent(_ name: String, _ args: [Value]) {
        switch name {
        case "openMedia":
            if let value = args.first?.asInt, let id = Int32(exactly: value) { openMedia?(id) }
        case "open":
            guard let rowKey = args.first?.asString else { return }
            if rowKey == Self.rootKey {
                onSelect(nil, nil)
            } else if let entry = rowsById[rowKey] {
                onSelect(entry.threadId, nil)
            }
        case "menu":
            guard let rowKey = args.first?.asString else { return }
            presentMenu(for: rowKey, event: Platform.current.input.currentEvent)
        case "rowMenuPick":
            if let id = args.first { rowMenu.pick(id) }
        case "rowMenuHover":
            if let id = args.first { rowMenu.hover(id) }
        default:
            break
        }
    }

    private func presentMenu(for rowKey: String, event: PlatformInputEvent?) {
        guard rowKey != Self.rootKey,
              let screen,
              let entry = rowsById[rowKey],
              let content,
              let event = event ?? Platform.current.input.currentEvent else { return }
        let item = entry.item
        let row = ChatListRowItem(
            NSMakeSize(max(screen.view.bounds.width, 320), CGFloat(LoomSkinHost.chat?.chatRowHeight ?? 70)),
            context: context,
            stableId: .chatId(item.id, item.renderedPeer.peerId, -1),
            mode: entry.mode,
            messages: item.messages.map { $0._asMessage() },
            index: item.chatListIndex,
            readState: item.readCounters,
            draft: item.draft,
            pinnedType: item.chatListIndex.pinningIndex == nil ? .none : .some,
            renderedPeer: item.renderedPeer,
            forumTopicData: item.forumTopicData,
            forumTopicItems: item.topForumTopicItems,
            isMuted: item.isMuted,
            hasFailed: item.hasFailed,
            hasUnreadMentions: item.hasUnseenMentions,
            hasUnreadReactions: item.hasUnseenReactions,
            hasUnreadVotes: item.hasUnseenPollVotes,
            savedMessagesParentPeerId: content.kind.usesSourceChats ? content.parentPeer.peerId : nil
        )
        menuDisposable.set((row.loomMenu() |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak screen] menu in
            guard let self, let screen, let menu else { return }
            var options = LoomMenuOptions(event: event, anchor: screen.view.popoverAnchor(id: rowKey))
            options.style = LoomMenuDocument.style(presentation.colors)
            options.images = ChatListRowLoomMenu.emojiImages(context: self.context)
            options.onShow = { [weak self] in
                self?.contextMenuRowId = rowKey
                _ = self?.screen?.handle("setContextMenuRow", [.string(rowKey)])
            }
            options.onClose = { [weak self] in
                guard let self, self.contextMenuRowId == rowKey else { return }
                self.contextMenuRowId = nil
                _ = self.screen?.handle("setContextMenuRow", [.string("")])
            }
            self.rowMenu.present(menu, in: screen.view, options: options) { record in
                _ = screen.handle("rowMenu", [record])
            }
        }))
    }

    private func previewItem(for name: String) -> ChatListLoomRows.PreviewItem? {
        ChatListLoomRows.previewMediaItem(for: name, context: context) { rowKey in
            if rowKey == Self.rootKey {
                return rootMessages.map { $0._asMessage() }
            }
            return rowsById[rowKey]?.item.messages.map { $0._asMessage() }
        }
    }

    private static func patchRow(_ record: Value, titleOverride: String?) -> Value {
        guard let titleOverride, case var .record(fields) = record else { return record }
        fields["title"] = .string(titleOverride)
        fields["label"] = nil
        fields["myNotes"] = nil
        fields["peerless"] = nil
        return .record(fields)
    }

    private static func withNext(_ record: Value, _ next: String) -> Value {
        guard case var .record(fields) = record else { return record }
        fields["next"] = .string(next)
        return .record(fields)
    }
}
