import Cocoa
import FoundationUtils
import LoomAppKit; import ColorEquality; import Colors
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InlineStickerLayer
import TelegramTheme
import TelegramUtils
import InputDataUI
import LottiePlayer
import TelegramMediaImages
import TelegramMedia

import LoomCore
import LoomTelegramAPI
import LoomTelegram
import LoomUI

public struct ChatListDropTarget {
    public enum Item { case peer(Peer), message(Message, chat: Peer) }
    public let item: Item, rect: NSRect, cornerRadius: CGFloat
    private final class Box { let resolve: (NSPoint) -> ChatListDropTarget?; init(_ resolve: @escaping (NSPoint) -> ChatListDropTarget?) { self.resolve = resolve } }
    private static let resolvers = NSMapTable<LoomView, AnyObject>.weakToStrongObjects()
    static func register(_ view: LoomView, _ resolve: @escaping (NSPoint) -> ChatListDropTarget?) { resolvers.setObject(Box(resolve), forKey: view) }
    public static func resolve(in window: NSWindow, atWindowPoint point: NSPoint) -> ChatListDropTarget? {
        guard let content = window.contentView, let frame = content.superview else { return nil }
        var current = content.hitTest(frame.convert(point, from: nil))
        while let view = current {
            if let loom = view as? LoomView, let box = resolvers.object(forKey: loom) as? Box, let target = box.resolve(point) { return target }
            current = view.superview
        }
        return nil
    }
}

extension LoomView {
    func chatListDropTarget(atWindowPoint point: NSPoint, insets: NSEdgeInsets = NSEdgeInsets(top: 1, left: 2, bottom: 1, right: 2), cornerRadius: CGFloat = 6, item: (String) -> ChatListDropTarget.Item?) -> ChatListDropTarget? {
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
        return ChatListDropTarget(item: target, rect: convert(rect, to: nil), cornerRadius: cornerRadius)
    }
}

final class ChatListLoomBody {
    private final class MainThreadRelease {
        var value: ScreenResources?

        init(_ value: ScreenResources?) {
            self.value = value
        }
    }

    private final class ScreenResources {
        let screen: LoomScreenController
        let avatars: any LoomPeerAvatarSource
        let rowMenu = ChatListRowLoomMenu()
        var refreshTimer: Foundation.Timer?
        var refreshTime: Double?
        var backingObserver: NSObjectProtocol?
        var viewportObserver: NSObjectProtocol?
        var skinObserver: NSObjectProtocol?
        var liteObserver: NSObjectProtocol?
        var scrollObserver: Int?
        var pluginBadges: ChatListPluginBadges?

        init(screen: LoomScreenController, avatars: any LoomPeerAvatarSource) {
            self.screen = screen
            self.avatars = avatars
        }

        deinit {
            refreshTimer?.invalidate()
            if let backingObserver { NotificationCenter.default.removeObserver(backingObserver) }
            if let viewportObserver { NotificationCenter.default.removeObserver(viewportObserver) }
            if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) }
            if let liteObserver { NotificationCenter.default.removeObserver(liteObserver) }
            if let scrollObserver { screen.loomView?.removeScrollObserver(scrollObserver) }
        }
    }

    final class Preparation {
        struct Update {
            var rows: ChatListLoomRows.Prepared
            let folderId: Int32
            let pagingSnapshot: ChatListPagingSnapshot?
            let width: CGFloat
            var animated: Bool
            var scrollToTop: Bool?
        }

        private let context: any AccountContextProtocol
        private let groupId: EngineChatList.Group
        private var lastInput: (entries: [AppearanceWrapperEntry<UIChatListEntry>], width: CGFloat, folderId: Int32, pagingSnapshot: ChatListPagingSnapshot?)?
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
            prepare(input.entries, width: input.width, folderId: input.folderId, pagingSnapshot: input.pagingSnapshot, deferring: false, animated: false, scrollToTop: scrollToTop, makeItem: makeItem)
        }

        func prepare(_ entries: [AppearanceWrapperEntry<UIChatListEntry>], width: CGFloat, folderId: Int32 = ChatListFilter.allChats.folderSharingId, pagingSnapshot: ChatListPagingSnapshot? = nil, deferring: Bool = true, animated: Bool = true, scrollToTop: Bool? = nil, makeItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow) {
            lastInput = (entries, width, folderId, pagingSnapshot)
            let window = firstWindow.with { $0 }
            let useOps = ChatListLoomBody.useListOps
            let result: ChatListLoomRows.Prepared
            if useOps && opsSynced.with({ $0 }) && !prepared.with({ $0.map { $0.rows.delta == nil } ?? false }) {
                result = ChatListLoomRows.prepareOps(entries, cache: cache, width: width, groupId: groupId, context: context, makeItem: makeItem)
            } else {
                let deferred = deferring && entries.count >= ChatListLoomBody.deferredPreparationMinimum && window > 0 && ChatListLoomRows.deferrable(entries, cache: cache, window: window)
                result = ChatListLoomRows.prepare(entries, cache: cache, width: width, groupId: groupId, context: context, window: deferred ? window : .max, makeItem: makeItem, seedOps: useOps)
            }
            _ = prepared.modify { pending in
                var update = Update(rows: result, folderId: folderId, pagingSnapshot: pagingSnapshot, width: width, animated: animated && (pending?.animated ?? true), scrollToTop: scrollToTop ?? pending?.scrollToTop)
                guard let previous = pending?.rows else { return update }
                if var prevDelta = previous.delta, let nextDelta = result.delta {
                    prevDelta.append(nextDelta)
                    update.rows = ChatListLoomRows.Prepared(head: [], pinned: [], rest: [], pinnedKeys: [], entries: [:], legacy: [:], peers: previous.peers + result.peers, keys: [], preload: [], refreshAt: result.refreshAt, pending: false, hideContent: result.hideContent, autohide: result.autohide, delta: prevDelta)
                } else if !previous.peers.isEmpty {
                    update.rows = ChatListLoomRows.Prepared(head: result.head, pinned: result.pinned, rest: result.rest, pinnedKeys: result.pinnedKeys, entries: result.entries, legacy: result.legacy, peers: previous.peers + result.peers, keys: result.keys, preload: result.preload, refreshAt: result.refreshAt, pending: result.pending, hideContent: result.hideContent, autohide: result.autohide, delta: result.delta)
                }
                return update
            }
        }
    }

    private var screenResources: ScreenResources!
    var rowActions: ChatListRowActions?
    var screen: LoomScreenController { screenResources.screen }
    var rowMenu: ChatListRowLoomMenu { screenResources.rowMenu }
    private var avatars: any LoomPeerAvatarSource { screenResources.avatars }
    let preparation: Preparation
    private var cache: ChatListLoomRows.Cache { preparation.cache }
    private let context: any AccountContextProtocol
    var makeItem: ((AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow)?
    private var update: ((Value) -> Void)?
    private var hasPublishedChatRows = false
    private var sawLoadingRows = false

    private var fillPending = false
    private var fillActive = false
    private var fillDeadline: TimeInterval = 0
    private var fillWork: DispatchWorkItem?

    private func startFirstFill() {
        fillActive = true
        screen.set("filling", .bool(true))
        _ = screen.handle("beginFill")
        fillPending = true
        fillDeadline = ProcessInfo.processInfo.systemUptime + 2.0
        scheduleFillReveal()
    }

    private func scheduleFillReveal() {
        fillWork?.cancel()
        let delay = max(0, min(0.6, fillDeadline - ProcessInfo.processInfo.systemUptime))
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.fillPending else { return }
            self.fillPending = false
            _ = self.screen.handle("revealFill")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.fillActive = false
                self?.screen.set("filling", .bool(false))
            }
        }
        fillWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    private var current: Value = .record(["head": .list([]), "pinned": .list([]), "rest": .list([])])
    private(set) var pinnedKeys: [String] = []
    var onReorder: ((String, String, Bool) -> LoomDialogWindow.Move?)?
    private(set) var entries: [String: AppearanceWrapperEntry<UIChatListEntry>] = [:]
    private(set) var legacy: [String: ChatListRow] = [:]
    private(set) var selectedKey: String?
    private var navigationEntryId: UIChatListEntryId?
    private(set) var shownPagingSnapshot: ChatListPagingSnapshot?
    private var shownFolderId = ChatListFilter.allChats.folderSharingId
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
    var onDrop: ((String, [String], String) -> Void)?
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
            ChatListLoomRows.applyRowTheme(&context.theme, presentation: theme)
            return context
        }
        ChatListFolderLoomPointer.register()
        guard let screen = try? LoomScreenController(.bundled(id: "chatlist.list", bundle: .module), environment: environment) else { return nil }
        self.context = context
        let rowImages = ChatListLoomRows.RowImages(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: rowImages, placeholderFont: ChatListLoomRows.avatarFont)
        rowImages.avatars = avatars
        rowImages.stickers = screen.stickerFiles
        self.screenResources = ScreenResources(screen: screen, avatars: avatars)
        self.preparation = Preparation(context: context, groupId: groupId, savedMessages: savedMessages, window: Self.windowRows(viewport: Platform.current.screens.main?.visibleFrame.height ?? 1000))
        rowImages.previewItem = { [weak self] name in self?.previewItem(for: name) }
        screen.account = context
        screen.isEmbeddedPage = true
        screen.images = avatars
        screen.set("smoothText", .bool(context.window.backingScaleFactor == 1))
        screen.set("savedMessages", .bool(savedMessages))
        screen.set("liteAnimations", .bool(context.isLite(.animations)))
        if let tokens = LoomSkinHost.chat?.tokens { screen.set("tokens", tokens) }
        screenResources.skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in
            self?.screen.set("tokens", LoomSkinHost.chat?.tokens ?? .record(LoomRecord()))
        }
        screenResources.liteObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: context.window, queue: .main) { [weak self, weak context] _ in
            guard let context else { return }
            self?.screen.set("liteAnimations", .bool(context.isLite(.animations)))
        }
        screenResources.backingObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: context.window, queue: .main) { [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            self?.screen.set("smoothText", .bool(window.backingScaleFactor == 1))
        }
        let nativeEmoji = ChatListLoomBody.nativeEmoji
        if nativeEmoji {
            avatars.inlineEmoji = { id, size, tint in
                let isStill = id.hasSuffix(":still")
                let fileId = isStill ? String(id.dropLast(6)) : id
                return LoomAnimatedEmoji.make(fileId, size: size, tint: tint, context: context, animated: !isStill)
            }
        }
        let dialogs = screen.hostObject("dialogs") { LoomDialogWindow() }
        dialogs.observe = { [weak self] update in
            guard let self else { return {} }
            self.update = update
            update(self.current == .null ? (self.screen.loomView?.runtime.value(of: "rows") ?? ["head": [], "pinned": [], "rest": []]) : self.current)
            return { [weak self] in self?.update = nil }
        }
        dialogs.page = { [weak self] top in self?.loadMore(top ? .top : .bottom) }
        dialogs.move = { [weak self] from, to in
            guard let self, from != to, self.pinnedKeys.indices.contains(from), self.pinnedKeys.indices.contains(to) else { return nil }
            let reference = self.pinnedKeys[to]
            let moved = self.pinnedKeys.remove(at: from)
            self.pinnedKeys.insert(moved, at: to)
            _ = self.cache.pinnedDirty.swap(true)
            return self.onReorder?(moved, reference, from < to)
        }
        let row: (String) -> ChatListRowItem? = { [weak self] key in
            guard let self, let makeItem = self.makeItem else { return nil }
            return self.item(for: key, makeItem: makeItem) as? ChatListRowItem
        }
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        LoomListCommand.install(libraries) { [weak self] command in
            guard let self else { return }
            switch command {
            case let .menu(id, hover):
                if hover { self.rowMenu.hover(id) } else { self.rowMenu.pick(id) }
            case let .drop(key, files, board): self.onDrop?(key, files, board)
            case let .activate(key, target):
                switch target {
                case .open: self.onOpen?(key)
                case .menu: self.onMenu?(key, self.screen.loomView?.menuEvent ?? Platform.current.input.nativeEvent)
                case .miniApp: row(key)?.openWebApp()
                case .community: row(key)?.openCommunityPreview()
                case .preview:
                    if let item = row(key), item.canPreviewChat { item.previewChat() }
                case .story:
                    guard let item = row(key) else { return }
                    ChatListLoomRows.openStory(item, key: key, view: self.screen.loomView) { [weak self] on in
                        self?.screen.set("storyLoading", .string(on ? key : ""))
                    }
                case .topic:
                    guard let entry = self.entries[key]?.entry,
                          let topic = ChatListLoomRows.fastTrackTopic(in: entry, context: self.context) else { return }
                    ForumUI.open(topic.peerId, addition: false, context: self.context, threadId: topic.threadId)
                }
            }
        }
        let miniAppMenu = ChatListMiniAppMenu()
        screen.onEvent = { [weak self] event, args in
            guard let self, let key = args.first?.asString else { return }
            if event == "copyMiniAppText", let view = self.screen.loomView, let caption = args.last?.asString {
                miniAppMenu.show(key: key, text: caption, in: view)
                return
            }
            if event == "revealAction", let action = args.last?.asString {
                guard let item = row(key) else { return }
                switch action {
                case "topic": item.toggleClosedTopic()
                case "pin": item.togglePinned()
                case "mute": item.toggleMuted()
                case "delete": item.delete()
                case "read": item.toggleUnread()
                case "archive": item.toggleArchive()
                case "hide": item.toggleHideArchive()
                case "collapse": item.collapseOrExpandArchive()
                default: break
                }
                return
            }
            guard let entry = self.entries[key]?.entry, let actions = self.rowActions else { return }
            switch (event, entry) {
            case let ("editFilter", .empty(filter, _, _, _, _)): actions.openFilterSettings(filter)
            case ("newTopic", .empty): actions.createTopic()
            case let ("openBanner", .custom(banner)): banner.action()
            case let ("dismissBanner", .custom(banner)): banner.dismiss()
            case let ("openBanner", .sharedFolderUpdated(updates)): actions.applySharedFolderUpdates(updates)
            case let ("openBanner", .birthdays(peers)):
                let view = self.screen.loomView
                let card = key + "-card"
                if peers.isEmpty {
                    let save: (Date) -> Void = { [weak self] date in
                        AppActions.perform(.featureUpdateAccountBirthday, context, date)
                        self?.screen.handle("closeBirthday", [.int(0)])
                    }
                    let calendar = AppActions.perform(.featureMakeCalendarController, context, (Date(), 1900, true, 330, save)) ?? nil
                    LoomScreens.present(calendar, for: context.window, source: view.map { .element(card, in: $0) } ?? .automatic)
                } else {
                    let anchor = view.map { view in { [weak view] in view?.interactionView(id: card) } }
                    AppActions.perform(.featureShowMultigift, context, (peers.map { $0.peer.id }, anchor))
                }
            default: break
            }
        }
        screen.libraries = libraries
        screen.layers = { element in
            let name = element.style.image
            if name.hasPrefix(ChatListLoomRows.archiveLottiePrefix) { return ArchiveAvatarLayer(name: name) }
            if element.style.image.hasPrefix(TopicIconLayer.prefix) { return TopicIconLayer(context: context) }
            if nativeEmoji, element.style.image.hasPrefix(LoomEmojiStatusLayer.prefix) { return LoomEmojiStatusLayer.make(element, avatars: avatars as? any LoomPeerLookup, context: context) }
            if element.style.image == "chatlist-stack" { return StackLayer() }
            return nil
        }
        let accountMedia = (context as? LoomUIContextProviding)?.loomMedia
        screen.media = { element, changed in
            if element.style.image.hasPrefix(ChatListLoomRows.archiveLottiePrefix) || element.style.image.hasPrefix(TopicIconLayer.prefix) || element.style.image == "chatlist-stack" { return nil }
            if nativeEmoji, element.style.image.hasPrefix(LoomEmojiStatusLayer.prefix) { return nil }
            return accountMedia?(element, changed)
        }
    }

    deinit {
        liveEnd?.cancel()
        loadRetry?.cancel()
        hideSettle?.cancel()
        if !Thread.isMainThread {
            let release = MainThreadRelease(screenResources)
            screenResources = nil
            DispatchQueue.main.async {
                release.value = nil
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

    #if DEBUG
    private var launchRowMarks: Set<String> = []

    private func markLaunchRows(_ count: Int) {
        for (threshold, name) in [(1, "chatList.firstRows"), (20, "chatList.rows20"), (100, "chatList.rows100"), (500, "chatList.rows500")] where count >= threshold && !launchRowMarks.contains(name) {
            launchRowMarks.insert(name)
            Logger.shared.log("LaunchRows", "\(name) \(count)")
            NotificationCenter.default.post(name: Notification.Name("LaunchTimeline.mark"), object: name)
        }
    }
    #endif

    func flush() {
        guard let prepared = preparation.prepared.swap(nil) else { return }
        defer { if fillPending { scheduleFillReveal() } }
        #if DEBUG
        defer { markLaunchRows(entries.count) }
        #endif
        let result = prepared.rows
        observeScrollIfNeeded()
        let atTop = isAtContentTop()
        if let delta = result.delta {
            guard let loomView = screen.loomView, preparation.opsSynced.with({ $0 }) else {
                resyncFull(scrollToTop: prepared.scrollToTop)
                return
            }
            shownPagingSnapshot = prepared.pagingSnapshot
            let previousFirst = firstPagingRow
            ChatListLoomRows.apply(delta, entries: &entries, legacy: &legacy, order: &order)
            updateSelection(folderId: prepared.folderId)
            publishStateRows()
            configureScrollPrefetch(loomView)
            if let nextPreload = delta.preload { preload = nextPreload }
            if !result.peers.isEmpty { avatars.update(result.peers) }
            if let nextPinned = delta.pinnedKeys { pinnedKeys = nextPinned }
            autohide = result.autohide
            let scrollToTop = prepared.scrollToTop
            let (hold, collapse) = prepareViewportForRows(result, previousFirst: previousFirst, scrollToTop: scrollToTop, in: loomView)
            let runtime = loomView.runtime
            if !delta.headOps.isEmpty { runtime.applyListOps("rows", field: "head", delta.headOps) }
            if !delta.pinnedOps.isEmpty { runtime.applyListOps("rows", field: "pinned", delta.pinnedOps) }
            if !delta.restOps.isEmpty { runtime.applyListOps("rows", field: "rest", delta.restOps) }
            let structural = prepared.animated && !fillActive && !fillPending &&
                (delta.headOps.contains(where: \.changesStructure) || delta.pinnedOps.contains(where: \.changesStructure) || delta.restOps.contains(where: \.changesStructure))
            let bannerInserted = delta.headOps.contains(where: ChatListLoomBody.insertsBanner)
            finishRowUpdate(in: loomView, animated: bannerInserted || structural, scrollToTop: scrollToTop, hold: hold, collapse: collapse, keepsTop: atTop)
            scheduleRefresh(at: result.refreshAt)
            updateWindow()
            return
        }
        shownPagingSnapshot = prepared.pagingSnapshot
        let previousFirst = firstPagingRow
        entries = result.entries
        updateSelection(folderId: prepared.folderId)
        legacy = result.legacy
        publishStateRows()
        order = result.keys
        let loomView = screen.loomView
        if let loomView { configureScrollPrefetch(loomView) }
        preload = result.preload
        if !result.peers.isEmpty {
            avatars.update(result.peers)
        }
        pinnedKeys = result.pinnedKeys
        autohide = result.autohide
        current = .record(["head": .list(result.head), "pinned": .list(result.pinned), "rest": .list(result.rest), "width": .double(Double(prepared.width))])
        let scrollToTop = prepared.scrollToTop
        let (hold, collapse) = prepareViewportForRows(result, previousFirst: previousFirst, scrollToTop: scrollToTop, in: loomView)
        let hasChatRows = !hasPublishedChatRows && result.entries.values.contains { ChatListLoomRows.isNative($0.entry) }
        let firstChatSnapshot = !hasPublishedChatRows && update != nil && loomView != nil && hasChatRows
        if !hasPublishedChatRows && !hasChatRows { sawLoadingRows = true }
        if firstChatSnapshot && sawLoadingRows { startFirstFill() }
        if ChatListLoomBody.useListOps, !result.pending, preparation.opsSynced.with({ $0 }),
           let loomView, update != nil {
            loomView.runtime.setKeyedListSnapshot("rows", current)
        } else {
            update?(current)
        }
        if firstChatSnapshot {
            hasPublishedChatRows = true
        }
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

    static let bannerKinds: Set<String> = ["birthday", "graceBanner", "banner", "deprecated", "notice"]

    static func insertsBanner(_ op: LoomListOp) -> Bool {
        guard case let .insert(_, record) = op, case let .record(fields) = record, let kind = fields["kind"]?.asString else { return false }
        return bannerKinds.contains(kind)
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
        if screenResources.refreshTime == time, screenResources.refreshTimer?.isValid == true { return }
        screenResources.refreshTime = time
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

    func copyNavigationSelection(from list: ChatListLoomBody) {
        selectNavigationEntry(list.navigationEntryId)
    }

    private func updateSelection(folderId: Int32) {
        if let highlightedKey, entries[highlightedKey] == nil {
            highlight(nil)
        }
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

    private func peerDropTarget(atWindowPoint point: NSPoint) -> ChatListDropTarget? {
        screen.loomView?.chatListDropTarget(atWindowPoint: point, insets: NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 4), cornerRadius: 14) { id in
            guard case let .chat(item, _, _, _, _, _, _, _, _, _, _, _)? = self.entries[id]?.entry,
                  let peer = item.renderedPeer.chatMainPeer?._asPeer() else { return nil }
            return .peer(peer)
        }
    }

    private func folderDragPeer(_ key: String) -> Peer? {
        guard !isHiddenRow(key) else { return nil }
        if let row = legacy[key] {
            guard let item = row as? ChatListRowItem, case .chat = item.mode, !item.isGroup, !item.isAd, !item.isSecret, !item.hideContent,
                  !context.isFrozen, let peer = item.peer, peer.id.namespace != Namespaces.Peer.SecretChat else { return nil }
            return peer
        }
        guard let entry = entries[key]?.entry else { return nil }
        return chatListFolderDragPeer(entry, savedMessages: cache.savedMessages, isFrozen: context.isFrozen)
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
        item.makeSize(view.frame.width)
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

    private static func isInsideAccessibilityRowWindow(id: String, order: [String], in view: LoomView, includes: (String) -> Bool) -> Bool {
        guard let index = order.firstIndex(of: id) else { return false }
        let nativeRowWindow = 100
        let nearbyRows = order.prefix(index + nativeRowWindow + 1)
        guard nearbyRows.count < order.count, let scroll = view.firstScroll(), scroll.scrollOffset.y > 0 else { return true }
        let viewport = view.rect(of: scroll).intersection(view.bounds)
        guard !viewport.isEmpty else { return false }
        let point = CGPoint(x: viewport.midX, y: viewport.minY.nextUp)
        guard let row = view.deepestElement(at: point, where: { includes($0.style.id) }) else { return false }
        return nearbyRows.contains(row.style.id)
    }

    private func publishStateRows() {
        screen.set("viewportWidth", .double(Double(screen.loomView?.bounds.width ?? 0)))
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
        if !cache.savedMessages {
            ChatListMessageCounters.observe(loomView, tracker: context.account.viewTracker) { [weak self] key in
                guard let self, !self.isHiddenRow(key),
                      case let .chat(item, _, nil, _, _, _, _, _, _, _, _, _)? = self.entries[key]?.entry else { return nil }
                return item
            }
        }
        setViewportHeight(loomView.bounds.height - screen.containerContentInsets.bottom)
        loomView.postsFrameChangedNotifications = true
        screenResources.viewportObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: loomView, queue: .main) { [weak self, weak loomView] _ in
            guard let self, let loomView else { return }
            self.setViewportHeight(loomView.bounds.height - self.screen.containerContentInsets.bottom)
            self.publishStateRows()
        }
        ChatListFolderDrag.install(on: loomView, context: context) { [weak self] key in
            self?.folderDragPeer(key)
        }
        ChatListDropTarget.register(loomView) { [weak self] point in
            self?.peerDropTarget(atWindowPoint: point)
        }
        loomView.lazyMargin = 0.25
        loomView.pausesWhenInactive = true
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
        loomView.preservesPointerFocus = { [weak loomView] point in
            return loomView?.deepestElement(at: point, where: { element in
                element.style.id == graceId || element.style.id == sessionId || element.style.id == deprecatedId ||
                    element.style.id == birthdayId || element.style.id == "empty-text" || element.style.id == "loading-text" ||
                    element.style.id.hasPrefix("topic-preview-") || element.style.id.hasPrefix("mini-app-") ||
                    element.style.id == textActionKey
            }) != nil
        }
        let bannerTargets = [graceId + "-card", graceId + "-close", textActionKey + "-card", textActionKey + "-close", sessionId + "-accept", sessionId + "-revoke", deprecatedId, birthdayId + "-open", birthdayId + "-close"]
        loomView.requiresTopmostPressTarget = {
            bannerTargets.contains($0.style.id) || $0.style.id.hasPrefix("topic-preview-") || $0.style.id.hasPrefix("mini-app-")
        }
        loomView.usesWindowPointerForPressTarget = loomView.requiresTopmostPressTarget
        loomView.usesAccessibilityRowProxy = { element in
            element.style.id == graceId || element.style.id == sessionId || element.style.id == birthdayId ||
                element.style.id == textActionKey
        }
        loomView.accessibilityRowProxyPolicy = { [weak self, weak loomView] in
            guard let self, let loomView, let item = self.legacy[sessionId] else { return (sessionId, false, nil) }
            let includes = Self.isInsideAccessibilityRowWindow(id: sessionId, order: self.order, in: loomView) {
                self.entries[$0] != nil
            }
            return (sessionId, includes, item)
        }
        loomView.runtime.rowHeightHint = { _, item in
            guard case let .record(record) = item, let kind = record["kind"]?.asString,
                  kind != "space", kind != "empty", kind != "loading", kind != "graceBanner", kind != "deprecated", let height = record["height"]?.asDouble else { return nil }
            if kind == "archive", record["collapsed"]?.isTruthy == true, case let .record(tokens)? = LoomSkinHost.chat?.tokens,
               let bar = tokens["chatArchiveBarHeight"]?.asDouble {
                return CGFloat(bar)
            }
            if kind == "chat" || (kind == "archive" && record["collapsed"]?.isTruthy != true) {
                let compact = record["compact"]?.isTruthy == true
                guard let skinHeight = LoomSkinHost.chat?.chatRowHeight, case let .record(tokens) = LoomSkinHost.chatTokens else { return CGFloat(height) }
                if compact && record["hidden"]?.isTruthy == true {
                    return CGFloat(tokens["forumRailWidth"] == nil ? height : tokens["chatTopicRowHeight"]?.asDouble ?? height)
                }
                if !compact {
                    if record["topics"]?.isTruthy == true, let forum = tokens["chatRowForumHeight"]?.asDouble { return CGFloat(forum) }
                    if record["topicIcon"]?.asString?.isEmpty == false, let topic = tokens["chatTopicRowHeight"]?.asDouble { return CGFloat(topic) }
                    if record["tags"]?.asList?.isEmpty == false, let tagged = tokens["chatRowTaggedHeight"]?.asDouble { return CGFloat(tagged) }
                }
                return CGFloat(skinHeight)
            }
            if kind == "birthday" || kind == "banner" || kind == "activeBids" || record["folderUpdate"]?.isTruthy == true { return nil }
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
            self.screenResources.pluginBadges?.update(in: self, context: self.context)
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
        guard ChatListPluginHooks.hasBadges?(context) == true, screen.loomView != nil else { return }
        let badges = ChatListPluginBadges()
        screenResources.pluginBadges = badges
        DispatchQueue.main.async { [weak self, weak badges] in
            guard let self else { return }
            badges?.update(in: self, context: self.context)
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

    func cancelPendingLoadMore() {
        loadRetry?.cancel()
        loadRetry = nil
        topRequestedAt = nil
    }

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

    private func prepareViewportForRows(_ result: ChatListLoomRows.Prepared, previousFirst: String?, scrollToTop: Bool?, in loomView: LoomView?) -> (LoomView.LoomScrollPosition?, AutohideCollapse?) {
        let flipped = hideContent.map { $0 != result.hideContent } ?? false
        hideContent = result.hideContent
        if flipped { beginHideFlip(collapse: result.hideContent) }
        let fill = ChatListLoomRows.hex(theme.chatList.activeDraggingBackgroundColor)
        if fill != litFill {
            litFill = fill
            screen.set("litFill", .string(fill))
        }
        let collapse = takeAutohideCollapse(result.autohide, in: loomView)
        let hold = scrollToTop == nil ? collapse?.position ?? holdForTopPage(previous: previousFirst, first: firstPagingRow) : nil
        lastScrollY = nil
        return (hold, collapse)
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
        private let isSidebarTag: Bool
        private var isPlayable = false
        private var icon: InlineStickerItemLayer?
        private var name = ""
        private var ink: CGColor?
        private weak var host: NSView?

        init(context: any AccountContextProtocol, isSidebarTag: Bool = false) {
            self.context = context
            self.isSidebarTag = isSidebarTag
            content.masksToBounds = false
        }

        var layer: CALayer { content }
        var playsMedia: Bool { isSidebarTag }

        static func parse(_ name: String) -> (fileId: Int64, color: Int32, general: Bool, title: String)? {
            let rest = name.dropFirst(prefix.count)
            guard rest.count > 2 else { return nil }
            let parts = rest.dropFirst(2).split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let fileId = Int64(parts[0]), let color = Int32(parts[1]) else { return nil }
            return (fileId, color, parts[2] == "1", String(parts[3]))
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme loomTheme: LoomTheme) {
            let name = element.style.image
            let side = isSidebarTag ? size : TopicIconLayer.renderSize(size)
            let ink = loomTheme.color(element.style.tint, default: "accent")
            if name != self.name || icon?.size != side || ink != self.ink {
                self.name = name
                self.ink = ink
                icon?.removeFromSuperlayer()
                icon = nil
                guard let spec = TopicIconLayer.parse(name) else { return }
                let next: InlineStickerItemLayer
                if spec.fileId != 0 {
                    next = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: spec.fileId, file: nil, emoji: ""), size: side, playPolicy: .framesCount(1), textColor: NSColor(cgColor: ink) ?? theme.colors.accent)
                } else {
                    next = InlineStickerItemLayer(account: context.account, file: ForumUI.makeIconFile(title: spec.title, iconColor: spec.color, isGeneral: spec.general), size: side, playPolicy: .framesCount(1))
                }
                next.superview = host
                next.isPlayable = isSidebarTag ? isPlayable : host != nil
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
            if !isSidebarTag { icon?.isPlayable = view != nil }
        }

        func setPlayable(_ playable: Bool) {
            isPlayable = playable && !TelegramUtilsHooks.shared.isLite(.emoji)
            icon?.isPlayable = isPlayable
        }
    }

    private final class StackLayer: LoomHostedLayer {
        private let content = CALayer()
        private let stack = CALayer()
        private var palette: AnyObject?
        private var renderedScale: CGFloat = 0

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
            if palette !== theme.colors || renderedScale != scale {
                palette = theme.colors
                renderedScale = scale
                stack.contents = TelegramVectorIcons.named("Icon_Community_AvatarStack")?.precomposed(scale: scale)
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
