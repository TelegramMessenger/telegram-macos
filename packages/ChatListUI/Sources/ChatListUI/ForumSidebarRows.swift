import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import ChatUI
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import InputDataUI
import PremiumStatusUI
import ShortPeerRow
import LoomCore
import LoomUI

public final class ForumSidebarRows<Context: AccountContextProtocol>: ForumSidebarRowsContent {
    private static var rootKey: String { "root" }

    private struct RowEntry {
        let threadId: Int64
        let item: EngineChatList.Item
        let mode: ChatListRowItem.Mode
    }

    public var view: NSView { screen?.view ?? placeholder }
    public var searchView: NSView { searchResults() }
    private lazy var placeholder = NSView(frame: .zero)
    private let context: Context
    private let onSelect: (Int64?, MessageId?) -> Void
    private var kind: ChatSidebarKind = .forum
    private var bottomInset: CGFloat = 88
    private var screen: LoomEmbeddedScreen?
    private let avatars: LoomPeerAvatars
    private let rowMenu = ChatListRowLoomMenu()
    private let dateCache = ChatListLoomRows.DateCache()
    private var rowsById: [String: RowEntry] = [:]
    private var rootMessages: [EngineMessage] = []
    private var contextMenuRowId: String?
    private let menuDisposable = MetaDisposable()
    private var searchContainer: ForumSidebarSearchResultsView?
    private var searchController: SearchController<Context>?
    private var searchPeerId: PeerId?
    private let searchLoading = MetaDisposable()
    private let topicIcons = MetaDisposable()
    private let inputActivities = MetaDisposable()
    private var activities: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = [:]
    private var content: (items: [EngineChatList.Item], selectedThreadId: Int64?, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer)?

    public init(context: Context, onSelect: @escaping (Int64?, MessageId?) -> Void) {
        self.context = context
        self.onSelect = onSelect
        let provider = context as? LoomUIContextProviding
        let rowImages = ChatListLoomRows.RowImages(account: context.account, fallback: provider?.loomImages)
        let avatars = LoomPeerAvatars(account: context.account, fallback: rowImages, placeholderFont: ChatListLoomRows.avatarFont)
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
                layers: { [weak self, weak avatars] element in
                    let name = element.style.image
                    if name.hasPrefix(ChatListCallLayer.prefix) { return ChatListCallLayer() }
                    if name.hasPrefix(ChatListActivityLayer.prefix) { return ChatListActivityLayer(savedMessages: self?.kind == .savedMessages) }
                    if name.hasPrefix(ChatListLoomBody.TopicIconLayer.prefix) { return ChatListLoomBody.TopicIconLayer(context: context) }
                    if nativeEmoji, name.hasPrefix(LoomEmojiStatusLayer.prefix) { return LoomEmojiStatusLayer.make(element, avatars: avatars, context: context) }
                    return ChatListLoomRows.ringLayer(element)
                },
                prefetchImages: false
            ) {
                self.screen = screen
                screen.view.preferLayerBackedListRendering()
                screen.view.runtime.rowHeightHint = { _, _ in 70 }
                screen.view.setScrollInsets(top: 0, bottom: bottomInset)
                screen.onEvent = { [weak self] name, args in
                    self?.handleLoomEvent(name, args)
                }
            }
        }
        inputActivities.set((context.account.allPeerInputActivities() |> mapToSignal { values in
            context.account.postbox.transaction { transaction -> [PeerActivitySpace: [PeerListState.InputActivities.Activity]] in
                values.mapValues { entries in
                    entries.compactMap { peerId, activity in
                        transaction.getPeer(peerId).map { PeerListState.InputActivities.Activity($0, activity) }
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

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        searchContainer?.updateLocalizationAndTheme(theme: theme)
        if let content { update(items: content.items, selectedThreadId: content.selectedThreadId, kind: content.kind, parentPeer: content.parentPeer) }
    }

    public func setBackingScale(_ scale: CGFloat) {
        _ = screen?.handle("setSmoothText", [.bool(scale == 1)])
    }

    private func searchResults() -> ForumSidebarSearchResultsView {
        if let searchContainer { return searchContainer }
        let container = ForumSidebarSearchResultsView(frame: view.bounds)
        searchContainer = container
        return container
    }

    deinit {
        menuDisposable.dispose()
        searchLoading.dispose()
        topicIcons.dispose()
        inputActivities.dispose()
    }

    public func selectSearchResult() {
        searchController?.openKeyboardSelection()
    }

    public func search(query: String?, peerId: PeerId, loadingUpdated: @escaping (Bool) -> Void) {
        if query == nil || searchPeerId != peerId {
            if let controller = searchController {
                controller.viewWillDisappear(false)
                searchContainer?.results = nil
                controller.viewDidDisappear(false)
            }
            searchController = nil
            searchPeerId = nil
            searchLoading.set(nil)
            topicIcons.set(nil)
            searchContainer?.tags = nil
            if query == nil { searchContainer = nil }
            loadingUpdated(false)
        }
        guard let query else { return }
        if searchController == nil {
            let container = searchResults()
            let controller = SearchController<Context>(context: context, open: { [weak self] id, messageId, _ in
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
            }, options: [.chats, .messages], frame: container.bounds, target: kind.usesSourceChats ? .savedMessages(peerId) : .forum(peerId))
            controller.navigationController = context.bindings.rootNavigation()
            controller.view.frame = container.bounds
            controller.updateContainerContentInsets(NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0), transition: .immediate)
            controller.viewWillAppear(false)
            container.results = controller.view
            controller.viewDidAppear(false)
            searchController = controller
            searchPeerId = peerId
            searchLoading.set((controller.isLoading.get() |> deliverOnMainQueue).start(next: loadingUpdated))
            if kind == .forum {
                topicIcons.set(ForumTopicIconTagsView.loadIcons(context: context, peerId: peerId).startStrict(next: { [weak self, weak controller, weak container] fileIds in
                    guard let self, let controller, let container, self.searchController === controller, !fileIds.isEmpty else { return }
                    container.tags = ForumTopicIconTagsView(context: self.context, fileIds: fileIds, selectionChanged: { [weak controller] fileId in
                        controller?.updateForumTopicIcon(fileId)
                    })
                }))
            }
        }
        searchController?.request(with: query)
    }

    public func update(items: [EngineChatList.Item], selectedThreadId: Int64?, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer) {
        self.kind = kind
        self.content = (items, selectedThreadId, kind, parentPeer)
        let canCreate = kind.showsNewTopic && (parentPeer.peer?._asPeer() as? TelegramChannel)?.hasPermission(.createTopics) == true
        bottomInset = canCreate ? 88 : 0
        screen?.view.setScrollInsets(top: 0, bottom: bottomInset)
        searchController?.updateContainerContentInsets(NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0), transition: .immediate)

        let now = Date()
        dateCache.prepare(now: now, dayStart: Calendar.current.startOfDay(for: now).timeIntervalSince1970)
        let rowWidth = max(view.bounds.width, 320)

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
            readCounters: nil,
            isMuted: false,
            draft: nil,
            threadData: nil,
            renderedPeer: parentPeer,
            presence: nil,
            hasUnseenMentions: false,
            hasUnseenReactions: false,
            hasUnseenPollVotes: false,
            forumTopicData: nil,
            topForumTopicItems: [],
            hasFailed: false,
            isContact: true,
            autoremoveTimeout: nil,
            storyStats: nil,
            displayAsTopicList: false,
            isPremiumRequiredToMessage: false,
            mediaDraftContentType: nil
        )
        let rootEntry: UIChatListEntry = .chat(rootItem, [], nil, filter: .allChats, generalStatus: nil, selectedForum: nil, appearMode: .normal, hideContent: false, folders: nil, communityCategories: [:], canPreviewChat: false, assistantReply: false)
        if let record = ChatListLoomRows.record(rootEntry, key: Self.rootKey, groupId: .root, savedMessages: false, context: context, width: rowWidth, dates: dateCache, topicsOverride: false) {
            let titleOverride = kind != .channelMessages ? localizedString("Chat.Sidebar.AllMessages") : nil
            built.append((Self.rootKey, Self.patchRow(record, titleOverride: titleOverride)))
            peers.append(contentsOf: ChatListLoomRows.avatarPeers(rootItem))
            peers.append(contentsOf: ChatListLoomRows.embeddedAuthors(rootItem))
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
            peers.append(contentsOf: ChatListLoomRows.avatarPeers(item))
            peers.append(contentsOf: ChatListLoomRows.embeddedAuthors(item))
            if threadId == selectedThreadId {
                selectedId = rowKey
            }
        }

        rowsById = nextRowsById
        if !peers.isEmpty {
            avatars.update(peers)
        }

        var rows: [Value] = []
        rows.reserveCapacity(built.count)
        for index in built.indices {
            let next = index + 1 < built.count ? built[index + 1].id : ""
            rows.append(Self.withNext(built[index].record, next))
        }

        guard let screen else { return }
        _ = screen.handle("update", [.list(rows), .string(selectedId)])
        if let scroll = screen.view.firstScroll() {
            screen.view.updateNow(preservingScrollOffsetOf: scroll)
        } else {
            screen.view.updateNow()
        }
    }

    private func handleLoomEvent(_ name: String, _ args: [Value]) {
        switch name {
        case "open":
            guard let rowKey = args.first?.asString else { return }
            if rowKey == Self.rootKey {
                onSelect(nil, nil)
            } else if let entry = rowsById[rowKey] {
                onSelect(entry.threadId, nil)
            }
        case "menu":
            guard let rowKey = args.first?.asString else { return }
            presentMenu(for: rowKey, event: NSApp.currentEvent)
        case "rowMenuPick":
            if let id = args.first { rowMenu.pick(id) }
        case "rowMenuHover":
            if let id = args.first { rowMenu.hover(id) }
        default:
            break
        }
    }

    private func presentMenu(for rowKey: String, event: NSEvent?) {
        guard rowKey != Self.rootKey,
              let screen,
              let entry = rowsById[rowKey],
              let content,
              let event = event ?? NSApp.currentEvent else { return }
        let space = PeerActivitySpace(peerId: content.parentPeer.peerId, category: .thread(entry.threadId))
        let item = entry.item
        let row = ChatListRowItem(
            NSMakeSize(max(view.bounds.width, 320), 70),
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
            activities: activities[space] ?? [],
            isMuted: item.isMuted,
            hasFailed: item.hasFailed,
            hasUnreadMentions: item.hasUnseenMentions,
            hasUnreadReactions: item.hasUnseenReactions,
            hasUnreadVotes: item.hasUnseenPollVotes,
            story: item.storyStats,
            isContact: item.isContact,
            titleOverride: content.kind == .channelMessages ? item.renderedPeer.peer?._asPeer().displayTitle : nil,
            savedMessagesParentPeerId: content.kind.usesSourceChats ? content.parentPeer.peerId : nil
        )
        menuDisposable.set((row.menuItems(in: .zero) |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak screen] items in
            guard let self, let screen else { return }
            var options = LoomMenuOptions(event: event, anchor: screen.view.popoverAnchor(id: rowKey))
            options.style = LoomMenuDocument.style(.current(presentation.colors))
            ChatListRowLoomMenu.configureMedia(in: &options, for: items, context: self.context)
            options.onShow = { [weak self] in
                self?.contextMenuRowId = rowKey
                _ = self?.screen?.handle("setContextMenuRow", [.string(rowKey)])
            }
            options.onClose = { [weak self] in
                guard let self, self.contextMenuRowId == rowKey else { return }
                self.contextMenuRowId = nil
                _ = self.screen?.handle("setContextMenuRow", [.string("")])
            }
            self.rowMenu.present(items, in: screen.view, options: options) { records in
                _ = screen.handle("rowMenuItems", [records])
            }
        }))
    }

    private func previewItem(for name: String) -> LoomMediaImages.Item? {
        ChatListLoomRows.previewMediaItem(for: name, account: context.account) { rowKey in
            if rowKey == Self.rootKey {
                return rootMessages.map { $0._asMessage() }
            }
            return rowsById[rowKey]?.item.messages.map { $0._asMessage() }
        }
    }

    private static func patchRow(_ record: Value, titleOverride: String?) -> Value {
        guard let titleOverride, case var .record(fields) = record else { return record }
        fields["title"] = .string(titleOverride)
        let badge = fields["badge"]?.text ?? ""
        fields["label"] = .string(badge != "" && badge != " " ? "\(titleOverride), \(badge)" : titleOverride)
        return .record(fields)
    }

    private static func withNext(_ record: Value, _ next: String) -> Value {
        guard case var .record(fields) = record else { return record }
        fields["next"] = .string(next)
        return .record(fields)
    }
}

final class ForumSidebarSearchResultsView: View {
    var results: NSView? {
        didSet {
            guard results !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let results { addSubview(results) }
            needsLayout = true
        }
    }

    var tags: ForumTopicIconTagsView? {
        didSet {
            guard tags !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let tags { addSubview(tags) }
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let resultsTop = tags == nil ? 0 : ForumTopicIconTagsView.height
        tags?.frame = NSMakeRect(0, 0, bounds.width, resultsTop)
        results?.frame = NSMakeRect(0, resultsTop, bounds.width, max(0, bounds.height - resultsTop))
    }
}
