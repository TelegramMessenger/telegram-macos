import Cocoa
import FoundationUtils
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import DateUtils
import TelegramContext
import InlineStickers
import Localization
import PremiumStatusUI
import TelegramTheme
import TelegramUtils
import MessageUtils
import MessageTextUtils
import ShortPeerRow
import AvatarUI
import InputDataUI
import InputView
import TelegramMediaResources
import TelegramMedia
import TelegramMediaUtils
import LoomCore
import LoomTelegram
import LoomUI
import InlineStickerLayer

extension LoomView {
    func chatListDropTarget(atWindowPoint point: NSPoint, insets: NSEdgeInsets = NSEdgeInsets(top: 1, left: 2, bottom: 1, right: 2), cornerRadius: CGFloat = 6, item: (String) -> PeerDropTarget.Item?) -> PeerDropTarget? {
        let local = convert(point, from: nil)
        let visible = visibleRect
        guard window != nil, visible.contains(local),
              let row = deepestElement(at: local, where: { item($0.style.id) != nil }),
              let target = item(row.style.id) else { return nil }
        let frame = rect(of: row)
        let inset = NSRect(x: frame.minX + insets.left, y: frame.minY + insets.top,
                           width: frame.width - insets.left - insets.right, height: frame.height - insets.top - insets.bottom)
        let rect = inset.intersection(visible)
        guard !rect.isEmpty else { return nil }
        return PeerDropTarget(item: target, rect: convert(rect, to: nil), cornerRadius: cornerRadius)
    }
}

final class ChatListLoomBody {
    private final class ScreenResources {
        let screen: LoomScreenController
        let avatars: LoomPeerAvatars
        let rowMenu = ChatListRowLoomMenu()
        var refreshTimer: Foundation.Timer?
        var backingObserver: NSObjectProtocol?
        var viewportObserver: NSObjectProtocol?
        var scrollObserver: Int?
        var pluginBadges: ChatListPluginBadges?

        init(screen: LoomScreenController, avatars: LoomPeerAvatars) {
            self.screen = screen
            self.avatars = avatars
        }

        deinit {
            refreshTimer?.invalidate()
            if let backingObserver { NotificationCenter.default.removeObserver(backingObserver) }
            if let viewportObserver { NotificationCenter.default.removeObserver(viewportObserver) }
            if let scrollObserver { screen.loomView?.removeScrollObserver(scrollObserver) }
        }
    }

    final class Preparation {
        struct Update {
            var rows: ChatListLoomRows.Prepared
            let folderId: Int32
            var animated: Bool
            var scrollToTop: Bool?
        }

        private let context: any AccountContextProtocol
        private let groupId: EngineChatList.Group
        private var lastInput: (entries: [AppearanceWrapperEntry<UIChatListEntry>], width: CGFloat, folderId: Int32)?
        let prepared = Atomic<Update?>(value: nil)
        let cache = ChatListLoomRows.Cache()
        let opsSynced = Atomic<Bool>(value: false)
        let firstWindow: Atomic<Int>

        init(context: any AccountContextProtocol, groupId: EngineChatList.Group, savedMessages: Bool, window: Int) {
            self.context = context
            self.groupId = groupId
            self.firstWindow = Atomic(value: window)
            cache.savedMessages = savedMessages
        }

        func prepareLatest(refresh: Bool, scrollToTop: Bool?, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow) {
            guard let input = lastInput else { return }
            if refresh {
                let now = Date()
                cache.invalidateExpired(now: now.timeIntervalSince1970, dayStart: Calendar.current.startOfDay(for: now).timeIntervalSince1970)
            }
            prepare(input.entries, width: input.width, folderId: input.folderId, deferring: false, animated: false, scrollToTop: scrollToTop, makeItem: makeItem)
        }

        func prepare(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], width: CGFloat, folderId: Int32 = ChatListUIHooks.shared.chatListFilterId(.allChats), animated: Bool = true, scrollToTop: Bool? = nil, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow) {
            prepare(entries, width: width, folderId: folderId, deferring: true, animated: animated, scrollToTop: scrollToTop, makeItem: makeItem)
        }

        private func prepare(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], width: CGFloat, folderId: Int32, deferring: Bool, animated: Bool, scrollToTop: Bool?, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow) {
            lastInput = (entries, width, folderId)
            let window = firstWindow.with { $0 }
            let useOps = ChatListLoomBody.useListOps
            let result: ChatListLoomRows.Prepared
            if useOps && opsSynced.with({ $0 }) && !prepared.with({ $0.map { $0.rows.delta == nil } ?? false }) {
                result = ChatListLoomRows.prepareOps(entries, cache: cache, width: width, groupId: groupId, context: context, window: .max, makeItem: makeItem)
            } else {
                let deferred = deferring && entries.count >= ChatListLoomBody.deferredPreparationMinimum && window > 0 && ChatListLoomRows.deferrable(entries, cache: cache, window: window)
                result = ChatListLoomRows.prepare(entries, cache: cache, width: width, groupId: groupId, context: context, window: deferred ? window : .max, makeItem: makeItem, seedOps: useOps)
            }
            _ = prepared.modify { pending in
                var update = Update(rows: result, folderId: folderId, animated: animated && (pending?.animated ?? true), scrollToTop: scrollToTop ?? pending?.scrollToTop)
                guard let previous = pending?.rows else { return update }
                if var prevDelta = previous.delta, let nextDelta = result.delta {
                    prevDelta.headOps.append(contentsOf: nextDelta.headOps)
                    prevDelta.pinnedOps.append(contentsOf: nextDelta.pinnedOps)
                    prevDelta.restOps.append(contentsOf: nextDelta.restOps)
                    prevDelta.removedKeys.append(contentsOf: nextDelta.removedKeys)
                    prevDelta.upsertedEntries.append(contentsOf: nextDelta.upsertedEntries)
                    prevDelta.upsertedLegacy.append(contentsOf: nextDelta.upsertedLegacy)
                    prevDelta.removedLegacy.append(contentsOf: nextDelta.removedLegacy)
                    prevDelta.orderOps.append(contentsOf: nextDelta.orderOps)
                    if let pk = nextDelta.pinnedKeys { prevDelta.pinnedKeys = pk }
                    if let pl = nextDelta.preload { prevDelta.preload = pl }
                    update.rows = ChatListLoomRows.Prepared(head: [], pinned: [], rest: [], pinnedKeys: [], entries: [:], legacy: [:], peers: previous.peers + result.peers, keys: [], preload: [], refreshAt: result.refreshAt, pending: false, hideContent: result.hideContent, autohide: result.autohide, delta: prevDelta)
                } else if !previous.peers.isEmpty {
                    update.rows = ChatListLoomRows.Prepared(head: result.head, pinned: result.pinned, rest: result.rest, pinnedKeys: result.pinnedKeys, entries: result.entries, legacy: result.legacy, peers: previous.peers + result.peers, keys: result.keys, preload: result.preload, refreshAt: result.refreshAt, pending: result.pending, hideContent: result.hideContent, autohide: result.autohide, delta: result.delta)
                }
                return update
            }
        }
    }

    private var screenResources: ScreenResources!
    private let hostText: LoomHostText
    private let sessionCard: ChatListSessionCard
    private var auctionStatusItem: ChatListAuctionInfoItem?
    private var textAction: (item: ChatListTextActionRowItem, width: CGFloat, height: CGFloat?)?
    private var birthdayBanner: (item: ChatListRow, width: CGFloat, height: CGFloat)?
    private var graceBanner: (item: ChatListGraceRowItem, width: CGFloat, height: CGFloat)?
    private var folderUpdate: (item: ChatListFolderUpdatedRowItem, width: CGFloat, height: CGFloat?)?
    private var deprecatedNotice: (item: ChatListSystemDeprecatedItem, width: CGFloat, height: CGFloat)?
    private let emptyCaption: ChatListStateCaptionPublisher
    private let loadingCaption: ChatListStateCaptionPublisher
    private var publishedEmptyCaption: Value?
    private var publishedLoadingCaption: Value?
    private let emptyForumActions: ChatListEmptyForumActions
    private var publishedEmptyForumActions: Value?
    var screen: LoomScreenController { screenResources.screen }
    var rowMenu: ChatListRowLoomMenu { screenResources.rowMenu }
    private var avatars: LoomPeerAvatars { screenResources.avatars }
    let preparation: Preparation
    private var cache: ChatListLoomRows.Cache { preparation.cache }
    private let context: any AccountContextProtocol
    var makeItem: ((AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow)?
    private var update: ((Value) -> Void)?
    private var hasPublishedChatRows = false
    private var current: Value = .record(["head": .list([]), "pinned": .list([]), "rest": .list([])])
    private(set) var pinnedKeys: [String] = []
    var onReorder: ((String, String?, Bool) -> Void)?
    private(set) var entries: [String: AppearanceWrapperEntry<UIChatListEntry>] = [:]
    private(set) var legacy: [String: ChatListRow] = [:]
    private(set) var selectedKey: String?
    private var navigationEntryId: UIChatListEntryId?
    private var shownFolderId = ChatListUIHooks.shared.chatListFilterId(.allChats)
    private(set) var order: [String] = []
    private(set) var preload: [ChatHistoryPreloadItem] = []
    private var lastScrollY: CGFloat?
    private var preparationWindow: (height: CGFloat, nearTop: Bool)?
    private var lastTopRequest: CFTimeInterval = 0
    private var topRequestedAt: CFTimeInterval?
    static let loadDistance: CGFloat = 1200

    var onOpen: ((String) -> Void)?
    var onMenu: ((String, NSEvent?) -> Void)?
    var onLoadMore: ((ScrollDirection) -> Void)?
    var onDrop: ((String, [String], NSPasteboard.Name) -> Void)?
    var onScrollEvent: ((NSEvent) -> Bool)?
    var onScrolled: (() -> Void)?
    var onScrolledAway: ((Bool) -> Void)?
    var onLiveScrollEnd: (() -> Void)?
    var onAutohide: ((ChatListLoomRows.Autohide, Bool) -> Void)?
    private(set) var autohide: ChatListLoomRows.Autohide? {
        didSet {
            if autohide?.key != pendingAutohideReveal || autohide?.hidden != true {
                pendingAutohideReveal = nil
            }
        }
    }
    private var pendingAutohideReveal: String?
    private var liveStart: CGFloat?
    private var collapseShift: (key: String, height: CGFloat)?
    private struct AutohideCollapse {
        let position: LoomView.LoomScrollPosition?
        let offset: CGFloat
    }
    private var liveMax: CGFloat = 0
    private var spaceHeight: CGFloat = 0
    private var liveEnd: DispatchWorkItem?

    init?(context: any AccountContextProtocol, groupId: EngineChatList.Group = .root, savedMessages: Bool = false, environment: LoomUIEnvironment? = nil) {
        guard let baseEnvironment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let environment = baseEnvironment.derived {
            var context = baseEnvironment.refresh()
            ChatListLoomRows.applyFolderTagTheme(&context.theme, presentation: theme)
            return context
        }
        ChatListFolderLoomPointer.register()
        let hostText = LoomHostText(limit: 19, keepsTextForRegistration: true)
        guard let screen = try? LoomScreenController(.bundled(id: "chatlist.list", bundle: .module), environment: environment,
                                                     hostTextRegistry: hostText) else { return nil }
        self.hostText = hostText
        self.sessionCard = ChatListSessionCard(registry: hostText)
        self.emptyCaption = ChatListStateCaptionPublisher(registry: hostText, key: "chatListEmpty", style: .empty)
        self.loadingCaption = ChatListStateCaptionPublisher(registry: hostText, key: "chatListLoading", style: .loading)
        self.emptyForumActions = ChatListEmptyForumActions(registry: hostText)
        self.context = context
        let rowImages = ChatListLoomRows.RowImages(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let avatars = LoomPeerAvatars(account: context.account, fallback: rowImages, placeholderFont: ChatListLoomRows.avatarFont)
        rowImages.avatars = avatars
        self.screenResources = ScreenResources(screen: screen, avatars: avatars)
        self.preparation = Preparation(context: context, groupId: groupId, savedMessages: savedMessages, window: Self.windowRows(viewport: NSScreen.main?.visibleFrame.height ?? 1000))
        rowImages.previewItem = { [weak self] name in self?.previewItem(for: name) }
        screen.account = context
        screen.isEmbeddedPage = true
        screen.images = avatars
        screen.set("smoothText", .bool(context.window.backingScaleFactor == 1))
        screenResources.backingObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: context.window, queue: .main) { [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            self?.screen.set("smoothText", .bool(window.backingScaleFactor == 1))
            self?.publishSessionCard()
        }
        let nativeEmoji = ChatListLoomBody.nativeEmoji
        if nativeEmoji {
            avatars.inlineEmoji = { id, size, tint in
                let isStill = id.hasSuffix(":still")
                let fileId = isStill ? String(id.dropLast(6)) : id
                return LoomAnimatedEmoji.make(fileId, size: size, tint: tint, context: context, animated: !isStill)
            }
        }
        let libraries = LoomLibraries([LoomTelegramLibraries.chatList, LoomTelegramLibraries.chatListChrome])
        libraries.implementSource("chatList.rows") { [weak self] _, _, update in
            guard let self else { return {} }
            self.update = update
            let snapshot = self.current == .null ? (self.screen.loomView?.runtime.value(of: "rows") ?? .record(["head": .list([]), "pinned": .list([]), "rest": .list([])])) : self.current
            update(snapshot)
            return { [weak self] in self?.update = nil }
        }
        libraries.implementAction("chatList.open") { [weak self] args, _ in
            guard let key = args.first?.asString else { return }
            self?.onOpen?(key)
        }
        libraries.implementAction("chatList.menu") { [weak self] args, _ in
            guard let self, let key = args.first?.asString else { return }
            let event = self.screen.loomView?.menuEvent ?? NSApp.currentEvent
            self.onMenu?(key, event)
        }
        libraries.implementAction("chatList.rowMenuPick") { [weak self] args, _ in
            guard let id = args.first else { return }
            self?.rowMenu.pick(id)
        }
        libraries.implementAction("chatList.rowMenuHover") { [weak self] args, _ in
            guard let id = args.first else { return }
            self?.rowMenu.hover(id)
        }
        libraries.implementAction("chatList.drop") { [weak self] args, _ in
            guard args.count == 3, let key = args[0].asString else { return }
            let files = (args[1].asList ?? []).compactMap { $0.asString }
            self?.onDrop?(key, files, NSPasteboard.Name(args[2].text))
        }
        libraries.implementAction("chatList.reorder") { [weak self] args, _ in
            guard let self, args.count == 2, let from = args[0].asInt, let to = args[1].asInt else { return }
            var keys = self.pinnedKeys
            guard from != to, keys.indices.contains(from), keys.indices.contains(to) else { return }
            let moved = keys.remove(at: from)
            keys.insert(moved, at: to)
            self.pinnedKeys = keys
            _ = self.cache.pinnedDirty.swap(true)
            let reference = from < to ? (to > 0 ? keys[to - 1] : nil) : (to + 1 < keys.count ? keys[to + 1] : nil)
            self.onReorder?(moved, reference, from < to)
        }
        libraries.implementAction("chatList.openStory") { [weak self] args, _ in
            guard let self, let key = args.first?.asString, let makeItem = self.makeItem, let item = self.item(for: key, makeItem: makeItem) as? ChatListRowItem else { return }
            ChatListLoomRows.openStory(item, key: key, view: self.screen.loomView) { [weak self] on in
                self?.screen.set("storyLoading", .string(on ? key : ""))
            }
        }
        libraries.implementAction("chatList.openPreview") { [weak self] args, _ in
            guard let self, let key = args.first?.asString, let makeItem = self.makeItem,
                  let item = self.item(for: key, makeItem: makeItem) as? ChatListRowItem, item.canPreviewChat else { return }
            item.previewChat()
        }
        libraries.implementAction("chatList.openMiniApp") { [weak self] args, _ in
            guard let self, let key = args.first?.asString, let makeItem = self.makeItem, let item = self.item(for: key, makeItem: makeItem) as? ChatListRowItem else { return }
            item.openWebApp()
        }
        libraries.implementAction("chatList.openCommunity") { [weak self] args, _ in
            guard let self, let key = args.first?.asString, let makeItem = self.makeItem, let item = self.item(for: key, makeItem: makeItem) as? ChatListRowItem else { return }
            item.openCommunityPreview()
        }
        libraries.implementAction("chatList.openTopic") { [weak self] args, _ in
            guard let self, let key = args.first?.asString, let entry = self.entries[key]?.entry,
                  let topic = ChatListLoomRows.fastTrackTopic(in: entry, context: self.context) else { return }
            ForumUI.open(topic.peerId, addition: false, context: self.context, threadId: topic.threadId)
        }
        libraries.implementAction("chatList.loadMore") { [weak self] args, _ in
            self?.loadMore(args.first?.asString == "top" ? .top : .bottom)
        }
        ChatListChromeLoomLibrary.implementRowActions(in: libraries, item: { [weak self] key in
            guard let self, let makeItem = self.makeItem else { return nil }
            return self.item(for: key, makeItem: makeItem) as? ChatListRowItem
        })
        ChatListChromeLoomLibrary.implementStateActions(in: libraries, item: { [weak self] key in self?.legacy[key] }, window: { [weak self] in self?.view.window as? Window })
        ChatListChromeLoomLibrary.implementAppearance(in: libraries) { [weak self] appearance in
            self?.updateStateCaptions(appearance: appearance)
            self?.publishSessionCard()
        }
        screen.libraries = libraries
        screen.layers = { element in
            let name = element.style.image
            if name.hasPrefix(ChatListLoomRows.archiveLottiePrefix) { return ArchiveAvatarLayer(name: name) }
            if name.hasPrefix(ChatListCallLayer.prefix) { return ChatListCallLayer() }
            if name.hasPrefix(ChatListActivityLayer.prefix) { return ChatListActivityLayer(savedMessages: savedMessages) }
            if element.style.image.hasPrefix(TopicIconLayer.prefix) { return TopicIconLayer(context: context) }
            if nativeEmoji, element.style.image.hasPrefix(LoomEmojiStatusLayer.prefix) { return LoomEmojiStatusLayer.make(element, avatars: avatars, context: context) }
            if element.style.image == "chatlist-stack" { return StackLayer() }
            return ChatListLoomRows.ringLayer(element)
        }
        let accountMedia = (context as? LoomUIContextProviding)?.loomMedia
        screen.media = { element, changed in
            if element.style.image.hasPrefix(ChatListLoomRows.ringPrefix) || element.style.image.hasPrefix(ChatListLoomRows.archiveLottiePrefix) || element.style.image.hasPrefix(TopicIconLayer.prefix) || element.style.image == "chatlist-stack" { return nil }
            if element.style.image.hasPrefix(ChatListCallLayer.prefix) || element.style.image.hasPrefix(ChatListActivityLayer.prefix) { return nil }
            if nativeEmoji, element.style.image.hasPrefix(LoomEmojiStatusLayer.prefix) { return nil }
            return accountMedia?(element, changed)
        }
    }

    deinit {
        liveEnd?.cancel()
        loadRetry?.cancel()
        hideSettle?.cancel()
        if !Thread.isMainThread {
            let resources = Unmanaged.passRetained(screenResources!)
            screenResources = nil
            DispatchQueue.main.async {
                resources.release()
            }
        }
    }

    var view: NSView { screen.view }

    static let deferredPreparationMinimum = 512

    static var nativeEmoji = ProcessInfo.processInfo.environment["TG_LOOM_NATIVE_EMOJI"] != "0"
    static var useListOps: Bool {
        get { LoomListOps.enabled }
        set { LoomListOps.enabled = newValue }
    }

    static func windowRows(viewport: CGFloat) -> Int {
        Int((max(viewport, 400) * 1.5 / ChatListLoomRows.rowHeight).rounded(.up)) + 2
    }

    private var completing = false

    private func completeDeferred() {
        guard !completing else { return }
        completing = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let makeItem = self.makeItem else {
                self?.completing = false
                return
            }
            self.prepareLatest(makeItem: makeItem) { [weak self] in
                self?.completing = false
                self?.flush()
            }
        }
    }

    private func updateWindow(_ list: Element? = nil) {
        guard let list = list ?? scrollElement(), list.frame.height > 0 else { return }
        updateWindow(height: list.frame.height, nearTop: list.scrollOffset.y <= list.frame.height * 0.5)
    }

    private func updateWindow(height: CGFloat, nearTop: Bool) {
        guard preparationWindow?.height != height || preparationWindow?.nearTop != nearTop else { return }
        preparationWindow = (height, nearTop)
        let rows = nearTop ? Self.windowRows(viewport: height) : 0
        if preparation.firstWindow.with({ $0 }) != rows { _ = preparation.firstWindow.swap(rows) }
    }

    func flush() {
        guard let prepared = preparation.prepared.swap(nil) else { return }
        let result = prepared.rows
        observeScrollIfNeeded()
        let atTop = isAtContentTop()
        if let delta = result.delta {
            guard let loomView = screen.loomView, preparation.opsSynced.with({ $0 }) else {
                resyncFull(scrollToTop: prepared.scrollToTop)
                return
            }
            let previousFirst = firstPagingRow
            ChatListLoomRows.apply(delta, entries: &entries, legacy: &legacy, order: &order)
            updateShownFolder(prepared.folderId)
            publishAuctionText()
            publishFolderUpdateTitle()
            publishDeprecatedNotice()
            publishTextAction()
            publishBirthdayBanner()
            publishGraceBanner()
            publishSessionCard()
            updateStateCaptions()
            configureScrollPrefetch(loomView)
            if let nextPreload = delta.preload { preload = nextPreload }
            if !result.peers.isEmpty { avatars.update(result.peers) }
            if let nextPinned = delta.pinnedKeys { pinnedKeys = nextPinned }
            autohide = result.autohide
            let flipped = hideContent.map { $0 != result.hideContent } ?? false
            hideContent = result.hideContent
            if flipped { beginHideFlip(collapse: result.hideContent) }
            let fill = ChatListLoomRows.hex(theme.chatList.activeDraggingBackgroundColor)
            if fill != litFill {
                litFill = fill
                screen.set("litFill", .string(fill))
            }
            let scrollToTop = prepared.scrollToTop
            let collapse = takeAutohideCollapse(result.autohide, in: loomView)
            let hold = scrollToTop == nil ? collapse?.position ?? holdForTopPage(previous: previousFirst, first: firstPagingRow) : nil
            lastScrollY = nil
            let runtime = loomView.runtime
            if !delta.headOps.isEmpty { runtime.applyListOps("rows", field: "head", delta.headOps) }
            if !delta.pinnedOps.isEmpty { runtime.applyListOps("rows", field: "pinned", delta.pinnedOps) }
            if !delta.restOps.isEmpty { runtime.applyListOps("rows", field: "rest", delta.restOps) }
            let structural = (delta.headOps + delta.pinnedOps + delta.restOps).contains { $0.changesStructure }
            finishRowUpdate(in: loomView, animated: prepared.animated && structural, scrollToTop: scrollToTop, hold: hold, collapse: collapse, keepsTop: atTop)
            scheduleRefresh(at: result.refreshAt)
            updateWindow()
            return
        }
        let previousFirst = firstPagingRow
        entries = result.entries
        updateShownFolder(prepared.folderId)
        legacy = result.legacy
        publishTextAction()
        publishAuctionText()
        publishFolderUpdateTitle()
        publishDeprecatedNotice()
        publishBirthdayBanner()
        publishGraceBanner()
        publishSessionCard()
        updateStateCaptions()
        order = result.keys
        let loomView = screen.loomView
        if let loomView { configureScrollPrefetch(loomView) }
        preload = result.preload
        if !result.peers.isEmpty {
            avatars.update(result.peers)
        }
        pinnedKeys = result.pinnedKeys
        autohide = result.autohide
        current = .record(["head": .list(result.head), "pinned": .list(result.pinned), "rest": .list(result.rest)])
        let flipped = hideContent.map { $0 != result.hideContent } ?? false
        hideContent = result.hideContent
        if flipped { beginHideFlip(collapse: result.hideContent) }
        let fill = ChatListLoomRows.hex(theme.chatList.activeDraggingBackgroundColor)
        if fill != litFill {
            litFill = fill
            screen.set("litFill", .string(fill))
        }
        let scrollToTop = prepared.scrollToTop
        let collapse = takeAutohideCollapse(result.autohide, in: loomView)
        let hold = scrollToTop == nil ? collapse?.position ?? holdForTopPage(previous: previousFirst, first: firstPagingRow) : nil
        lastScrollY = nil
        let firstChatSnapshot = !hasPublishedChatRows && update != nil && loomView != nil
            && result.entries.values.contains { ChatListLoomRows.isNative($0.entry) }
        if ChatListLoomBody.useListOps, !result.pending, preparation.opsSynced.with({ $0 }),
           let loomView, update != nil {
            loomView.runtime.setKeyedListSnapshot("rows", current)
        } else {
            update?(current)
        }
        if firstChatSnapshot { hasPublishedChatRows = true }
        if ChatListLoomBody.useListOps {
            if hasPublishedChatRows && !result.pending && loomView != nil && update != nil {
                let old = current
                current = .null
                _ = preparation.opsSynced.swap(true)
                prepareQueue.async { _ = old }
            } else {
                _ = preparation.opsSynced.swap(false)
            }
        }
        if let loomView {
            finishRowUpdate(in: loomView, animated: prepared.animated, scrollToTop: scrollToTop, hold: hold, collapse: collapse, keepsTop: atTop)
        }
        scheduleRefresh(at: result.refreshAt)
        updateWindow()
        if result.pending { completeDeferred() }
    }

    private var firstPagingRow: String? {
        order.first { key in
            entries[key].map { ChatListLoomRows.isNative($0.entry) } ?? false
        }
    }

    private func finishRowUpdate(in loomView: LoomView, animated: Bool, scrollToTop: Bool?, hold: LoomView.LoomScrollPosition?, collapse: AutohideCollapse?, keepsTop: Bool = false) {
        if let hold { loomView.setScrollPosition(hold, updateImmediately: false) }
        let topList = keepsTop && collapse == nil && scrollToTop == nil && hold == nil ? scrollElement() : nil
        if topList != nil || !animated || collapse != nil || scrollToTop != nil || hold != nil {
            let duration = loomView.structuralAnimation
            if !animated || collapse != nil { loomView.structuralAnimation = 0 }
            if let topList {
                loomView.updateNow(preservingScrollOffsetOf: topList)
            } else {
                loomView.updateNow()
            }
            loomView.structuralAnimation = duration
        }
        if hold != nil { loomView.setScrollPosition(nil) }
        if let scrollToTop {
            topRequestedAt = nil
            self.scrollToTop(animated: scrollToTop)
        } else if hold == nil {
            restoreAutohideCollapse(collapse, in: loomView)
        }
    }

    private func prepareLatest(refresh: Bool = false, scrollToTop: Bool? = nil, makeItem: @escaping (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow, done: @escaping () -> Void) {
        let preparation = self.preparation
        prepareQueue.async { [weak preparation] in
            preparation?.prepareLatest(refresh: refresh, scrollToTop: scrollToTop, makeItem: makeItem)
            Queue.mainQueue().async(done)
        }
    }

    private func resyncFull(scrollToTop: Bool?) {
        _ = preparation.opsSynced.swap(false)
        guard let makeItem else { return }
        prepareLatest(scrollToTop: scrollToTop, makeItem: makeItem) { [weak self] in self?.flush() }
    }

    private func scheduleRefresh(at time: Double) {
        screenResources.refreshTimer?.invalidate()
        let delay = max(1, time - Date().timeIntervalSince1970)
        screenResources.refreshTimer = Foundation.Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, let makeItem = self.makeItem else { return }
            self.prepareLatest(refresh: true, makeItem: makeItem) { [weak self] in self?.flush() }
        }
    }

    func selectNavigationEntry(_ id: UIChatListEntryId?) {
        navigationEntryId = id
        select(id.map { ChatListLoomRows.selectionKey($0, folderId: shownFolderId) })
    }

    private func updateShownFolder(_ folderId: Int32) {
        guard shownFolderId != folderId else { return }
        shownFolderId = folderId
        if let navigationEntryId {
            select(ChatListLoomRows.selectionKey(navigationEntryId, folderId: folderId))
        }
    }

    func select(_ key: String?) {
        guard selectedKey != key else { return }
        closeIdleReveal()
        selectedKey = key
        screen.set("selected", .string(key ?? ""))
    }

    private(set) var highlightedKey: String?

    func setContextMenuRow(_ key: String, visible: Bool) {
        if visible {
            let fill = ChatListLoomRows.hex(theme.chatList.contextMenuBackgroundColor)
            screen.set("contextMenuRow", .record(["id": .string(key), "fill": .string(fill)]))
        } else if case let .record(row)? = screen.loomView?.runtime.value(of: "contextMenuRow"), row["id"]?.asString == key {
            screen.set("contextMenuRow", .null)
        }
    }

    private var focusPulseStart: CFTimeInterval?

    func pulseFocus(_ key: String) {
        let start = CACurrentMediaTime()
        focusPulseStart = start
        screen.set("focusPulse", .record(["id": .string(key), "start": .double(start)]))
        screen.loomView?.pulseFocus(id: "chatlist-focus-pulse", since: start)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.focusPulseStart == start else { return }
            self.focusPulseStart = nil
            self.screen.set("focusPulse", .null)
        }
    }

    func highlight(_ key: String?) {
        guard highlightedKey != key else { return }
        closeIdleReveal()
        highlightedKey = key
        screen.set("highlighted", .string(key ?? ""))
    }

    func closeIdleReveal() {
        guard let view = screen.loomView, !view.isTrackingReveal else { return }
        view.closeReveal()
    }

    func consumeShortcutForReveal(on key: String) -> Bool {
        guard let view = screen.loomView, view.isRevealActive,
              view.runtime.value(of: "revealing")?.asString == key else { return false }
        if view.isRevealOpen {
            closeIdleReveal()
        }
        return true
    }

    func moveHighlight(_ direction: Int, canHighlight: (String) -> Bool) {
        guard direction == -1 || direction == 1 else { return }
        let previous = highlightedKey
        guard let index = previous.flatMap({ order.firstIndex(of: $0) }) ?? (direction > 0 ? -1 : nil) else { return }
        let end = direction > 0 ? order.count : -1
        let keys = stride(from: index + direction, to: end, by: direction).lazy.map { self.order[$0] }
        guard let key = keys.first(where: { $0 != selectedKey && isChatRow($0) && canHighlight($0) }) else { return }
        highlight(key)
        if let view = screen.loomView {
            ChatListKeyboardSelection.reveal(key, in: view, topInset: spaceHeight, highlightDirection: direction, previous: previous)
        }
    }

    func isChatRow(_ key: String) -> Bool {
        if let item = legacy[key] { return item is ChatListRowItem }
        guard let entry = entries[key]?.entry else { return false }
        return ChatListLoomRows.isNative(entry)
    }

    func isHiddenRow(_ key: String) -> Bool {
        if let autohide, autohide.key == key, autohide.hidden { return true }
        guard let item = legacy[key] as? ChatListRowItem else { return false }
        return item.isAutohidden || item.hideStatus == .collapsed
    }

    func has(_ id: UIChatListEntryId) -> Bool {
        entries[ChatListLoomRows.selectionKey(id, folderId: shownFolderId)] != nil
    }

    private func peerDropTarget(atWindowPoint point: NSPoint) -> PeerDropTarget? {
        screen.loomView?.chatListDropTarget(atWindowPoint: point, insets: NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 4), cornerRadius: 14) { id in
            guard case let .chat(item, _, _, _, _, _, _, _, _, _, _, _)? = self.entries[id]?.entry,
                  let peer = item.renderedPeer.chatMainPeer?._asPeer() else { return nil }
            return .peer(peer)
        }
    }

    func pinnedEntry(for key: String) -> UIChatListEntry? {
        guard let entry = entries[key]?.entry,
              case .chat(_, _, nil, _, _, _, _, _, _, _, _, _) = entry,
              entry.index.pinningIndex != nil else { return nil }
        return entry
    }

    func item(for key: String, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow) -> ChatListRow? {
        if let item = legacy[key] { return item }
        guard let entry = entries[key] else { return nil }
        let item = makeItem(entry)
        _ = item.makeSize(view.frame.width, oldWidth: 0)
        return item
    }

    var isAtTop: Bool {
        guard let list = scrollElement() else { return true }
        return list.scrollOffset.y <= 0
    }

    func scrollToTop(animated: Bool = true) {
        guard let loomView = screen.loomView, let list = scrollElement() else { return }
        loomView.scroll(list, toOffset: 0, animated: animated)
    }

    func scroll(by dy: CGFloat) {
        guard let loomView = screen.loomView, let list = scrollElement() else { return }
        loomView.scroll(list, by: dy)
    }

    #if DEBUG
    func storyLabListGeometry() -> StoryRevealLabListGeometry? {
        guard let loomView = screen.loomView, let list = scrollElement() else { return nil }
        let visual = loomView.visualScrollOffset(of: list)
        let visualOffset = visual.y

        func visualFrame(_ layer: CALayer) -> CGRect {
            if let presented = layer.presentation(), let root = loomView.layer?.presentation() {
                return presented.convert(presented.bounds, to: root)
            }
            return layer.convert(layer.bounds, to: loomView.layer)
        }

        let firstRowTop = order.lazy.compactMap { key -> CGFloat? in
            guard self.isChatRow(key), let row = loomView.element(id: key), row.rendered else { return nil }
            let frame = loomView.rect(of: row)
            guard frame.intersects(loomView.bounds) else { return nil }
            let layer = row.renderObject as? CALayer
            let rowShift = layer.flatMap { layer in layer.presentation().map { $0.frame.minY - layer.frame.minY } } ?? 0
            return frame.minY + rowShift + list.scrollOffset.y - visualOffset
        }.first

        var archiveRing: CALayer?
        var archiveAvatar: CALayer?
        loomView.element(id: "avatar-\(ChatListLoomRows.key(.groupId(.archive)))")?.forEachDescendant { element in
            if element.style.image.hasPrefix(ChatListLoomRows.ringPrefix) {
                archiveRing = element.renderObject as? CALayer
            } else if element.style.image.hasPrefix(ChatListLoomRows.archiveLottiePrefix) {
                archiveAvatar = element.renderObject as? CALayer
            }
        }
        let archiveAvatarError: CGFloat?
        if let archiveAvatar, let archiveRing {
            archiveAvatarError = abs(visualFrame(archiveAvatar).midY - visualFrame(archiveRing).midY)
        } else {
            archiveAvatarError = nil
        }
        return StoryRevealLabListGeometry(offset: list.scrollOffset.y, visualOffset: visualOffset, horizontalOffset: visual.x, spaceHeight: loomView.element(id: "space")?.frame.height ?? 0, firstRowTop: firstRowTop, archiveAvatarError: archiveAvatarError)
    }

    #endif

    private func scrollElement() -> Element? {
        screen.loomView?.firstScroll()
    }

    private var hideSettle: DispatchWorkItem?
    private var hideContent: Bool?
    private var hideSwiping = false
    private var swipeSettledAt: CFAbsoluteTime = 0

    private func beginHideFlip(collapse: Bool) {
        guard hideSettle == nil, !hideSwiping, CFAbsoluteTimeGetCurrent() - swipeSettledAt > 1 else { return }
        screen.set("hideAnimated", .bool(false))
        screen.set("hideFlip", .bool(!collapse))
        screen.set("hideProgress", .double(collapse ? 1 : 0))
        afterRender(attempts: 10) { [weak self] in
            self?.setHideProgress(collapse ? 0 : 1, settle: true)
        }
    }

    private func afterRender(attempts: Int, _ block: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if attempts > 0, self.screen.loomView?.hasPendingUpdate == true {
                self.afterRender(attempts: attempts - 1, block)
            } else {
                block()
            }
        }
    }

    private var litFill = ""

    func setHideProgress(_ progress: CGFloat, settle: Bool) {
        hideSettle?.cancel()
        hideSettle = nil
        hideSwiping = !settle
        if settle { swipeSettledAt = CFAbsoluteTimeGetCurrent() }
        screen.set("hideAnimated", .bool(settle))
        screen.set("hideProgress", .double(Double(max(0, min(1, progress)))))
        guard settle else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.hideSettle = nil
            self?.screen.set("hideAnimated", .bool(false))
            self?.screen.set("hideFlip", .bool(false))
            self?.screen.set("hideProgress", .double(-1))
        }
        hideSettle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func setSpace(height: CGFloat, animated: Bool = false) {
        guard abs(spaceHeight - height) > 0.01 else { return }
        spaceHeight = height
        screen.set("spaceHeight", .double(Double(height)))
        guard let loomView = screen.loomView else { return }
        loomView.scrollerInsets = NSEdgeInsets(top: height, left: 0, bottom: 0, right: 0)
        guard hasStorySpace else { return }
        let structuralAnimation = loomView.structuralAnimation
        if !animated { loomView.structuralAnimation = 0 }
        defer { loomView.structuralAnimation = structuralAnimation }
        if let scroll = loomView.firstScroll() {
            loomView.updateNow(preservingScrollOffsetOf: scroll)
        } else {
            loomView.updateNow()
        }
    }

    func setBottomInset(_ height: CGFloat) {
        guard screen.containerContentInsets.bottom != height else { return }
        if let loomView = screen.loomView {
            setViewportHeight(loomView.bounds.height - height)
        }
        screen.updateContainerContentInsets(NSEdgeInsets(top: 0, left: 0, bottom: height, right: 0), transition: .immediate)
    }

    private func publishAuctionText() {
        let item = legacy[ChatListLoomRows.key(.auction)] as? ChatListAuctionInfoItem
        guard auctionStatusItem !== item else { return }
        auctionStatusItem = item
        let spans: [Value]
        if let item, let layout = item.statusLayout {
            let generation = hostText.register("chatListAuction", layout.withFixedColors())
            spans = [LoomHostText.span(id: "chatListAuction", generation: generation, text: item.status.string)]
        } else {
            hostText.unregister("chatListAuction")
            spans = []
        }
        screen.set("auctionStatus", .list(spans))
        let button: Value
        if let item, let layout = item.buttonTitleLayout {
            let generation = hostText.register("chatListAuctionButton", layout.withFixedColors())
            button = .record(["spans": LoomHostText.spans(id: "chatListAuctionButton", generation: generation, text: item.buttonTitle.string), "width": .double(layout.size.width), "height": .double(layout.size.height)])
        } else {
            hostText.unregister("chatListAuctionButton")
            button = .null
        }
        screen.set("auctionButton", button)
        let title: [Value]
        if let item, let layout = item.titleLayout {
            let generation = hostText.register("chatListAuctionTitle", layout.withFixedColors())
            title = [LoomHostText.span(id: "chatListAuctionTitle", generation: generation, text: item.title.string)]
        } else {
            hostText.unregister("chatListAuctionTitle")
            title = []
        }
        screen.set("auctionTitle", .list(title))
    }

    private func publishSessionCard() {
        let item = legacy[ChatListLoomRows.key(.suspicious)]
        let width = screen.loomView?.bounds.width ?? 0
        if let record = sessionCard.update(item: item, viewport: width, scale: context.window.backingScaleFactor, appearance: appAppearance) {
            screen.set("sessionCard", record)
        }
    }

    private func publishBirthdayBanner() {
        guard let item = legacy[ChatListLoomRows.key(.birthdays)], let notice = item as? ChatListBirthdayNotice else {
            guard birthdayBanner != nil else { return }
            birthdayBanner = nil
            hostText.unregister(ChatListBirthdayCaptions.titleKey)
            hostText.unregister(ChatListBirthdayCaptions.infoKey)
            screen.set("birthdayBanner", .null)
            return
        }
        let viewport = screen.loomView?.bounds.width ?? 0
        let width = viewport.isFinite && viewport > 0 ? viewport : item.oldWidth
        if let birthdayBanner, birthdayBanner.item === item, birthdayBanner.width == width { return }
        let captions = (width == item.oldWidth ? notice.birthdayLayout : nil) ?? notice.birthdayCaptions.measure(width: width)
        birthdayBanner = (item, width, captions.height)
        screen.set("birthdayBanner", captions.registration(in: hostText))
    }

    private func publishGraceBanner() {
        let titleKey = "chatListGraceTitle"
        let infoKey = "chatListGraceInfo"
        guard let item = legacy[ChatListLoomRows.key(.grace)] as? ChatListGraceRowItem else {
            guard graceBanner != nil else { return }
            graceBanner = nil
            hostText.unregister(titleKey)
            hostText.unregister(infoKey)
            screen.set("graceBanner", .null)
            return
        }
        let viewport = screen.loomView?.bounds.width ?? 0
        let width = viewport.isFinite && viewport > 0 ? viewport : item.oldWidth
        if let graceBanner, graceBanner.item === item, graceBanner.width == width { return }
        let layout = (width == item.oldWidth ? item.textLayout : nil) ?? item.measureText(width: width)
        graceBanner = (item, width, layout.height)

        func register(_ key: String, layout: ChatListPassiveTextLayout) -> Value {
            var fields: [String: Value] = ["text": .string(layout.text)]
            if let host = layout.host {
                fields["host"] = .string(key)
                fields["gen"] = .int(Int(hostText.register(key, host.withFixedColors())))
            } else {
                hostText.unregister(key)
            }
            let span = Value.record(fields)
            return .record(["spans": .list([span]), "width": .double(layout.size.width), "height": .double(layout.size.height)])
        }
        screen.set("graceBanner", .record([
            "title": register(titleKey, layout: layout.title),
            "info": register(infoKey, layout: layout.info),
            "height": .double(layout.height),
        ]))
    }

    private func publishTextAction() {
        let titleKey = "chatListTextActionTitle"
        let infoKey = "chatListTextActionInfo"

        func clear() {
            hostText.unregister(titleKey)
            hostText.unregister(infoKey)
            screen.set("textAction", .null)
        }

        guard let item = legacy[ChatListLoomRows.key(.custom)] as? ChatListTextActionRowItem else {
            guard textAction != nil else { return }
            textAction = nil
            clear()
            return
        }
        let viewport = screen.loomView?.bounds.width ?? 0
        let width = viewport.isFinite && viewport > 0 ? viewport : item.oldWidth
        if let textAction, textAction.item === item, textAction.width == width { return }
        let layout = width == item.oldWidth ? item.hostedLayout : item.measureHostedText(width: width)
        textAction = (item, width, layout?.height)
        guard let layout, let title = layout.title.host, let info = layout.info.host else {
            clear()
            return
        }

        func caption(_ layout: LoomHostTextLayout, key: String) -> Value {
            let generation = hostText.register(key, layout.withFixedColors())
            return .record(["spans": LoomHostText.spans(id: key, generation: generation, text: layout.string as String), "width": .double(layout.size.width), "height": .double(layout.size.height)])
        }

        screen.set("textAction", .record([
            "title": caption(title, key: titleKey),
            "info": caption(info, key: infoKey),
            "height": .double(layout.height),
            "label": .string(item.accessibilityLabel ?? ""),
            "value": .string(item.accessibilityValue ?? ""),
        ]))
    }

    private func publishFolderUpdateTitle() {
        let key = "chatListFolderUpdate"
        guard let item = legacy[ChatListLoomRows.key(.sharedFolderUpdated)] as? ChatListFolderUpdatedRowItem else {
            guard folderUpdate != nil else { return }
            folderUpdate = nil
            hostText.unregister(key)
            screen.set("folderUpdateTitle", .null)
            return
        }
        let viewport = screen.loomView?.bounds.width ?? 0
        let width = viewport.isFinite && viewport > 0 ? viewport : item.oldWidth
        if let folderUpdate, folderUpdate.item === item, folderUpdate.width == width { return }
        let layout = width == item.oldWidth ? item.titleLayout : item.measureTitle(width: width).1
        folderUpdate = (item, width, layout.map { $0.size.height + 20 })
        guard let layout else {
            hostText.unregister(key)
            screen.set("folderUpdateTitle", .null)
            return
        }
        let generation = hostText.register(key, layout.withFixedColors())
        screen.set("folderUpdateTitle", .record([
            "spans": LoomHostText.spans(id: key, generation: generation, text: item.title.string), "width": .double(layout.size.width), "height": .double(layout.size.height),
        ]))
    }

    private func publishDeprecatedNotice() {
        guard let item = legacy[ChatListLoomRows.key(.systemDeprecated)] as? ChatListSystemDeprecatedItem else {
            guard deprecatedNotice != nil else { return }
            deprecatedNotice = nil
            hostText.unregister(ChatListSystemDeprecatedItem.titleKey)
            hostText.unregister(ChatListSystemDeprecatedItem.infoKey)
            screen.set("deprecatedNotice", .null)
            return
        }
        let viewport = screen.loomView?.bounds.width ?? 0
        let width = viewport.isFinite && viewport > 0 ? viewport : item.oldWidth
        if let deprecatedNotice, deprecatedNotice.item === item, deprecatedNotice.width == width { return }
        let captions = item.loomCaptions(width: width, registry: hostText)
        deprecatedNotice = (item, width, captions.height)
        screen.set("deprecatedNotice", captions.value)
    }

    private func updateStateCaptions(appearance: TelegramPresentationTheme = theme) {
        let row = legacy[ChatListLoomRows.key(.empty)] as? ChatListEmptyRowItem
        let width = screen.loomView?.bounds.width ?? 0
        screen.set("viewportWidth", .double(width))
        let forumTitles = row.flatMap { row -> (create: String, disable: String)? in
            guard ChatListChromeLoomLibrary.showsEmptyForumActions(mode: row.mode, layout: row.layoutState, peer: row.peer) else { return nil }
            return (L.chatList.emptyCreateTopic, L.chatList.emptyDisableForum)
        }
        let forumActions = emptyForumActions.update(titles: forumTitles, availableWidth: max(0, width - 60), appearance: appearance)
        if publishedEmptyForumActions != forumActions {
            publishedEmptyForumActions = forumActions
            screen.set("emptyForumActions", forumActions ?? .null)
        }
        let text = row.flatMap { row in
            !row.shouldHideContent ? ChatListChromeLoomLibrary.emptyText(filter: row.filter, mode: row.mode) : nil
        }
        let empty = emptyCaption.update(text: text, width: width, appearance: appearance)
        if publishedEmptyCaption != empty {
            publishedEmptyCaption = empty
            screen.set("emptyCaption", empty ?? .null)
        }
        let loading = legacy[ChatListLoomRows.key(.loading)] as? ChatListLoadingRowItem
        let loadingText = loading.flatMap { row in
            row.filter != .allChats && width > 70 ? L.chatList.filterLoading : nil
        }
        let measuredLoading = loadingCaption.update(text: loadingText, width: width, appearance: appearance)
        if publishedLoadingCaption != measuredLoading {
            publishedLoadingCaption = measuredLoading
            screen.set("loadingCaption", measuredLoading ?? .null)
        }
    }

    private func setViewportHeight(_ height: CGFloat) {
        screen.set("viewportHeight", .double(Double(max(0, height))))
    }

    private func scrollEvent(_ event: NSEvent) -> Bool {
        if event.momentumPhase.contains(.began) || event.phase.contains(.began) {
            liveEnd?.cancel()
            liveEnd = nil
        }
        if event.phase.contains(.began), let list = scrollElement() {
            liveStart = list.scrollOffset.y
            liveMax = list.scrollOffset.y
        }
        let consumed = onScrollEvent?(event) ?? false
        if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
            liveEnd?.cancel()
            liveEnd = nil
            liveStart = nil
            onLiveScrollEnd?()
        } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            let work = DispatchWorkItem { [weak self] in
                self?.liveEnd = nil
                self?.liveStart = nil
                self?.onLiveScrollEnd?()
            }
            liveEnd = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        }
        return consumed
    }

    private func configureScrollPrefetch(_ loomView: LoomView) {
        let defersPreparation = order.count >= Self.deferredPreparationMinimum
        loomView.lazyViewportPadding = defersPreparation ? 0 : 0.25
        loomView.renderMargins = (create: defersPreparation ? 0 : 140, keep: 140)
        loomView.lazyKeep = defersPreparation ? 4 : 10
    }

    private func observeScrollIfNeeded() {
        guard screenResources.scrollObserver == nil, let loomView = screen.loomView else { return }
        setViewportHeight(loomView.bounds.height - screen.containerContentInsets.bottom)
        loomView.postsFrameChangedNotifications = true
        screenResources.viewportObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: loomView, queue: .main) { [weak self, weak loomView] _ in
            guard let self, let loomView else { return }
            self.setViewportHeight(loomView.bounds.height - self.screen.containerContentInsets.bottom)
            self.publishFolderUpdateTitle()
            self.publishDeprecatedNotice()
            self.publishTextAction()
            self.publishBirthdayBanner()
            self.publishGraceBanner()
            self.publishSessionCard()
            self.updateStateCaptions()
        }
        loomView.plugin(ChatListFolderLoomPointer.self)?.candidate = { [weak self, weak loomView] point in
            guard let self, let loomView,
                  let avatar = loomView.deepestElement(at: point, where: { $0.style.id.hasPrefix("avatar-") }),
                  let surface = ChatListFolderLoomSurface(view: loomView, element: avatar) else { return nil }
            let key = String(avatar.style.id.dropFirst("avatar-".count))
            var cachedEntry: AppearanceWrapperEntry<UIChatListEntry>?
            var cachedItem: ChatListRowItem?
            let item: () -> ChatListRowItem? = { [weak self] in
                guard let self, let makeItem = self.makeItem else { return nil }
                let current: ChatListRowItem?
                if let legacy = self.legacy[key] {
                    current = legacy as? ChatListRowItem
                } else if let entry = self.entries[key] {
                    if cachedEntry !== entry {
                        cachedEntry = entry
                        cachedItem = self.item(for: key, makeItem: makeItem) as? ChatListRowItem
                    }
                    current = cachedItem
                } else { return nil }
                guard let item = current, case .chat = item.mode, !item.isGroup, !item.isAd, !item.isSecret, !item.hideContent,
                      !item.context.isFrozen, !self.isHiddenRow(key), item.peer?.id.namespace != Namespaces.Peer.SecretChat else { return nil }
                return item
            }
            guard item() != nil else { return nil }
            let decorations = loomView.elements(where: { $0.style.id.hasPrefix("folder-drag-mark-") && $0.style.id.hasSuffix("-" + key) }).compactMap {
                ChatListFolderLoomSurface(view: loomView, element: $0)
            }
            return ChatListFolderLoomPointer.Candidate(avatar: surface, decorations: decorations, eligible: { [weak loomView] in
                loomView?.window != nil && item() != nil
            }, begin: { [weak loomView] event, candidate in
                guard let loomView, let item = item(), let peer = item.peer, let frame = candidate.avatar.frame,
                      let presentation = ChatListFolderDragPresentation(origin: candidate.avatar, decorations: candidate.decorations, shadowColor: theme.colors.text.withAlphaComponent(0.25), backgroundColor: theme.colors.background.withAlphaComponent(0)) else { return nil }
                let source = ChatListFolderDragSource(context: item.context, peer: peer, validSurface: { [weak loomView] in
                    guard let loomView, loomView.window != nil, !loomView.isRevealActive, !loomView.isReordering else { return false }
                    return candidate.avatar.visibleFrame != nil && candidate.eligible()
                })
                source.presentation = presentation
                let pasteboard = NSPasteboardItem()
                pasteboard.setString(source.token, forType: ChatListFolderDrop.pasteboardType)
                let dragging = NSDraggingItem(pasteboardWriter: pasteboard)
                let inset: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 8 : 11
                dragging.setDraggingFrame(frame.insetBy(dx: -inset, dy: -inset), contents: presentation.draggingImage)
                presentation.lift()
                let session = loomView.beginDraggingSession(with: [dragging], event: event, source: source)
                session.animatesToStartingPositionsOnCancelOrFail = false
                return ChatListFolderLoomPointer.Session(cancel: { source.consume() }, isPresenting: { presentation.isPresenting })
            })
        }
        loomView.peerDropTargets = { [weak self] point in
            self?.peerDropTarget(atWindowPoint: point)
        }
        loomView.lazyMargin = 0.25
        loomView.coalescesListScrollUpdates = true
        loomView.fadesOffscreenListMoves = true
        loomView.listMoveBackdrop = "card"
        loomView.rigidListRows = true
        let graceId = ChatListLoomRows.key(.grace)
        let sessionId = ChatListLoomRows.key(.suspicious)
        let deprecatedId = ChatListLoomRows.key(.systemDeprecated)
        let birthdayId = ChatListLoomRows.key(.birthdays)
        loomView.fractionalLayerFrameIDs = [birthdayId + "-card", birthdayId + "-open", birthdayId + "-close"]
        let textActionKey = ChatListLoomRows.key(.custom)
        loomView.preservesPointerFocus = { [weak self, weak loomView] point in
            let hasHostedAction = self?.textAction?.height != nil
            return loomView?.deepestElement(at: point, where: { element in
                element.style.id == graceId || element.style.id == sessionId || element.style.id == deprecatedId ||
                    element.style.id == birthdayId || element.style.id == "empty-text" || element.style.id == "loading-text" ||
                    element.style.id.hasPrefix("topic-preview-") || element.style.id.hasPrefix("mini-app-") ||
                    (hasHostedAction && element.style.id == textActionKey)
            }) != nil
        }
        let bannerTargets = [graceId + "-card", graceId + "-close", textActionKey + "-card", textActionKey + "-close", sessionId + "-accept", sessionId + "-revoke", deprecatedId, birthdayId + "-open", birthdayId + "-close"]
        loomView.requiresTopmostPressTarget = {
            bannerTargets.contains($0.style.id) || $0.style.id.hasPrefix("topic-preview-") || $0.style.id.hasPrefix("mini-app-")
        }
        loomView.usesWindowPointerForPressTarget = loomView.requiresTopmostPressTarget
        loomView.usesAccessibilityRowProxy = { [weak self] element in
            element.style.id == graceId || element.style.id == sessionId || element.style.id == birthdayId ||
                (self?.textAction?.height != nil && element.style.id == textActionKey)
        }
        loomView.accessibilityRowProxyPolicy = { [weak self, weak loomView] in
            guard let self, let loomView, let item = self.legacy[sessionId] else { return (sessionId, false, nil) }
            let includes = ChatListSessionCard.isInsideAccessibilityRowWindow(id: sessionId, order: self.order, in: loomView) {
                self.entries[$0] != nil
            }
            return (sessionId, includes, item)
        }
        loomView.runtime.rowHeightHint = { [weak self] _, item in
            guard case let .record(record) = item, let kind = record["kind"]?.asString,
                  kind != "space", kind != "empty", kind != "loading", let height = record["height"]?.asDouble else { return nil }
            if kind == "graceBanner", let height = self?.graceBanner?.height { return height }
            if kind == "deprecated", let height = self?.deprecatedNotice?.height { return height }
            if kind == "birthday", let height = self?.birthdayBanner?.height { return height }
            if record["folderUpdate"]?.isTruthy == true, let height = self?.folderUpdate?.height { return height }
            if record["id"]?.text == ChatListLoomRows.key(.custom), let height = self?.textAction?.height { return height }
            return CGFloat(height)
        }
        loomView.scrollerInsets = NSEdgeInsets(top: spaceHeight, left: 0, bottom: 0, right: 0)
        loomView.requiresHorizontalRevealStart = true
        loomView.onClaimedRevealScroll = { [weak self] event in _ = self?.onScrollEvent?(event) }
        loomView.revealScrollInverted = { System.isScrollInverted }
        loomView.makeRevealIcon = ChatListLoomRevealIcon.make
        loomView.onRevealChange = { [weak self] id in
            self?.screen.set("revealing", .string(id ?? ""))
        }
        loomView.shouldScroll = { [weak self] event in
            if self?.context.window.inLiveSwiping == true { return false }
            return !(self?.scrollEvent(event) ?? false)
        }
        refreshPluginBadges()
        screenResources.scrollObserver = loomView.addScrollObserver { [weak self] element in
            guard let self else { return }
            let y = element.scrollOffset.y
            let previous = self.lastScrollY
            self.lastScrollY = y
            if let previous, previous != y { self.closeIdleReveal() }
            let height = element.frame.height
            if height > 0 { self.updateWindow(height: height, nearTop: y <= height * 0.5) }
            if height > 0 { self.onScrolledAway?(y > height) }
            if y > StoryRevealModel.scrolledAwayOffset { self.onScrolled?() }
            if self.liveStart != nil { self.updateAutohide(element) }
            if let previous, y < previous, y < Self.loadDistance { self.requestTopIfNeeded() }
        }
    }

    func refreshPluginBadges() {
        screenResources.pluginBadges = nil
        guard ChatListPluginHooks.hasBadges?(context) == true, let view = screen.loomView else { return }
        screenResources.pluginBadges = ChatListPluginBadges(view: view) { [weak self] id in
            guard let self, let entry = self.entries[id]?.entry,
                  case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry else { return nil }
            return ChatListPluginHooks.badge?(self.context, item.renderedPeer.peerId)
        }
    }

    private func requestTopIfNeeded() {
        guard onLoadMore != nil else { return }
        let now = CACurrentMediaTime()
        guard now - lastTopRequest >= 0.05 else { return }
        lastTopRequest = now
        loadMore(.top)
    }

    var loadBlockedUntil: (() -> CFTimeInterval?)?
    private var loadRetry: DispatchWorkItem?

    func loadMore(_ direction: ScrollDirection) {
        guard onLoadMore != nil else { return }
        loadRetry?.cancel()
        let now = CACurrentMediaTime()
        let remaining = (loadBlockedUntil?() ?? now) - now
        let renderDelay = screen.loomView?.hasPendingUpdate == true ? 1.0 / 120.0 : 0
        let delay = max(renderDelay, remaining > 0 ? remaining + 0.01 : 0)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.loadRetry = nil
            if self.screen.loomView?.hasPendingUpdate == true {
                self.loadMore(direction)
                return
            }
            guard self.wantsMore(direction) else { return }
            let now = CACurrentMediaTime()
            if let until = self.loadBlockedUntil?(), until > now {
                self.loadMore(direction)
                return
            }
            if direction == .top { self.topRequestedAt = now }
            self.onLoadMore?(direction)
        }
        loadRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func wantsMore(_ direction: ScrollDirection) -> Bool {
        guard let list = scrollElement(), direction != .none else { return false }
        if direction == .top { return list.scrollOffset.y < ChatListLoomBody.loadDistance }
        return list.scrollOffset.y + list.frame.height > list.contentSize.height - list.contentInsetBottom - ChatListLoomBody.loadDistance
    }

    private func holdForTopPage(previous: String?, first: String?) -> LoomView.LoomScrollPosition? {
        guard let requested = topRequestedAt else { return nil }
        guard CACurrentMediaTime() - requested < 2 else {
            topRequestedAt = nil
            return nil
        }
        guard let first, let previous, first != previous else { return nil }
        topRequestedAt = nil
        guard let loomView = screen.loomView, let list = scrollElement(), list.scrollOffset.y <= 0.5,
              let row = loomView.element(id: previous), let bottom = rowBottom(row, in: list) else { return nil }
        return LoomView.LoomScrollPosition(key: .string(previous), offset: bottom - row.frame.height - list.scrollOffset.y)
    }

    private func updateAutohide(_ list: Element) {
        guard let start = liveStart, let autohide else { return }
        let y = list.scrollOffset.y
        liveMax = max(liveMax, y)
        if autohide.hidden {
            if y < -10, start <= 0, liveMax <= ChatListLoomRows.rowHeight / 2,
               pendingAutohideReveal != autohide.key, let onAutohide {
                pendingAutohideReveal = autohide.key
                liveMax = y
                onAutohide(autohide, false)
            }
        } else if autohide.untilOverscroll, y > 0,
                  let row = screen.loomView?.element(id: autohide.key),
                  let bottom = rowBottom(row, in: list), y >= bottom {
            liveStart = nil
            if row.frame.height > 1 {
                collapseShift = (autohide.key, row.frame.height - 1)
            }
            onAutohide?(autohide, true)
        }
    }

    private func takeAutohideCollapse(_ next: ChatListLoomRows.Autohide?, in loomView: LoomView?) -> AutohideCollapse? {
        guard let shift = collapseShift else { return nil }
        guard next?.key == shift.key, next?.untilOverscroll == true else {
            collapseShift = nil
            return nil
        }
        guard next?.hidden == true else { return nil }
        collapseShift = nil
        guard let loomView, let list = scrollElement() else { return nil }
        let position = loomView.scrollPosition().flatMap { $0.key.asString == shift.key ? nil : $0 }
        return AutohideCollapse(position: position, offset: max(0, list.scrollOffset.y - shift.height))
    }

    private func restoreAutohideCollapse(_ collapse: AutohideCollapse?, in loomView: LoomView?) {
        guard let collapse, let loomView, let list = scrollElement() else { return }
        loomView.scroll(list, toOffset: collapse.offset, animated: false)
    }

    private func isAtContentTop() -> Bool {
        guard let loomView = screen.loomView, let list = scrollElement() else { return false }
        let offset = list.scrollOffset.y
        guard offset > 0.5 else { return false }
        let spaceKey = ChatListLoomRows.key(.space)
        let placeholder = autohide?.hidden == true ? autohide?.key : nil
        guard let key = order.first(where: { $0 != spaceKey && $0 != placeholder }),
              let row = loomView.element(id: key), let bottom = rowBottom(row, in: list) else { return false }
        return offset <= bottom - row.frame.height + 0.5
    }

    private func rowBottom(_ row: Element, in list: Element) -> CGFloat? {
        var y = row.frame.maxY
        var parent = row.layoutParent
        while let current = parent, current !== list {
            y += current.frame.minY
            parent = current.layoutParent
        }
        return parent === list ? y : nil
    }

    private func previewItem(for name: String) -> LoomMediaImages.Item? {
        ChatListLoomRows.previewMediaItem(for: name, account: context.account) { row in
            guard let entry = entries[row], case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry.entry else { return nil }
            return item.messages.map { $0._asMessage() }
        }
    }

    private final class ArchiveAvatarLayer: LoomHostedLayer {
        private static let animationName = "archiveAvatar"
        private static let animationData = Bundle.main.url(forResource: animationName, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        private static let artSize = CGSize(width: 46, height: 46)

        let layer = CALayer()
        private let art = CALayer()
        private let isVisibleArchive: Bool
        private var player: AnimationPlayerContext?
        private var color: NSColor?
        private var backingScale: Int?
        private var animationRequested = false
        private var request = 0

        init(name: String) {
            isVisibleArchive = name.dropFirst(ChatListLoomRows.archiveLottiePrefix.count) == "1"
            layer.masksToBounds = true
            layer.addSublayer(art)
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
            layer.cornerRadius = min(size.width, size.height) / 2
            art.frame = CGRect(x: ((size.width - Self.artSize.width) / 2).rounded(), y: ((size.height - Self.artSize.height) / 2).rounded(), width: Self.artSize.width, height: Self.artSize.height)

            let requested = element.style.value == 1
            let play = requested && !animationRequested
            animationRequested = requested
            let palette = theme.colors
            let shown = palette.isDark && palette.parent.isMonochrome ? palette.revealAction_neutral2_background : palette.revealAction_accent_background
            let color = isVisibleArchive ? shown : palette.grayForeground
            let backingScale = max(1, Int(scale.rounded()))
            guard color != self.color || backingScale != self.backingScale || play else { return }
            self.color = color
            self.backingScale = backingScale
            layer.backgroundColor = color.cgColor
            art.contentsScale = scale
            guard let data = Self.animationData else { return }
            request += 1
            let generation = request
            let key = LottieAnimationEntryKey(key: .bundle(Self.animationName), size: Self.artSize, backingScale: backingScale)
            let colors = [LottieColor(keyPath: "box2.box2.Fill 1", color: color.usingColorSpace(.deviceRGB) ?? color)]
            let policy: LottiePlayPolicy = play ? .toEnd(from: 1) : .framesCount(1)
            let animation = LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: policy, colors: colors, runOnQueue: .mainQueue())
            player = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
                let image = frame.image
                DispatchQueue.main.async {
                    guard let self, self.request == generation else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.art.contents = image
                    CATransaction.commit()
                }
            }, release: {}, updateState: { _ in })
        }
    }

    final class TopicIconLayer: LoomHostedLayer {
        static let prefix = "chatlist-topic:"
        private let content = CALayer()
        private let context: any AccountContextProtocol
        private var icon: InlineStickerItemLayer?
        private var name = ""
        private weak var host: NSView?

        init(context: any AccountContextProtocol) {
            self.context = context
            content.masksToBounds = false
        }

        var layer: CALayer { content }

        static func parse(_ name: String) -> (active: Bool, fileId: Int64, color: Int32, general: Bool, title: String)? {
            let rest = name.dropFirst(prefix.count)
            guard rest.count > 2 else { return nil }
            let parts = rest.dropFirst(2).split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let fileId = Int64(parts[0]), let color = Int32(parts[1]) else { return nil }
            return (rest.hasPrefix("1"), fileId, color, parts[2] == "1", String(parts[3]))
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
            let name = element.style.image
            let side = TopicIconLayer.renderSize(size)
            if name != self.name || icon?.size != side {
                self.name = name
                icon?.removeFromSuperlayer()
                icon = nil
                guard let spec = TopicIconLayer.parse(name) else { return }
                let next: InlineStickerItemLayer
                if spec.fileId != 0 {
                    next = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: spec.fileId, file: nil, emoji: ""), size: side, playPolicy: .framesCount(1), textColor: spec.active ? theme.colors.listSelectionText : theme.colors.accent)
                } else {
                    next = InlineStickerItemLayer(account: context.account, file: ForumUI.makeIconFile(title: spec.title, iconColor: spec.color, isGeneral: spec.general), size: side, playPolicy: .framesCount(1))
                }
                next.superview = host
                next.isPlayable = host != nil
                content.addSublayer(next)
                icon = next
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            icon?.frame = CGRect(origin: .zero, size: size)
            CATransaction.commit()
        }

        static func renderSize(_ slot: CGSize) -> NSSize {
            slot.width < 20 ? NSMakeSize(20, 20) : NSMakeSize(30, 30)
        }

        func hosted(in view: NSView?) {
            host = view
            icon?.superview = view
            icon?.isPlayable = view != nil
        }
    }

    private final class StackLayer: LoomHostedLayer {
        private let content = CALayer()
        private let stack = CALayer()
        private var palette: AnyObject?

        init() {
            content.masksToBounds = false
            stack.contentsGravity = .resize
            content.addSublayer(stack)
        }

        var layer: CALayer { content }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stack.contentsScale = scale
            if palette !== theme.colors {
                palette = theme.colors
                stack.contents = NSImage(named: "Icon_Community_AvatarStack")?.precomposed()
            }
            let card = ChatListLoomRows.communityStackCard
            let width = card.width > 0 ? size.width / card.width : size.width
            let height = card.height > 0 ? size.height / card.height : size.height
            stack.frame = CGRect(x: size.width / 2 - width / 2, y: size.height / 2 - height / 2, width: width, height: height)
            CATransaction.commit()
        }
    }

}

extension ChatListLoomBody: StoryRevealBody {
    var hasStorySpace: Bool { order.contains("space") }

    var revealOffset: CGFloat { scrollElement()?.scrollOffset.y ?? 0 }

    var revealLimit: CGFloat {
        guard let list = scrollElement() else { return 0 }
        return max(0, list.contentSize.height - list.frame.height)
    }

    func revealScroll(to y: CGFloat) {
        guard let loomView = screen.loomView, let list = scrollElement() else { return }
        loomView.scroll(list, toOffset: y, animated: false)
    }
}
