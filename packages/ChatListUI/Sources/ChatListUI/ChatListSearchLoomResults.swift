import Cocoa
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomTelegram
import LoomUI
import InlineStickerLayer
import HiddenChats

struct ChatListSearchInput: Equatable {
    let revision: Int
    let scope: SearchScope
    let forumIcon: Int64?
}

struct ChatListSearchMessageRef {
    let message: Message
    let readState: CombinedPeerReadState?
    let threadInfo: MessageHistoryThreadData?
}

struct ChatListSearchPayload {
    var raw: Value
    var allPeers: [Peer] = []
    var peersById: [Int64: Peer] = [:]
    var renderedPeersById: [Int64: RenderedPeer] = [:]
    var messagesByKey: [String: ChatListSearchMessageRef] = [:]
    var adsById: [String: AdPeer] = [:]
    var topicsByKey: [String: EngineChatList.Item] = [:]
    var topPeers: (selfPeer: Peer, peers: [Peer], unread: [PeerId: UnreadSearchBadge], online: [PeerId: Bool])? = nil
    var storyState: StoryListContext.State? = nil
    var cachedHashtag: CachedSearchMessages? = nil
    var postState: TelegramGlobalPostSearchState? = nil
    var recentAppIds: Set<Int64> = []
    var isRecentMode = false
    var unlockTimestamp: Int32? = nil
}

struct ChatListSearchEvaluated {
    let payload: ChatListSearchPayload
    let records: [Value]
    let showingPrevious: Bool
    let placements: [String: ChatListSearchLoomResults.Placement]
    let adPlacements: [String: Data]
    let selectable: [String]
    let highlightable: [String]
}

enum ChatListSearchRaw {
    static func messageKey(_ id: MessageId) -> String {
        "message.\(id.peerId.toInt64()).\(id.namespace).\(id.id)"
    }

    static func topicId(_ index: EngineChatList.Item.Index) -> String {
        if case let .forum(_, _, threadId, _, _) = index { return String(threadId) }
        return "\(index)"
    }

    static func messageSignature(readState: CombinedPeerReadState?, threadInfo: MessageHistoryThreadData?) -> Int {
        var hasher = Hasher()
        hasher.combine(readState?.isUnread)
        hasher.combine(readState?.count)
        hasher.combine(threadInfo?.info.title)
        hasher.combine(threadInfo?.info.icon)
        hasher.combine(threadInfo?.info.iconColor)
        hasher.combine(threadInfo?.isClosed)
        return hasher.finalize()
    }

    private static let commonPeerShape = LoomShape.of(sorted: ["id", "isVerified", "muted", "plain", "title", "unread"])
    private static let messageShape = LoomShape.of(sorted: ["hasThreadInfo", "id", "peerId", "sig", "version"])

    static func peer(
        _ peer: Peer,
        peerId: PeerId? = nil,
        titlePeer: Peer? = nil,
        isSecret: Bool = false,
        unread: UnreadSearchBadge = .none,
        storyStats: PeerStoryStats? = nil,
        subscribers: Int? = nil,
        online: Bool = false,
        includeCompactTitle: Bool = false,
        status: String? = nil,
        statusColor: String? = nil,
        adId: String? = nil,
        divider: Bool? = nil
    ) -> Value {
        let id = peerId ?? peer.id
        let displayPeer = titlePeer ?? peer
        let title = displayPeer.displayTitle
        let idString = String(id.toInt64())
        let username = peer.addressName
        let hasExtra = displayPeer.id != id || includeCompactTitle || (username != nil && !username!.isEmpty)
            || isSecret || peer.isChannel || peer.isGroup || peer.isSupergroup
            || peer.botInfo?.flags.contains(.hasWebApp) == true
            || displayPeer.isScam || displayPeer.isFake || displayPeer.isPremium
            || displayPeer.emojiStatus != nil || (storyStats?.totalCount ?? 0) > 0
            || subscribers != nil || online
            || (status != nil && !status!.isEmpty) || (statusColor != nil && !statusColor!.isEmpty)
            || adId != nil || divider != nil
        if !hasExtra {
            let unreadValue: Value
            let mutedValue: Value
            switch unread {
            case let .muted(c) where c > 0: (unreadValue, mutedValue) = (.int(Int(c)), .bool(true))
            case let .unmuted(c) where c > 0: (unreadValue, mutedValue) = (.int(Int(c)), .null)
            default: (unreadValue, mutedValue) = (.null, .null)
            }
            return .record(LoomRecord(shape: commonPeerShape, values: [
                .string(idString), displayPeer.isVerified ? .bool(true) : .null, mutedValue, .bool(true), .string(title), unreadValue,
            ]))
        }
        var fields: [String: Value] = [
            "id": .string(idString),
            "title": .string(title),
        ]
        if displayPeer.id != id { fields["mainId"] = .string(String(displayPeer.id.toInt64())) }
        if includeCompactTitle {
            let compact = peer.compactDisplayTitle
            if compact != title { fields["compactTitle"] = .string(compact) }
        }
        if let username, !username.isEmpty { fields["username"] = .string(username) }
        if isSecret { fields["isSecret"] = .bool(true) }
        if peer.isChannel { fields["isChannel"] = .bool(true) }
        if peer.isGroup { fields["isGroup"] = .bool(true) }
        if peer.isSupergroup { fields["isSupergroup"] = .bool(true) }
        if peer.botInfo?.flags.contains(.hasWebApp) == true { fields["hasWebApp"] = .bool(true) }
        if displayPeer.isVerified { fields["isVerified"] = .bool(true) }
        if displayPeer.isScam { fields["isScam"] = .bool(true) }
        if displayPeer.isFake { fields["isFake"] = .bool(true) }
        if displayPeer.isPremium { fields["isPremium"] = .bool(true) }
        if displayPeer.emojiStatus != nil {
            fields["hasEmojiStatus"] = .bool(true)
            fields["markWidth"] = .int(Int(PremiumStatusControl.controlSize(displayPeer, false, left: false)?.width ?? 16))
        }
        switch unread {
        case .none: break
        case let .muted(c) where c > 0: fields["unread"] = .int(Int(c)); fields["muted"] = .bool(true)
        case let .unmuted(c) where c > 0: fields["unread"] = .int(Int(c))
        default: break
        }
        if let stats = storyStats, stats.totalCount > 0 {
            fields["storyTotal"] = .int(Int(stats.totalCount))
            fields["storyUnseen"] = .int(Int(stats.unseenCount))
            if stats.hasUnseenCloseFriends { fields["storyCloseFriends"] = .bool(true) }
            if peerIsChannelForum(peer) { fields["isForum"] = .bool(true) }
        }
        if let subscribers { fields["subscribers"] = .int(subscribers) }
        if online { fields["online"] = .bool(true) }
        if let status, !status.isEmpty { fields["status"] = .string(status) }
        if let statusColor, !statusColor.isEmpty { fields["statusColor"] = .string(statusColor) }
        if let adId { fields["adId"] = .string(adId) }
        if let divider { fields["divider"] = .bool(divider) }
        return .record(LoomRecord(fields))
    }

    static func topic(_ item: EngineChatList.Item) -> Value {
        var fields: [String: Value] = [
            "id": .string(topicId(item.index)),
            "peerId": .string(String(item.renderedPeer.peerId.toInt64())),
        ]
        if let info = item.threadData?.info {
            fields["title"] = .string(info.title)
            if let icon = info.icon { fields["icon"] = .int(Int(icon)) }
            fields["iconColor"] = .int(Int(info.iconColor))
            if item.id == .forum(1) { fields["isGeneral"] = .bool(true) }
        } else if let peer = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer() {
            fields["fallbackTitle"] = .string(peer.displayTitle)
            fields["fallbackPeerId"] = .string(String(peer.id.toInt64()))
        }
        if let count = item.readCounters?.count, count > 0 {
            fields["unread"] = .int(Int(count))
            if item.isMuted { fields["muted"] = .bool(true) }
        }
        return .record(LoomRecord(fields))
    }

    static func message(_ message: Message, key: String? = nil, hasThreadInfo: Bool, readState: CombinedPeerReadState?, threadInfo: MessageHistoryThreadData?) -> Value {
        .record(LoomRecord(shape: messageShape, values: [
            hasThreadInfo ? .bool(true) : .null,
            .string(key ?? messageKey(message.id)),
            .string(String(message.id.peerId.toInt64())),
            .int(messageSignature(readState: readState, threadInfo: threadInfo)),
            .int(Int(message.stableVersion)),
        ]))
    }

    static func visibility(_ v: HiddenChatsVisibility) -> Value {
        guard v.isPrivate || !v.hiddenPeerIds.isEmpty else {
            return .record(LoomRecord(["isPrivate": .bool(false), "hiddenIds": .list([])]))
        }
        var fields: [String: Value] = [
            "isPrivate": .bool(v.isPrivate),
            "hiddenIds": .list(v.hiddenPeerIds.map { .string(String($0.toInt64())) }),
        ]
        if let privateIds = v.privatePeerIds {
            fields["privateIds"] = .list(privateIds.map { .string(String($0.toInt64())) })
        }
        return .record(LoomRecord(fields))
    }

    static func postState(_ state: TelegramGlobalPostSearchState?) -> Value {
        guard let state else { return .null }
        return .record(LoomRecord([
            "totalFree": .int(Int(state.totalFreeSearches)),
            "remaining": .int(Int(state.remainingFreeSearches)),
            "price": .int(Int(state.price.value)),
        ]))
    }

    static func targetName(_ target: SearchControllerTarget) -> String {
        switch target {
        case .common: return "common"
        case .forum: return "forum"
        case .savedMessages: return "savedMessages"
        case .community: return "community"
        }
    }

    static func listTypeName(_ listType: SearchTags.ListType?) -> String {
        switch listType {
        case .channels: return "channels"
        case .bots: return "bots"
        case .globalPosts: return "globalPosts"
        case nil: return ""
        }
    }
}

final class ChatListSearchLoomResults {
    struct Placement {
        let key: String
        let token: Int
        let kind: String
        let selectable: Bool
        let peerId: Int64?
        let adId: String?
    }

    private struct Viewport: Equatable {
        let visible: CGRect
        let frame: CGRect
        let offset: CGFloat
        let contentHeight: CGFloat
    }

    private final class WorkerState: LoomRuntimeDelegate {
        let runtime: LoomRuntime
        var payload: ChatListSearchPayload?
        var tokenSeq = 0
        var prevRows: [String: (record: LoomRecord, stamped: Value, token: Int)] = [:]
        var lastShowingPrevious = false
        var lastBuilt: [Value] = []

        init(runtime: LoomRuntime) {
            self.runtime = runtime
            runtime.delegate = self
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            guard name == "evalResult", args.count >= 2 else { return }
            lastShowingPrevious = args[0].isTruthy
            if case let .list(list) = args[1] {
                lastBuilt = list
            } else {
                lastBuilt = []
            }
        }
    }

    private weak var lastWindow: Window?
    private let environment: LoomUIEnvironment?
    private weak var screen: LoomScreenController?
    private let worker = Atomic<WorkerState?>(value: nil)
    private let avatars: any LoomPeerAvatarSource
    private var currentPayload: ChatListSearchPayload?
    private var placements: [String: Placement] = [:]
    private var adPlacements: [String: Data] = [:]
    private var selectable: [String] = []
    private var highlightable: [String] = []
    private var lastSelected = ""
    private var highlighted = ""
    private var impressions: [String: Data] = [:]
    private var visibilityObservers: [NSObjectProtocol] = []
    private var skinObserver: NSObjectProtocol?
    private var checkScheduled = false
    private var lastViewport: Viewport?
    private var wasNearEnd = false
    private var stageEpoch = 0
    private var showingPreviousResults = false
    private var pendingScrollToTop = false
    private var approvalUnlockTimestamp: Int32?
    private var refreshedUnlockTimestamp: Int32?
    private var approvalTimer: Foundation.Timer?
    private weak var context: (any AccountContextProtocol)?
    private var target: SearchControllerTarget = .common(.root)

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
    private var bottomInset: CGFloat { screen?.containerContentInsets.bottom ?? 0 }
    var currentWindow: Window? { screen?.loomView?.window as? Window }
    var menuView: LoomView? { screen?.loomView }
    var payload: ChatListSearchPayload? { currentPayload }
    private let menus = ChatListRowLoomMenu()
    private var adReport: Disposable?

    func reportAd(_ key: String, _ start: (@escaping () -> Void) -> Disposable) {
        guard adReport == nil else { return }
        var finished = false
        screen?.loomView?.publish("reportingAd", .string(key))
        let work = start { [weak self] in
            finished = true
            self?.adReport = nil
            self?.screen?.loomView?.publish("reportingAd", .string(""))
        }
        if !finished { adReport = work }
    }
    var isInteractive: Bool {
        guard onStage, let view = screen?.loomView, let window = view.window, window.isVisible, !window.isMiniaturized else { return false }
        return !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
    }
    init(context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil) {
        let provider = context as? LoomUIContextProviding
        let images = ChatListLoomRows.RowImages(account: context.account, fallback: provider?.loomImages)
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: images, placeholderFont: ChatListLoomRows.avatarFont)
        avatars.loadsPlaceholdersSynchronously = true
        images.avatars = avatars
        self.environment = environment ?? provider?.loomUI
        self.context = context
    }

    deinit {
        adReport?.dispose()
        _ = worker.swap(nil)
        approvalTimer?.invalidate()
        visibilityObservers.forEach(NotificationCenter.default.removeObserver)
        if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) }
    }

    func makeScreen(frame: CGRect, target: SearchControllerTarget, stage: @escaping (String) -> Void = { _ in }) -> LoomScreenController? {
        guard let context, let environment else { return nil }
        self.target = target
        let smoothText = context.window.backingScaleFactor == 1
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        LoomListCommand.content(libraries) { [weak self] key, token, width in
            guard let self, self.placements[key]?.token == token else { return .null }
            return self.messageContent(key: key, token: token, size: CGSize(width: width, height: 0))
        }
        let avatars = self.avatars
        guard let screen = LoomScreens.make(.bundled(id: "chatlist.search", bundle: .module), environment: environment, account: context, title: localizedString("Telegram.SearchController"), state: ["smoothText": .bool(smoothText), "tokens": LoomSkinHost.chat?.tokens ?? .record(LoomRecord())], libraries: libraries, layers: { [weak avatars] element in
            if element.style.image.hasPrefix(ChatListLoomBody.TopicIconLayer.prefix) {
                return ChatListLoomBody.TopicIconLayer(context: context)
            }
            if element.style.image.hasPrefix(LoomEmojiStatusLayer.prefix) {
                return LoomEmojiStatusLayer.make(element, avatars: avatars as? any LoomPeerLookup, context: context)
            }
            return nil
        }, images: avatars) as? LoomScreenController else { return nil }
        screen._frameRect = frame
        screen.isEmbeddedPage = true
        let accountMedia = screen.media
        screen.media = { element, changed in
            element.style.image.hasPrefix(LoomEmojiStatusLayer.prefix) ? nil : accountMedia?(element, changed)
        }
        self.screen = screen
        if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) }
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in
            self?.screen?.loomView?.publish("tokens", LoomSkinHost.chat?.tokens ?? .record(LoomRecord()))
        }
        let miniAppMenu = ChatListMiniAppMenu()
        screen.onEvent = { [weak self] action, args in
            guard let self else { return }
            if action == "connect" {
                if let view = self.screen?.loomView { self.connect(view) }
                stage(action)
                return
            }
            if action == "enter" || action == "leave" || action == "top" {
                stage(action)
                return
            }
            if action == "searchMenuSelection", let id = args.first {
                self.menus.pick(id)
                return
            }
            if action == "searchMenuHover", let id = args.first {
                self.menus.hover(id)
                return
            }
            guard let key = args.first?.asString, let token = args.dropFirst().first?.asInt else { return }
            if action == "miniAppMenu" {
                guard self.current(key, token: token) != nil,
                      let text = args.dropFirst(2).first?.asString, let view = self.screen?.loomView else { return }
                miniAppMenu.show(key: key, text: text, in: view)
                return
            }
            if action == "separator", (key == "separator.-1" || key == "separator.10000") {
                guard self.current(key, token: token) != nil else { return }
                self.toggleReveal(section: key == "separator.10000" ? "globalPeers" : "channels")
                return
            }
            self.onAction?(action, key, token, args.dropFirst(2).first?.asString ?? "")
        }
        return screen
    }

    private func connect(_ view: LoomView) {
        let backgroundWorker = WorkerState(runtime: LoomRuntime(document: view.runtime.document, environment: view.runtime.environment, trust: .app))
        _ = worker.swap(backgroundWorker)
        view.onWindowChange = { [weak self] change in
            guard let self, let view = self.screen?.loomView else { return }
            if case let .attachment(window) = change {
                let previous = self.lastWindow
                self.lastWindow = window as? Window
                self.observeWindow(old: previous, new: self.lastWindow)
            }
            if let window = view.window {
                view.publish("smoothText", .bool(window.backingScaleFactor == 1))
            }
        }
        ChatListDropTarget.register(view) { [weak self, weak view] point in
            guard let self, !self.showingPreviousResults, self.isInteractive, let view else { return nil }
            return view.chatListDropTarget(atWindowPoint: point) { id in
                if let msgRef = self.currentPayload?.messagesByKey[id],
                   let chat = msgRef.message.peers[msgRef.message.id.peerId] {
                    return .message(msgRef.message, chat: chat)
                }
                return self.peerForKey(id).map(ChatListDropTarget.Item.peer)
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
    }

    func peerForKey(_ key: String) -> Peer? {
        guard let payload = currentPayload, let peerId = placements[key]?.peerId else { return nil }
        if let rendered = payload.renderedPeersById[peerId] {
            guard rendered.chatOrMonoforumMainPeer != nil else { return nil }
            return rendered.peer
        }
        return payload.peersById[peerId]
    }

    func adForKey(_ key: String) -> AdPeer? {
        guard let adId = placements[key]?.adId, !adId.isEmpty else { return nil }
        return currentPayload?.adsById[adId]
    }

    private func runWorkerAction(_ name: String, _ args: [Value]) {
        let worker = self.worker
        prepareQueue.async { [weak self] in
            guard let state = worker.with({ $0 }), let payload = state.payload else { return }
            state.lastShowingPrevious = false
            state.lastBuilt = []
            _ = state.runtime.handle(name, args + [payload.raw])
            let evaluated = Self.extractEvaluated(from: state, payload: payload)
            DispatchQueue.main.async {
                self?.apply(evaluated, location: nil, scrollToTop: false, keepSelection: true)
            }
        }
    }

    func toggleReveal(section: String) {
        runWorkerAction("toggleReveal", [.string(section)])
    }

    func excludeAd(_ opaqueId: Data, all: Bool) {
        runWorkerAction("excludeAd", [.string(opaqueId.base64EncodedString()), .bool(all)])
    }

    func evaluateOnPrepareQueue(_ payload: ChatListSearchPayload) -> ChatListSearchEvaluated {
        guard let state = worker.with({ $0 }) else {
            return ChatListSearchEvaluated(payload: payload, records: [], showingPrevious: false, placements: [:], adPlacements: [:], selectable: [], highlightable: [])
        }
        state.lastShowingPrevious = false
        state.lastBuilt = []
        _ = state.runtime.handle("evalRaw", [payload.raw, .bool(true)])
        let evaluated = Self.extractEvaluated(from: state, payload: payload)
        if !evaluated.showingPrevious {
            state.payload = payload
        }
        return evaluated
    }

    private static func equalIgnoringToken(_ a: LoomRecord, _ b: LoomRecord, tokenIndex: Int?) -> Bool {
        guard a.shape === b.shape else { return false }
        let av = a.values
        let bv = b.values
        let count = av.count
        if count != bv.count { return false }
        for i in 0..<count where i != tokenIndex {
            if av[i] != bv[i] { return false }
        }
        return true
    }

    private static func extractEvaluated(from state: WorkerState, payload: ChatListSearchPayload) -> ChatListSearchEvaluated {
        if state.lastShowingPrevious {
            state.lastBuilt = []
            return ChatListSearchEvaluated(payload: payload, records: [], showingPrevious: true, placements: [:], adPlacements: [:], selectable: [], highlightable: [])
        }
        var built: [Value] = []
        swap(&built, &state.lastBuilt)
        let count = built.count
        state.tokenSeq += 1
        let seq = state.tokenSeq
        var stamped: [Value] = []
        stamped.reserveCapacity(count)
        var nextPrev = [String: (record: LoomRecord, stamped: Value, token: Int)](minimumCapacity: count)
        var next = [String: Placement](minimumCapacity: count)
        var nextAds: [String: Data] = [:]
        var nextSelectable: [String] = []
        nextSelectable.reserveCapacity(count)
        let hasAds = !payload.adsById.isEmpty
        var cachedShape: LoomShape?
        var idIdx: Int?
        var kindIdx: Int?
        var peerIdIdx: Int?
        var adIdIdx: Int?
        var tokenIdx: Int?
        for i in 0..<count {
            var item = Value.null
            swap(&item, &built[i])
            guard case let .record(rawRecord) = item else {
                stamped.append(item)
                continue
            }
            let shape = rawRecord.shape
            if shape !== cachedShape {
                cachedShape = shape
                idIdx = shape.index(of: "id")
                kindIdx = shape.index(of: "kind")
                peerIdIdx = shape.index(of: "peerId")
                adIdIdx = shape.index(of: "adId")
                tokenIdx = shape.index(of: "token")
            }
            guard let iIdx = idIdx, let kIdx = kindIdx,
                  let key = rawRecord.values[iIdx].asString,
                  let kind = rawRecord.values[kIdx].asString else {
                stamped.append(item)
                continue
            }
            let peerId = peerIdIdx.flatMap { rawRecord.values[$0].asString }.flatMap(Int64.init)
            let adId = hasAds ? adIdIdx.flatMap { rawRecord.values[$0].asString } : nil
            let token: Int
            let outRecord: LoomRecord
            let outValue: Value
            if let prev = state.prevRows[key], equalIgnoringToken(prev.record, rawRecord, tokenIndex: tokenIdx) {
                token = prev.token
                outRecord = prev.record
                outValue = prev.stamped
            } else {
                token = seq
                item = .null
                var copy = rawRecord
                copy["token"] = .int(token)
                outRecord = copy
                outValue = .record(copy)
            }
            stamped.append(outValue)
            nextPrev[key] = (record: outRecord, stamped: outValue, token: token)
            let isSelectable = kind == "peer" || kind == "message" || kind == "topic" || kind == "popular" || kind == "stories"
            next[key] = Placement(key: key, token: token, kind: kind, selectable: isSelectable, peerId: peerId, adId: adId)
            if let adId, !adId.isEmpty, let ad = payload.adsById[adId] {
                nextAds[key] = ad.opaqueId
            }
            if isSelectable { nextSelectable.append(key) }
        }
        state.prevRows = nextPrev
        let highlightable = nextSelectable.filter { $0 != "popular" }
        return ChatListSearchEvaluated(payload: payload, records: stamped, showingPrevious: false, placements: next, adPlacements: nextAds, selectable: nextSelectable, highlightable: highlightable)
    }

    func showRowMenu(_ menu: ChatListRowMenu, event: NSEvent) {
        guard let screen, let view = screen.loomView, let context else { return }
        var options = LoomMenuOptions(event: event)
        options.images = ChatListRowLoomMenu.emojiImages(context: context)
        menus.present(menu, in: view, options: options) { record in
            _ = screen.handle("rowMenu", [record])
        }
    }

    private func observeWindow(old: Window?, new: Window?) {
        if new == nil { adReport?.dispose() }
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
        showingPreviousResults = keepVisible
        pendingScrollToTop = false
        approvalUnlockTimestamp = nil
        refreshedUnlockTimestamp = nil
        updateApprovalCountdown()
        lastViewport = nil
        adPlacements.removeAll()
        impressions.removeAll()
        wasNearEnd = false
        if !highlighted.isEmpty { clearHighlight() }
        let worker = self.worker
        prepareQueue.async {
            guard let state = worker.with({ $0 }) else { return }
            _ = state.runtime.handle("invalidate", [.bool(keepVisible)])
            if !keepVisible {
                state.payload = nil
                state.prevRows.removeAll()
            }
        }
        if !keepVisible {
            currentPayload = nil
            placements.removeAll()
            avatars.replacePeers([Peer]())
            selectable.removeAll()
            highlightable.removeAll()
            clearSelection()
            screen?.loomView?.publish("results", .list([]))
        }
        updateVisibilityObserver()
    }

    func current(_ key: String, token: Int) -> Placement? {
        guard !showingPreviousResults, isInteractive, let placement = placements[key], placement.token == token else { return nil }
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
        let view = screen?.loomView
        return StoryInitialIndex(peerId: peerId, id: nil, messageId: nil, transitionSlot: { [weak self, weak view] requestedPeer, _, _ in
            guard requestedPeer == peerId, self?.isInteractive == true else { return nil }
            return view?.interactionView(id: "avatar-" + key).map(ObjectIdentifier.init)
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

    func apply(_ evaluated: ChatListSearchEvaluated, location: ChatLocation?, scrollToTop: Bool, keepSelection: Bool) {
        if evaluated.showingPrevious {
            pendingScrollToTop = pendingScrollToTop || scrollToTop
            return
        }
        showingPreviousResults = false
        let resetScroll = pendingScrollToTop || scrollToTop
        pendingScrollToTop = false
        currentPayload = evaluated.payload
        avatars.replacePeers(evaluated.payload.allPeers)
        let adsChanged = evaluated.adPlacements != adPlacements || !evaluated.adPlacements.isEmpty
        placements = evaluated.placements
        adPlacements = evaluated.adPlacements
        selectable = evaluated.selectable
        highlightable = evaluated.highlightable
        impressions = impressions.filter { adPlacements[$0.key] == $0.value }
        if placements[highlighted] == nil { clearHighlight() }
        if placements[lastSelected] == nil || (!keepSelection && location == nil) { clearSelection() }
        if case let .peer(peerId) = location, placements[lastSelected]?.kind != "message" {
            let raw = peerId.toInt64()
            if let key = ["global.\(raw)", "local.\(raw)"].first(where: { placements[$0] != nil }) {
                select(key)
            } else if !keepSelection, let selectedPeer = placements[lastSelected]?.peerId, selectedPeer != raw {
                clearSelection()
            }
        }
        _ = screen?.handle("setResults", [.list(evaluated.records)])
        if resetScroll { self.scrollToTop() }
        let unlock = evaluated.payload.unlockTimestamp
        let approvalChanged = approvalUnlockTimestamp != unlock
        if approvalChanged {
            approvalUnlockTimestamp = unlock
            updateApprovalCountdown()
        }
        updateVisibilityObserver()
        scheduleVisibilityCheck(force: adsChanged || approvalChanged)
    }

    var isAllLoading: Bool {
        let records = screen?.loomView?.runtime.value(of: "results")?.asList ?? []
        return !records.isEmpty && records.allSatisfy { item in
            if case let .record(fields) = item { return fields["id"]?.asString == "loading" }
            return false
        }
    }

    private func updateApprovalCountdown() {
        guard isInteractive, let context, let unlock = approvalUnlockTimestamp else {
            approvalTimer?.invalidate()
            approvalTimer = nil
            screen?.loomView?.publish("countdown", .string(""))
            return
        }
        let remaining = max(0, Int(unlock) - Int(context.timestamp))
        screen?.loomView?.publish("countdown", .string(L.globalSearch.emptyTitleFreeUnlocksIn(timerText(remaining))))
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
        guard let view = screen?.loomView else { return }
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
        guard let view = screen?.loomView, !view.hasPendingUpdate, let scroll = view.firstScroll() else { return nil }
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
        guard let view = screen?.loomView else { return }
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
        screen?.loomView?.publish("highlighted", .string(""))
    }

    func clearSelection() { select("") }

    func select(_ key: String) {
        lastSelected = key
        screen?.loomView?.publish("selected", .string(key))
    }

    func scrollToTop() {
        guard let view = screen?.loomView, let scroll = view.firstScroll() else { return }
        view.scroll(scroll, by: -scroll.scrollOffset.y)
    }

    func moveHighlight(_ direction: Int) {
        guard !showingPreviousResults else { return }
        let next = nextKey(in: highlightable, after: highlighted, direction: direction, wraps: false)
        let key = next == lastSelected ? nextKey(in: highlightable, after: lastSelected, direction: direction, wraps: false) : next
        guard let key else { return }
        highlighted = key
        screen?.loomView?.publish("highlighted", .string(key))
        screen?.loomView?.revealWhenReady(id: key, flash: false)
    }

    func keyboardSelection(direction: Int? = nil, wraps: Bool = false, first: Bool = true) -> Placement? {
        guard !showingPreviousResults else { return nil }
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

    private func messageContent(key: String, token: Int, size: CGSize) -> Value {
        autoreleasepool {
            guard let context, let ref = currentPayload?.messagesByKey[key],
                  let item = makeSearchMessageRow(ref, context: context, target: target, initialSize: size) else { return .null }
            return Self.messageRecord(item, key: key, token: token, accountPeerId: context.peerId)
        }
    }

    static func messageRecord(_ item: ChatListMessageRowItem, key: String, token: Int, accountPeerId: PeerId) -> Value {
        guard let captions = item.searchCaptions else { return .null }
        let title = captions.title ?? ""
        let date = captions.date ?? ""
        let previewTop: CGFloat = captions.titleHeight + item.margin + 1
        var fields: [String: Value] = [
            "id": .string(key), "token": .int(token), "kind": .string("message"),
            "height": .double(item.height), "title": .string(title), "date": .string(date), "messageFacts": .bool(true),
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
            let size = theme.icons[.secretImage].backingSize
            fields["secret"] = .record([
                "width": .double(size.width), "height": .double(size.height),
                "titleColor": .string("accent")
            ])
        }
        if let forum = captions.forum {
            fields["forum"] = .string(forum)
        }
        if let author = captions.author {
            fields["authorName"] = .string(author)
            fields["authorAvatar"] = captions.authorAvatar.map(Value.string) ?? .null
            fields["chatNameWidth"] = .double(item.chatNameWidth)
        }
        if let preview = captions.preview {
            fields["previewModel"] = preview.loomModel()
        }
        if let peer = item.peer {
            fields["peerKind"] = .string(peer.id == accountPeerId ? "" : ChatListLoomRows.peerKind(peer, topic: item.isTopic, forum: item.isForum))
            if item.leftInset >= 70 {
                fields["avatar"] = .string(peer.id == accountPeerId ? ChatListLoomRows.savedAvatar : LoomPeerAvatars.name(peer.id))
            } else if case let .topic(id, data) = item.mode {
                let icon = "\(data.info.icon ?? 0):\(data.info.iconColor):\(id == 1 ? 1 : 0):\(data.info.title)"
                fields["topicIcon"] = .string("chatlist-topic:0:" + icon)
                fields["topicIconActive"] = .string("chatlist-topic:1:" + icon)
            }
            if peer.id != accountPeerId, !item.isTopic {
                if peer.isVerified { fields["verification"] = .string("icon.peerVerified") }
                else if peer.isScam { fields["verification"] = .string("icon.peerScam") }
                else if peer.isFake { fields["verification"] = .string("icon.peerFake") }
                else if peer.isPremium { fields["verification"] = .string("icon.peerPremium") }
                if peer.emojiStatus != nil {
                    fields["mark"] = .string("peerStatus:\(peer.id.toInt64())")
                    fields["markWidth"] = .int(Int(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 16))
                }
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
}
