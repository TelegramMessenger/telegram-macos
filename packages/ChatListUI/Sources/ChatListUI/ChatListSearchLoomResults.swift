import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatHistoryModel
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import ShortPeerRow
import AvatarUI

struct ChatListSearchInput: Equatable {
    let revision: Int
    let scope: SearchScope
    let forumIcon: Int64?
}

final class ChatListSearchLoomResults {
    struct Row {
        let entry: ChatListSearchEntry
        let key: String
        let fields: LoomRecord
        let peers: [Peer]
        let selectable: Bool
        let ad: AdPeer?
        let appearance: Appearance?
    }

    struct Placement {
        let entry: ChatListSearchEntry
        let key: String
        let token: Int
        let index: Int
        let selectable: Bool
        let ad: AdPeer?
        let appearance: Appearance?
    }

    private struct Viewport: Equatable {
        let visible: CGRect
        let frame: CGRect
        let offset: CGFloat
        let contentHeight: CGFloat
    }

    private final class Container: NSView {
        override var isFlipped: Bool { true }
        var windowChanged: ((Window?, Window?) -> Void)?
        var backingChanged: ((CGFloat) -> Void)?
        private weak var lastWindow: Window?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let previous = lastWindow
            lastWindow = window as? Window
            windowChanged?(previous, lastWindow)
            if let window { backingChanged?(window.backingScaleFactor) }
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            if let window { backingChanged?(window.backingScaleFactor) }
        }
    }

    private let container = Container()
    private let environment: LoomUIEnvironment?
    private var screen: LoomEmbeddedScreen?
    private let avatars: LoomPeerAvatars
    private var placements: [String: Placement] = [:]
    private var adPlacements: [String: Data] = [:]
    private var selectable: [String] = []
    private var highlightable: [String] = []
    private var nextToken = 0
    private var lastSelected = ""
    private var highlighted = ""
    private var impressions: [String: Data] = [:]
    private var visibilityObservers: [NSObjectProtocol] = []
    private var checkScheduled = false
    private var lastViewport: Viewport?
    private var wasNearEnd = false
    private var stageEpoch = 0
    private var approvalUnlockTimestamp: Int32?
    private var refreshedUnlockTimestamp: Int32?
    private var approvalTimer: Foundation.Timer?
    private weak var context: (any AccountContextProtocol)?

    var onAction: ((String, String, Int, String) -> Void)?
    var onNearEnd: (() -> Void)?
    var onLeaveEnd: (() -> Void)?
    var onAdImpression: ((Data) -> Void)?
    var onApprovalUnlock: (() -> Void)?
    var onWindowChanged: ((Window?, Window?) -> Void)?
    var onStage = false {
        didSet {
            guard oldValue != onStage else { return }
            stageEpoch += 1
            if onStage {
                scheduleVisibilityCheck()
            } else {
                approvalTimer?.invalidate()
                approvalTimer = nil
            }
        }
    }
    var bottomInset: CGFloat = 0 {
        didSet {
            guard oldValue != bottomInset else { return }
            screen?.view.setScrollInsets(top: 0, bottom: bottomInset)
            scheduleVisibilityCheck()
        }
    }
    var hostView: NSView { container }
    var currentWindow: Window? { container.window as? Window }
    var menuView: LoomView? { screen?.view }
    private let menus = ChatListRowLoomMenu()
    var isInteractive: Bool {
        guard onStage, let window = container.window, window.isVisible, !window.isMiniaturized else { return false }
        return !container.isHiddenOrHasHiddenAncestor && !container.visibleRect.isEmpty
    }
    var isPointerOverPopular: Bool {
        guard let view = screen?.view, let window = view.window, let element = view.element(id: "popular"), let scroll = view.firstScroll() else { return false }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return point.y >= element.frame.minY - scroll.scrollOffset.y && point.y < element.frame.maxY - scroll.scrollOffset.y
    }

    init(context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil) {
        let provider = context as? LoomUIContextProviding
        let images = ChatListLoomRows.RowImages(account: context.account, fallback: provider?.loomImages)
        self.avatars = LoomPeerAvatars(account: context.account, fallback: images, placeholderFont: ChatListLoomRows.avatarFont)
        avatars.loadsPlaceholdersSynchronously = true
        images.avatars = avatars
        self.environment = environment ?? provider?.loomUI
        self.context = context
        container.windowChanged = { [weak self] old, new in self?.observeWindow(old: old, new: new) }
        container.backingChanged = { [weak self] scale in self?.screen?.view.publish("smoothText", .bool(scale == 1)) }
    }

    deinit {
        approvalTimer?.invalidate()
        visibilityObservers.forEach(NotificationCenter.default.removeObserver)
    }

    func mount(in parent: NSView, arguments: SearchControllerArguments) {
        guard let context, let environment else { return }
        let smoothText = (parent.window ?? context.window).backingScaleFactor == 1
        let libraries = LoomLibraries([LoomTelegramLibraries.chatList])
        libraries.implement("chatList.searchMessage") { [weak self] args in
            guard let self, let key = args.first?.asString, let token = args.dropFirst().first?.asInt,
                  let placement = self.placements[key], placement.token == token,
                  let width = args.dropFirst(2).first?.asDouble, width.isFinite, width > 0 else { return .null }
            return self.messageContent(placement, arguments: arguments, size: CGSize(width: width, height: 0))
        }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.search", bundle: .module), environment: environment, account: context, frame: parent.bounds, state: ["smoothText": .bool(smoothText)], libraries: libraries, images: avatars, layers: { element in
            if element.style.image.hasPrefix(ChatListLoomBody.TopicIconLayer.prefix) {
                return ChatListLoomBody.TopicIconLayer(context: context)
            }
            return ChatListLoomRows.ringLayer(element)
        }, prefetchImages: false) else { return }
        self.screen = screen
        let miniAppMenu = ChatListMiniAppMenu()
        screen.onEvent = { [weak self] action, args in
            guard let self else { return }
            if action == "searchMenuSelection", let id = args.first {
                self.menus.pick(id)
                return
            }
            guard let key = args.first?.asString, let token = args.dropFirst().first?.asInt else { return }
            if action == "miniAppMenu" {
                guard self.current(key, token: token) != nil,
                      let text = args.dropFirst(2).first?.asString, let view = self.screen?.view else { return }
                miniAppMenu.show(key: key, text: text, in: view)
                return
            }
            self.onAction?(action, key, token, args.dropFirst(2).first?.asString ?? "")
        }
        if parent !== container {
            container.frame = parent.bounds
            container.autoresizingMask = [.width, .height]
            parent.addSubview(container, positioned: .above, relativeTo: nil)
        }
        let view = screen.view
        view.peerDropTargets = { [weak self, weak view] point in
            guard let self, self.isInteractive, let view else { return nil }
            return view.chatListDropTarget(atWindowPoint: point) { id in
                guard let entry = self.placements[id]?.entry else { return nil }
                if case let .message(message, _, _, _, _) = entry,
                   let chat = message.peers[message.id.peerId] {
                    return .message(message, chat: chat)
                }
                return entry.searchPeer.map(PeerDropTarget.Item.peer)
            }
        }
        view.requiresTopmostPressTarget = { $0.style.id.hasPrefix("mini-app-") }
        view.usesWindowPointerForPressTarget = view.requiresTopmostPressTarget
        view.lazyMargin = 0
        view.lazyKeep = 0.25
        view.lazyViewportPadding = 0
        view.renderMargins = (create: 0, keep: 0)
        view.prewarmsListText = false
        view.shapesOffMain = false
        view.preferLayerBackedListRendering()
        view.runtime.rowHeightHint = { list, item in
            if list.kind == .hlist { return 70 }
            guard case let .record(fields) = item, let height = fields["height"]?.asDouble else { return nil }
            switch fields["kind"]?.asString {
            case "loading", "empty", "approve": return nil
            default: return CGFloat(height)
            }
        }
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        screen.view.setScrollInsets(top: 0, bottom: bottomInset)
    }

    func showMenu(_ items: [ContextMenuItem], event: NSEvent) {
        guard let screen, let context else { return }
        var options = LoomMenuOptions(event: event)
        options.images = ChatListRowLoomMenu.emojiImages(context: context)
        menus.present(items, in: screen.view, options: options) { records in
            _ = screen.handle("searchMenuItems", [records])
        }
    }

    private func observeWindow(old: Window?, new: Window?) {
        stageEpoch += 1
        onWindowChanged?(old, new)
        removeWindowVisibilityObservers()
        updateVisibilityObserver()
        scheduleVisibilityCheck()
    }

    private func removeWindowVisibilityObservers() {
        visibilityObservers.forEach(NotificationCenter.default.removeObserver)
        visibilityObservers.removeAll()
    }

    func invalidate(keepVisible: Bool = false) {
        stageEpoch += 1
        approvalUnlockTimestamp = nil
        refreshedUnlockTimestamp = nil
        updateApprovalCountdown()
        lastViewport = nil
        adPlacements.removeAll()
        impressions.removeAll()
        wasNearEnd = false
        if !keepVisible {
            placements.removeAll()
            avatars.replacePeers([Peer]())
            selectable.removeAll()
            highlightable.removeAll()
            clearHighlight()
            clearSelection()
            screen?.view.publish("results", .list([]))
        }
        updateVisibilityObserver()
    }

    func current(_ key: String, token: Int) -> Placement? {
        guard isInteractive, let placement = placements[key], placement.token == token else { return nil }
        return placement
    }

    func activation(_ key: String, token: Int) -> () -> Bool {
        let epoch = stageEpoch
        return { [weak self] in
            guard let self, self.stageEpoch == epoch else { return false }
            return self.current(key, token: token) != nil
        }
    }

    func storyIndex(peerId: PeerId, key: String, token: Int) -> StoryInitialIndex {
        let valid = activation(key, token: token)
        let view = screen?.view
        return StoryInitialIndex(peerId: peerId, id: nil, messageId: nil, takeControl: { [weak self, weak view] requestedPeer, _, _ in
            guard requestedPeer == peerId, self?.isInteractive == true else { return nil }
            return view?.interactionView(id: "avatar-" + key)
        }, setProgress: { [weak view] signal in
            ChatListLoomRows.updateStoryOpeningProgress(signal) { [weak view] loading in
                guard let view else { return }
                if loading, valid() {
                    view.publish("storyLoading", .int(token))
                } else if view.runtime.value(of: "storyLoading")?.asInt == token {
                    view.publish("storyLoading", .int(0))
                }
            }
        })
    }

    func apply(_ rows: [Row], location: ChatLocation?, scrollToTop: Bool, keepSelection: Bool) {
        if !rows.isEmpty, rows.allSatisfy({ $0.key == "loading" }), !(screen?.view.runtime.value(of: "results")?.asList ?? []).isEmpty {
            return
        }
        var next = [String: Placement](minimumCapacity: rows.count)
        var nextAds: [String: Data] = [:]
        var records: [Value] = []
        var selectable: [String] = []
        let previousRecords = screen?.view.runtime.value(of: "results")?.asList ?? []
        records.reserveCapacity(rows.count)
        avatars.replacePeers(rows.lazy.flatMap(\.peers))
        for row in rows where next[row.key] == nil {
            let token: Int
            var fields = row.fields
            let previous = placements[row.key]
            if let previous { fields["token"] = .int(previous.token) }
            if let previous, previous.entry == row.entry, previous.appearance == row.appearance, previousRecords.indices.contains(previous.index),
               case let .record(record) = previousRecords[previous.index], record == fields {
                token = previous.token
                fields = record
            } else {
                nextToken += 1
                token = nextToken
                fields["token"] = .int(token)
            }
            next[row.key] = Placement(entry: row.entry, key: row.key, token: token, index: records.count, selectable: row.selectable, ad: row.ad, appearance: row.appearance)
            if let ad = row.ad { nextAds[row.key] = ad.opaqueId }
            records.append(.record(fields))
            if row.selectable { selectable.append(row.key) }
        }
        let adsChanged = nextAds != adPlacements || (!nextAds.isEmpty && records != previousRecords)
        placements = next
        adPlacements = nextAds
        self.selectable = selectable
        highlightable = selectable.filter { $0 != "popular" }
        impressions = impressions.filter { adPlacements[$0.key] == $0.value }
        if next[highlighted] == nil { clearHighlight() }
        if next[lastSelected] == nil || (!keepSelection && location == nil) { clearSelection() }
        if case let .peer(peerId) = location, placements[lastSelected]?.entry.isMessage != true {
            if let key = [ChatListSearchEntryStableId.globalPeerId(peerId), .localPeerId(peerId)].map(Self.key).first(where: { next[$0] != nil }) {
                select(key)
            }
        }
        screen?.view.publish("results", .list(records))
        if scrollToTop { self.scrollToTop() }
        let unlock = rows.lazy.compactMap { row -> Int32? in
            guard case let .emptyList(.globalPosts, state?, _, _) = row.entry,
                  state.remainingFreeSearches <= 0 else { return nil }
            return state.unlockTimestamp
        }.first
        let approvalChanged = approvalUnlockTimestamp != unlock
        if approvalChanged {
            approvalUnlockTimestamp = unlock
            updateApprovalCountdown()
        }
        updateVisibilityObserver()
        scheduleVisibilityCheck(force: adsChanged || approvalChanged)
    }

    private func updateApprovalCountdown() {
        guard isInteractive, let context, let unlock = approvalUnlockTimestamp else {
            approvalTimer?.invalidate()
            approvalTimer = nil
            screen?.view.publish("countdown", .string(""))
            return
        }
        let remaining = max(0, Int(unlock) - Int(context.timestamp))
        screen?.view.publish("countdown", .string(L.globalSearch.emptyTitleFreeUnlocksIn(timerText(remaining))))
        if remaining == 0 {
            approvalTimer?.invalidate()
            approvalTimer = nil
            if refreshedUnlockTimestamp != unlock {
                refreshedUnlockTimestamp = unlock
                onApprovalUnlock?()
            }
        } else if approvalTimer == nil {
            approvalTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.updateApprovalCountdown()
            }
        }
    }

    private var needsVisibilityCheck: Bool {
        approvalUnlockTimestamp != nil || adPlacements.count > impressions.count || onNearEnd != nil || wasNearEnd
    }

    private func updateVisibilityObserver() {
        guard let view = screen?.view else { return }
        guard needsVisibilityCheck else {
            view.onUpdate = nil
            removeWindowVisibilityObservers()
            return
        }
        if view.onUpdate == nil {
            view.onUpdate = { [weak self] _ in self?.scheduleVisibilityCheck(force: false) }
        }
        if visibilityObservers.isEmpty, let window = currentWindow {
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification] {
                visibilityObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.scheduleVisibilityCheck()
                })
            }
        }
    }

    private func visibleViewport() -> Viewport? {
        guard let view = screen?.view, !view.hasPendingUpdate, let scroll = view.firstScroll() else { return nil }
        var frame = view.absoluteFrame(scroll)
        frame.size.height = max(0, frame.height - bottomInset)
        let visible = frame.intersection(view.visibleRect)
        guard !visible.isEmpty else { return nil }
        return Viewport(visible: visible, frame: frame, offset: scroll.scrollOffset.y, contentHeight: scroll.contentSize.height)
    }

    func scheduleVisibilityCheck(force: Bool = true) {
        if force { lastViewport = nil }
        guard onStage, needsVisibilityCheck, !checkScheduled,
              let viewport = visibleViewport(), lastViewport != viewport else { return }
        checkScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.checkScheduled = false
            guard self.isInteractive, let viewport = self.visibleViewport(), self.lastViewport != viewport else { return }
            self.lastViewport = viewport
            if self.approvalUnlockTimestamp != nil, self.approvalTimer == nil {
                self.updateApprovalCountdown()
            }
            self.checkVisibleResults(viewport)
            self.updateVisibilityObserver()
        }
    }

    private func checkVisibleResults(_ viewport: Viewport) {
        guard let view = screen?.view else { return }
        if impressions.count < adPlacements.count {
            for (key, adId) in adPlacements {
                guard impressions[key] != adId, let element = view.element(id: key),
                      view.absoluteFrame(element).intersects(viewport.visible) else { continue }
                impressions[key] = adId
                onAdImpression?(adId)
            }
        }
        let nearEnd = onNearEnd != nil && viewport.contentHeight <= viewport.offset + viewport.visible.maxY - viewport.frame.minY + 50
        if nearEnd {
            onNearEnd?()
        } else if wasNearEnd {
            onLeaveEnd?()
        }
        wasNearEnd = nearEnd
    }

    func clearHighlight() {
        highlighted = ""
        screen?.view.publish("highlighted", .string(""))
    }

    func clearSelection() { select("") }

    func select(_ key: String) {
        lastSelected = key
        screen?.view.publish("selected", .string(key))
    }

    func scrollToTop() {
        guard let view = screen?.view, let scroll = view.firstScroll() else { return }
        view.scroll(scroll, by: -scroll.scrollOffset.y)
    }

    func moveHighlight(_ direction: Int) {
        let next = nextKey(in: highlightable, after: highlighted, direction: direction, wraps: false)
        let key = next == lastSelected ? nextKey(in: highlightable, after: lastSelected, direction: direction, wraps: false) : next
        guard let key else { return }
        highlighted = key
        screen?.view.publish("highlighted", .string(key))
        screen?.view.revealWhenReady(id: key, flash: false)
    }

    func keyboardSelection(direction: Int? = nil, wraps: Bool = false, first: Bool = true) -> Placement? {
        if let direction {
            if direction < 0 && lastSelected.isEmpty {
                return wraps ? nil : selectable.last.flatMap { placements[$0] }
            }
            return nextKey(in: selectable, after: lastSelected, direction: direction, wraps: wraps && direction > 0).flatMap { placements[$0] }
        }
        if let placement = placements[highlighted] { return placement }
        return first ? selectable.first.flatMap { placements[$0] } : nil
    }

    private func nextKey(in selectable: [String], after key: String, direction: Int, wraps: Bool) -> String? {
        guard let index = selectable.firstIndex(of: key) else { return direction > 0 ? selectable.first : nil }
        let next = index + direction
        if selectable.indices.contains(next) { return selectable[next] }
        return wraps ? (direction > 0 ? selectable.first : selectable.last) : nil
    }

    static func key(_ id: ChatListSearchEntryStableId) -> String {
        switch id {
        case let .localPeerId(id): return "local.\(id.toInt64())"
        case let .topic(index):
            if case let .forum(_, _, id, _, _) = index { return "topic.\(id)" }
            return "topic.\(index)"
        case let .secretChat(id): return "secret.\(id.toInt64())"
        case .savedMessages: return "saved"
        case let .recentSearchPeerId(id): return "recent.\(id.toInt64())"
        case let .globalPeerId(id): return "global.\(id.toInt64())"
        case let .messageId(id): return "message.\(id.peerId.toInt64()).\(id.namespace).\(id.id)"
        case .topPeers: return "popular"
        case let .separator(index): return "separator.\(index)"
        case .emptySearch: return "empty"
        case .foundStories: return "stories"
        case .disclaimer: return "disclaimer"
        }
    }

    private func messageContent(_ placement: Placement, arguments: SearchControllerArguments, size: CGSize) -> Value {
        autoreleasepool {
            guard let item = makeSearchMessageRow(placement.entry, arguments: arguments, initialSize: size) else { return .null }
            return Self.messageRecord(item, key: placement.key, token: placement.token, accountPeerId: arguments.context.peerId)
        }
    }

    static func messageRecord(_ item: ChatListMessageRowItem, key: String, token: Int, accountPeerId: PeerId) -> Value {
        guard let captions = item.searchCaptions else { return .null }
        let title = captions.title?.string ?? ""
        let date = captions.date?.string ?? ""
        let previewTop: CGFloat = captions.titleHeight + item.margin + 1
        var fields: [String: Value] = [
            "id": .string(key), "token": .int(token), "kind": .string("message"),
            "height": .double(item.height), "title": .string(title), "date": .string(date),
            "label": .string([title, captions.author.map(TGUIKitAccessibility.spokenText) ?? "",
                              captions.forum?.string ?? "", captions.preview.map(TGUIKitAccessibility.spokenText) ?? "", date]
                              .filter { !$0.isEmpty }.joined(separator: ", ")),
            "titleWidth": .double(item.titleWidth), "inset": .double(item.leftInset),
            "previewTop": .double(previewTop),
            "previewWidth": .double(item.messageWidth), "divider": .bool(true)
        ]
        if let miniApp = item.miniAppCaption {
            fields["miniAppButton"] = miniApp.button(rowHeight: item.height, margin: item.margin, pinned: item.isPinned)
        }
        if let monoforumCaption = item.monoforumCaption {
            fields["monoforum"] = monoforumCaption.record
        }
        if item.isSecret {
            let size = theme.icons.secretImage.backingSize
            fields["secret"] = .record([
                "width": .double(size.width), "height": .double(size.height),
                "titleColor": .string(ChatListLoomRows.hex(theme.chatList.secretChatTextColor))
            ])
        }
        if let forum = captions.forum {
            fields["forum"] = .string(forum.string)
        }
        if let author = captions.author {
            let available = captions.forum == nil ? item.chatNameWidth : item.chatNameWidth / 2 - 20
            let shape = TextSystem.shapeAttributedParagraph(author, width: available, lineLimit: 1)
            let signature = item.message.flatMap(ChatListMessageSender.resolve)?.importedSignature
            fields["author"] = ChatListLoomRows.chipSpans(author, base: theme.chatList.peerTextColor, block: nil, avatarDecrease: 4, importedSignature: signature)
            fields["authorWidth"] = .double(shape.size.width)
            fields["authorTop"] = .double(captions.titleHeight + item.margin + 2)
            fields["previewTop"] = .double(captions.titleHeight + item.margin + 3 + min(shape.size.height, 17))
            fields["forumWidth"] = .double(item.chatNameWidth - shape.size.width - 20)
        }
        if let preview = captions.preview {
            fields["preview"] = ChatListLoomRows.spans(preview, base: .clear)
            if preview.length > 0, let color = preview.attribute(.selectedColor, at: 0, effectiveRange: nil) {
                let selected = NSMutableAttributedString(attributedString: preview)
                selected.addAttribute(.foregroundColor, value: color, range: selected.range)
                fields["previewActive"] = ChatListLoomRows.spans(selected, base: .clear)
            }
            let shape = TextSystem.shapeAttributedParagraph(preview, width: item.messageWidth, lineLimit: captions.author == nil ? 2 : 1)
            fields["previewRTL"] = .bool(!shape.lines.isEmpty && shape.lines.allSatisfy { $0.flush == 1 })
        }
        if let peer = item.peer {
            if item.leftInset >= 70 {
                fields["avatar"] = .string(peer.id == accountPeerId ? ChatListLoomLibrary.savedAvatar : LoomPeerAvatars.name(peer.id))
            } else if case let .topic(id, data) = item.mode {
                let icon = "\(data.info.icon ?? 0):\(data.info.iconColor):\(id == 1 ? 1 : 0):\(data.info.title)"
                fields["topicIcon"] = .string("chatlist-topic:0:" + icon)
                fields["topicIconActive"] = .string("chatlist-topic:1:" + icon)
            }
            if peer.id != accountPeerId, !item.isTopic {
                fields["verification"] = Self.verification(peer)
            }
        }
        if item.isClosedTopic {
            fields["messageState"] = .string("icon.chatListTopicClosed")
        } else if item.isFailed {
            fields["messageState"] = .string("icon.chatListFailed")
        } else if item.isSending {
            fields["messageState"] = .string("icon.chatListSending")
        } else if item.isOutMessage {
            fields["messageState"] = .string(item.isRead ? "icon.chatListRead" : "icon.chatListSent")
        }
        return .record(fields)
    }

    private static func verification(_ peer: Peer) -> Value? {
        if peer.isVerified { return .string("icon.peerVerified") }
        if peer.isScam { return .string("icon.peerScam") }
        if peer.isFake { return .string("icon.peerFake") }
        if peer.isPremium { return .string("icon.peerPremium") }
        return nil
    }

    static func prepare(_ entries: [ChatListSearchEntry], context: any AccountContextProtocol, target: SearchController.Target, appearance: Appearance = appAppearance) -> [Row] {
        func prepareRow(_ entry: ChatListSearchEntry) -> Row? {
            var key = key(entry.stableId)
            var peers: [Peer] = []
            var ad: AdPeer?
            var selectable = true
            var fields: [String: Value] = ["height": .int(50)]
            func set(_ field: String, _ value: String) { fields[field] = .string(value) }
            func peerRow(_ peer: Peer, titlePeer: Peer? = nil, status: String? = nil, badge: UnreadSearchBadge = .none, stats: PeerStoryStats? = nil, secret: Bool = false) {
                let displayPeer = titlePeer ?? peer
                peers = peer.id == displayPeer.id ? [displayPeer] : [peer, displayPeer]
                set("kind", "peer")
                let name = peer.id == context.peerId ? L.peer.savedMessages : displayPeer.displayTitle
                set("title", name)
                set("avatar", peer.id == context.peerId ? ChatListLoomLibrary.savedAvatar : LoomPeerAvatars.name(peer.id))
                set("status", status ?? "")
                set("titleColor", secret ? "accent" : "text")
                if let stats, stats.totalCount > 0 {
                    set("ring", "chatlist-ring:\(stats.totalCount):\(stats.unseenCount):\(stats.hasUnseenCloseFriends ? 1 : 0)\(TelegramUtilsHooks.shared.peerIsForum(peer) ? "f" : "")")
                }
                let count: Int32
                switch badge {
                case .none: count = 0
                case let .muted(value): count = value; fields["muted"] = .bool(true)
                case let .unmuted(value): count = value
                }
                if count > 0 { set("badge", String(count)) }
                let unread = count > 0 ? L.voiceOver.chatUnreadMessages(Int(count)) : ""
                set("label", [name, status ?? "", unread].filter { !$0.isEmpty }.joined(separator: ", "))
                fields["verification"] = Self.verification(displayPeer)
                if count == 0, peer.botInfo?.flags.contains(.hasWebApp) == true {
                    set("miniApp", L.chatList.openMiniApp)
                }
            }
            switch entry {
            case let .localPeer(rendered, _, secret, badge, border, add, stats):
                guard let peer = rendered.peer else { return nil }
                peerRow(peer, titlePeer: rendered.chatOrMonoforumMainPeer, badge: badge, stats: stats, secret: secret != nil)
                fields["divider"] = .bool(border)
                if add { set("control", "add"); set("controlLabel", L.voiceOver.commonAdd) }
            case let .recentlySearch(rendered, _, secret, status, badge, border, stats, remove, grossing, _):
                guard let peer = rendered.peer else { return nil }
                peerRow(peer, titlePeer: rendered.chatOrMonoforumMainPeer, status: status.status.string, badge: badge, stats: stats, secret: secret != nil)
                fields["divider"] = .bool(border)
                fields["grossing"] = .bool(grossing)
                if status.status.length > 0, let color = status.status.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor {
                    set("statusColor", ChatListLoomRows.hex(color))
                }
                if remove { set("control", "remove"); set("controlLabel", L.search.removeFromRecent) }
            case let .globalPeer(found, badge, _, sponsor):
                let peer = found.peer._asPeer()
                var status = peer.addressName.map { "@\($0)" }
                if let subscribers = found.subscribers, let username = status {
                    if peer.isChannel {
                        status = L.search.globalChannel1(username, Int(subscribers))
                    } else if peer.isGroup || peer.isSupergroup {
                        status = L.search.globalGroup1(username, Int(subscribers))
                    }
                }
                peerRow(peer, status: status, badge: badge)
                fields["divider"] = .bool(true)
                fields["titleSize"] = .int(14)
                fields["miniApp"] = nil
                ad = sponsor
                if sponsor != nil { set("ad", L.search.ad) }
            case let .savedMessages(peer):
                peerRow(peer)
                fields["divider"] = .bool(true)
            case let .topic(item, _, _, border, _):
                set("kind", "topic")
                if let info = item.threadData?.info {
                    set("title", info.title)
                    set("label", info.title)
                    let general = item.id == .forum(1) ? 1 : 0
                    set("topicIcon", "chatlist-topic:0:\(info.icon ?? 0):\(info.iconColor):\(general):\(info.title)")
                } else if let peer = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer() {
                    peers = [peer]
                    set("title", peer.displayTitle)
                    set("label", peer.displayTitle)
                    set("avatar", LoomPeerAvatars.name(peer.id))
                }
                fields["divider"] = .bool(border)
            case let .message(message, _, _, _, _):
                let (renderedPeer, _) = searchMessagePeer(message, target: target, accountPeerId: context.peerId)
                if let peer = EngineRenderedPeer(renderedPeer).chatMainPeer?._asPeer() { peers = [peer] }
                if let sender = ChatListMessageSender.resolve(message), sender.importedSignature == nil,
                   !peers.contains(where: { $0.id == sender.peer.id }) {
                    peers.append(sender.peer)
                }
                set("kind", "message")
                fields["height"] = .int(70)
                fields["deferred"] = .bool(true)
            case let .separator(title, _, state):
                selectable = false
                set("kind", "separator")
                set("title", title.uppercased())
                fields["height"] = .int(20)
                switch state {
                case .short: set("button", L.separator.showMore)
                case .all: set("button", L.separator.showLess)
                case .clear: set("button", L.separator.clear)
                case let .custom(title, _): set("button", title)
                case let .dropdown(title, _):
                    set("button", title)
                    fields["dropdown"] = .bool(true)
                default: break
                }
            case let .topPeers(_, _, _, selfPeer, popular, unread, online):
                set("kind", "popular")
                fields["height"] = .int(84)
                peers = [selfPeer] + popular.prefix(15).filter { $0.id != selfPeer.id }
                fields["tiles"] = .list(peers.map { peer in
                    let saved = peer.id == selfPeer.id
                    let count: Int32
                    let muted: Bool
                    switch unread[peer.id] ?? .none {
                    case .none: count = 0; muted = false
                    case let .muted(value): count = value; muted = true
                    case let .unmuted(value): count = value; muted = false
                    }
                    return .record([
                        "id": .string(String(peer.id.toInt64())), "title": .string(saved ? L.search.popularSavedMessages : peer.compactDisplayTitle),
                        "avatar": .string(saved ? ChatListLoomLibrary.savedAvatar : LoomPeerAvatars.name(peer.id)),
                        "online": .bool(!saved && online[peer.id] == true), "muted": .bool(muted), "badge": .string(count == 0 ? "" : String(count))
                    ])
                })
            case let .foundStories(state, _, query):
                set("kind", "stories")
                set("title", L.hashtagSearch.storiesFound(state.totalCount))
                set("status", L.hashtagSearch.storiesFoundInfo(query))
                peers = state.items.prefix(3).compactMap { $0.peer?._asPeer() }
                fields["storyAvatars"] = .list(peers.map { .string(LoomPeerAvatars.name($0.id)) })
            case .emptySearch:
                selectable = false
                set("kind", "empty")
                set("title", "")
                set("emptyIcon", "icon.emptySearch")
                fields["height"] = .int(100)
            case .loadingPlaceholder:
                selectable = false
                key = "loading"
                set("kind", "loading")
                fields["height"] = .int(350)
            case let .emptyList(type, postState, _, query):
                selectable = false
                key = "empty.\(type)"
                set("kind", "empty")
                fields["height"] = .int(220)
                switch type {
                case .bots:
                    set("title", L.chatList.appsSearchEmptyTitle)
                    set("status", L.chatList.appsSearchEmptyInfo)
                    set("sticker", "lottie:duck_empty")
                    set("emptyTextColor", ChatListLoomRows.hex(theme.colors.darkGrayText))
                case .channels:
                    set("title", L.chatList.channelSearchEmptyTitle)
                    set("status", L.chatList.channelSearchEmptyInfo)
                    set("sticker", "lottie:duck_empty")
                    set("emptyTextColor", ChatListLoomRows.hex(theme.colors.darkGrayText))
                case .globalPosts:
                    set("kind", "approve")
                    set("query", query)
                    if let postState, postState.remainingFreeSearches <= 0 {
                        set("title", L.globalSearch.emptyTitleLimitReached)
                        set("status", L.globalSearch.emptyInfoLimitReached(Int(postState.totalFreeSearches)))
                        set("button", L.globalSearch.emptyTitleSearchWithPrice("★", postState.price.value.formattedWithSeparator))
                        set("approvalLabel", L.globalSearch.emptyTitleSearchWithPrice("★", postState.price.value.formattedWithSeparator) + ", " + query)
                    } else {
                        set("title", L.globalSearch.emptyTitlePremium)
                        set("status", L.globalSearch.emptyInfoPremium)
                        if postState == nil {
                            set("button", L.globalSearch.emptyTitlePremiumRequired)
                        } else {
                            let prefix = L.globalSearch.emptyTitleSearchPrefix
                            set("button", query.isEmpty ? prefix : prefix + " " + query)
                            set("searchPrefix", prefix)
                        }
                        set("description", postState.map { L.globalSearch.emptyDescRemaining(Int($0.remainingFreeSearches)) } ?? L.globalSearch.emptyDescPremiumRequired)
                    }
                }
            case let .disclaimer(text):
                selectable = false
                set("kind", "disclaimer")
                set("title", text)
            }
            fields["id"] = .string(key)
            return Row(entry: entry.placementEntry, key: key, fields: LoomRecord(fields), peers: peers, selectable: selectable, ad: ad, appearance: entry.isMessage ? appearance : nil)
        }
        return entries.compactMap(prepareRow)
    }
}

extension ChatListSearchEntry {
    fileprivate var placementEntry: Self {
        switch self {
        case let .localPeer(peer, _, secret, badge, border, add, stats):
            return .localPeer(peer, 0, secret, badge, border, add, stats)
        case let .message(message, query, readState, thread, _):
            return .message(message, query, readState, thread, 0)
        default:
            return self
        }
    }

    var isMessage: Bool {
        if case .message = self { return true }
        return false
    }
}
