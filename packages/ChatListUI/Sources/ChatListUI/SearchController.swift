import Cocoa
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChats
import AppAnalytics
import LoomCore
import LoomUI
import FeatureNavigation
import InputDataUI

extension SearchMessagesLocation {
    public func withUpdatedSouce(_ source: SearchControllerMessaagesSourceValue) -> SearchMessagesLocation {
        switch self {
        case let .general(_, groupId, tags, minDate, maxDate, folderId, communityId):
            return .general(scope: source.scope, groupId: groupId, tags: tags, minDate: minDate, maxDate: maxDate, folderId: folderId, communityId: communityId)
        default:
            return self
        }
    }
}

public enum UnreadSearchBadge: Equatable {
    case none
    case muted(Int32)
    case unmuted(Int32)
}

func searchMessagePeer(_ message: Message, target: SearchControllerTarget, accountPeerId: PeerId) -> (RenderedPeer, PeerId?) {
    var peer = RenderedPeer(message: message)
    if let group = message.peers[message.id.peerId] as? TelegramGroup, let migrationReference = group.migrationReference {
        if let channelPeer = message.peers[migrationReference.peerId] {
            peer = RenderedPeer(peer: channelPeer)
        }
    }
    guard case .savedMessages = target else { return (peer, nil) }
    let sourcePeerId = message.threadId.map(PeerId.init) ?? message.sourceReference?.messageId.peerId ?? message.forwardInfo?.source?.id ?? message.forwardInfo?.author?.id ?? (message.forwardInfo == nil ? accountPeerId : PeerId(anonymousSavedMessagesId))
    if let sourcePeer = message.peers[sourcePeerId] {
        peer = RenderedPeer(peer: sourcePeer)
    } else if sourcePeerId.isAnonymousSavedMessages {
        peer = RenderedPeer(peer: TelegramUser(id: sourcePeerId, accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }
    return (peer, sourcePeerId)
}

func makeSearchMessageRow(_ ref: ChatListSearchMessageRef, context: any AccountContextProtocol, target: SearchControllerTarget, initialSize: NSSize) -> ChatListMessageRowItem? {
    let message = ref.message
    let (peer, savedSource) = searchMessagePeer(message, target: target, accountPeerId: context.peerId)
    let mode: ChatListRowItem.Mode
    let id: EngineChatList.Item.Id
    if let sourcePeerId = savedSource {
        id = .chatList(sourcePeerId)
        mode = .savedMessages(sourcePeerId.toInt64())
    } else if let data = ref.threadInfo, let threadId = message.threadId {
        mode = .topic(threadId, data)
        id = .forum(threadId)
    } else {
        id = .chatList(message.id.peerId)
        mode = .chat
    }
    let titleMode: ChatListRowItem.TitleMode = target.isForum ? .normal : .forumInfo
    return ChatListMessageRowItem(initialSize, context: context, message: message, id: id, renderedPeer: peer, readState: ref.readState, mode: mode, titleMode: titleMode)
}

private func searchSponsoredRowMenu(_ adPeer: AdPeer, context: any AccountContextProtocol, report: @escaping ((@escaping () -> Void) -> Disposable) -> Void, removeAd: @escaping (AdPeer, Bool) -> Void) -> ChatListRowMenu {
    let record: [String: Value] = [
        "kind": .string("ad"),
        "premiumIsBlocked": .bool(context.premiumIsBlocked),
    ]
    return ChatListRowMenu(record: .record(LoomRecord(record)), perform: { id in
        switch ChatListRowMenu.action(id) {
        case "adAbout":
            LoomScreens.present("monetization.fragment_ads_info", context: context, state: ["searchAd": true])
        case "adReport":
            let request = context.engine.messages.reportAdMessage(opaqueId: adPeer.opaqueId, option: nil)
            report { finished in (request |> deliverOnMainQueue |> afterDisposed(finished)).start(next: { result in
                switch result {
                case .reported:
                    LoomAppUI.toast(L.chatMessage.sponsoredReportAready, for: context.window)
                case .adsHidden:
                    break
                case let .options(title, options):
                    AppActions.perform(.featureShowSponsoredReport, context, (context.window, title, L.chatMessage.sponsoredReportLearnMore, L.chatMessage.sponsoredReport, SponsoredReportPage(title: L.chatMessage.sponsoredReportOptionTitle, options: options.map { .init(text: $0.text, id: $0.option) }), { report in
                        return context.engine.messages.reportAdMessage(opaqueId: adPeer.opaqueId, option: report.id) |> `catch` { _ in
                            return .single(.reported)
                        } |> deliverOnMainQueue |> map { result -> SponsoredReportPage? in
                            switch result {
                            case let .options(_, options):
                                return SponsoredReportPage(title: report.text, options: options.map { .init(text: $0.text, id: $0.option) })
                            case .reported:
                                LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: context.window)
                                removeAd(adPeer, false)
                                return nil
                            case .adsHidden:
                                return nil
                            }
                        }
                    }))
                }
            }, error: { error in
                switch error {
                case .premiumRequired:
                    AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noAds, true, nil, nil))
                case .generic:
                    LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                }
            }) }
        case "adRemove":
            if context.isPremium {
                _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
                removeAd(adPeer, true)
                LoomAppUI.toast(L.chat.disableAdTooltip, for: context.window)
            } else {
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noAds, true, nil, nil))
            }
        default:
            break
        }
    })
}

public struct AppSearchOptions: OptionSet {
    public var rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let messages = AppSearchOptions(rawValue: 1)
    public static let chats = AppSearchOptions(rawValue: 2)
}

public struct SearchTags: Hashable {
    public enum ListType: String {
        case channels
        case bots
        case globalPosts
    }
    public let messageTags: MessageTags?
    public let peerTag: PeerId?
    public let listType: ListType?
    public let text: String?
    public let publicPosts: Bool
    public let myMessages: Bool
    public init(messageTags: MessageTags?, peerTag: PeerId?, listType: ListType? = nil, text: String? = nil, publicPosts: Bool = false, myMessages: Bool = false) {
        self.messageTags = messageTags
        self.peerTag = peerTag
        self.listType = listType
        self.text = text
        self.publicPosts = publicPosts
        self.myMessages = myMessages
    }
    public var isEmpty: Bool {
        messageTags == nil && peerTag == nil && text == nil
    }
    public func scope(_ value: SearchControllerMessaagesSourceValue, allowPaidStars: Int64? = nil) -> TelegramSearchPeersScope {
        switch listType {
        case .channels: return .channels
        case .bots: return .everywhere
        case .globalPosts: return .globalPosts(allowPaidStars: allowPaidStars.flatMap(Int.init))
        case nil: return value.scope
        }
    }
    public func location(_ value: SearchControllerMessaagesSourceValue, allowPaidStars: Int64? = nil, communityId: PeerId? = nil) -> SearchMessagesLocation {
        if let peerTag {
            return .peer(peerId: peerTag, fromId: nil, tags: messageTags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
        }
        return .general(scope: scope(value, allowPaidStars: allowPaidStars), groupId: nil, tags: messageTags, minDate: nil, maxDate: nil, folderId: nil, communityId: communityId)
    }
}

struct SearchScope: Equatable {
    let query: String
    let tags: SearchTags?
    let approvedGlobalPostQuery: ApprovedGlobalPostQueryState?
    let messagesSource: SearchControllerMessaagesSourceValue
}

struct SearchMessagesCache: Equatable {
    let scope: SearchScope
    let messages: CachedSearchMessages
    var pageRequest: Int? = nil
}

struct ApprovedGlobalPostQueryState: Equatable {
    var query: String
    var price: StarsAmount?
    init(query: String, price: StarsAmount?) {
        self.query = query
        self.price = price
    }
}

public enum SearchControllerMessaagesSourceValue: String {
    case allChats
    case privateChats
    case groupChats
    case channels

    public var id: String { rawValue }

    public init?(id: String) {
        self.init(rawValue: id)
    }

    public var scope: TelegramSearchPeersScope {
        switch self {
        case .allChats: return .everywhere
        case .privateChats: return .privateChats
        case .groupChats: return .groups
        case .channels: return .channels
        }
    }
}

enum SearchControllerTarget {
    case common(PeerGroupId)
    case forum(PeerId)
    case savedMessages(PeerId)
    case community(PeerId)
    var isCommon: Bool {
        if case .common = self { return true }
        return false
    }
    var isForum: Bool {
        switch self {
        case .forum, .savedMessages: return true
        case .common, .community: return false
        }
    }
}

final class ChatListSearchSession<Context: AccountContextProtocol>: NSObject {
    typealias Target = SearchControllerTarget
    typealias MessaagesSourceValue = SearchControllerMessaagesSourceValue

    private weak var screen: LoomScreenController?
    private var window: Window? { screen?.window }

    static func binding(_ controller: LoomScreenHost?) -> ChatListSearchSession? {
        (controller as? LoomScreenController)?.hostObject("chatlist.search")
    }

    private let context: Context
    private let target: Target
    private let options: AppSearchOptions
    private let communityId: PeerId?
    private let open: (UIChatListEntryId?, MessageId?, Bool) -> Void
    private let loomSearch: ChatListSearchLoomResults
    private let loomInput = ValuePromise<ChatListSearchInput>(ignoreRepeated: true)
    private let searchMessagesState = ValuePromise<SearchMessagesCache?>(nil)
    private let globalStorySearchState = Promise<StoryListContext.State?>(nil)
    private let disposable = MetaDisposable()
    private let globalDisposable = MetaDisposable()
    private let refreshGlobalPostSearchStateDisposable = MetaDisposable()
    private let searchMenu = MetaDisposable()

    private var query: String?
    private var messagesSource: MessaagesSourceValue = .allChats
    private var approvedGlobalPostQuery: ApprovedGlobalPostQueryState?
    private var selectedForumIcon: Int64?
    private var globalStorySearchContext: SearchStoryListContext?
    private var pendingCachedSearch: (query: String, messages: CachedSearchMessages)?
    private var revision = 0
    private var resultsScope: SearchScope?
    private var currentMessagesSearchState: (SearchMessagesResult, SearchMessagesState)?
    private var requestedPage: SearchMessagesState?
    private var pendingPage: Int?
    private var lastPageRequest = 0
    private var highlightEnabled = true
    private var marked = false
    private var awaitingRows = false
    private var pendingReturn = false
    private var scrollupOnNextTransition = false

    weak var owningSearchField: ChatListSearchField?
    var setPeerAsTag: ((Peer?) -> Void)? = nil
    let isLoading = Promise<Bool>(false)
    private(set) var searchTags: SearchTags?
    var hasInteractiveLoomResults: Bool { loomSearch.isInteractive }

    private var searchScope: SearchScope {
        SearchScope(query: query ?? "", tags: searchTags, approvedGlobalPostQuery: approvedGlobalPostQuery, messagesSource: messagesSource)
    }
    private var hasResultsForScope: Bool { resultsScope == searchScope }

    static func make(context: Context, open: @escaping (UIChatListEntryId?, MessageId?, Bool) -> Void, options: AppSearchOptions = [.chats, .messages], frame: NSRect = NSZeroRect, target: Target = .common(.root), communityId: PeerId? = nil, tags: SearchTags = .init(messageTags: nil, peerTag: nil)) -> LoomScreenController? {
        let session = ChatListSearchSession(context: context, open: open, options: options, target: target, communityId: communityId, tags: tags)
        guard let screen = session.loomSearch.makeScreen(frame: frame, target: target, stage: { [weak session] event in
            session?.stage(event)
        }) else { return nil }
        session.screen = screen
        _ = screen.hostObject("chatlist.search") { session }
        screen.analyticsScreen = tags.text != nil ? AnalyticsScreen.searchHashtag : AnalyticsScreen.search
        return screen
    }

    private init(context: Context, open: @escaping (UIChatListEntryId?, MessageId?, Bool) -> Void, options: AppSearchOptions, target: Target, communityId: PeerId?, tags: SearchTags) {
        self.context = context
        self.open = open
        self.options = options
        self.target = target
        self.communityId = communityId
        self.searchTags = tags
        self.loomSearch = ChatListSearchLoomResults(context: context)
        super.init()
        globalDisposable.set((context.globalPeerHandler.get() |> deliverOnMainQueue).start(next: { [weak self] peerId in
            if peerId == nil { self?.loomSearch.clearSelection() }
        }))
        reviseLoomInput()
    }

    deinit {
        searchMenu.dispose()
        globalDisposable.dispose()
        disposable.dispose()
        refreshGlobalPostSearchStateDisposable.dispose()
    }

    private func reviseLoomInput(keepApproval: Bool = false) {
        revision += 1
        if !keepApproval { approvedGlobalPostQuery = nil }
        resultsScope = nil
        marked = false
        searchMenu.set(nil)
        requestedPage = nil
        pendingPage = nil
        currentMessagesSearchState = nil
        searchMessagesState.set(nil)
        loomSearch.invalidate(keepVisible: true)
        awaitingRows = true
        pendingReturn = false
        let scope = searchScope
        if let cached = pendingCachedSearch, cached.query == scope.query, scope.tags?.publicPosts == true {
            pendingCachedSearch = nil
            setCachedMessages(cached.messages)
        }
        loomInput.set(.init(revision: revision, scope: scope, forumIcon: selectedForumIcon))
    }

    func updateSearchTags(_ globalTags: SearchTags) {
        let storySourceChanged = globalTags.peerTag != searchTags?.peerTag || globalTags.publicPosts != searchTags?.publicPosts
        let changed = searchTags != globalTags
        searchTags = globalTags
        if storySourceChanged { updateGlobalStorySearch() }
        if changed { reviseLoomInput() }
        let screen = globalTags.text != nil ? AnalyticsScreen.searchHashtag : AnalyticsScreen.search
        if let host = self.screen, host.analyticsScreen != screen {
            host.analyticsScreen = screen
            if host.isLoaded(), host.view.window != nil {
                Analytics.shared.screens.show(ObjectIdentifier(host), screen: screen)
            }
        }
    }

    func setCachedMessages(_ cached: CachedSearchMessages, query: String? = nil) {
        if let query, query != self.query || searchTags?.publicPosts != true {
            pendingCachedSearch = (query, cached)
            return
        }
        searchMessagesState.set(SearchMessagesCache(scope: searchScope, messages: cached))
    }

    func request(with query: String?) {
        let prev = self.query
        if query == self.query { return }
        highlightEnabled = true
        marked = false
        self.query = query
        if !(prev == nil && query == "") {
            scrollupOnNextTransition = true
        }
        updateGlobalStorySearch()
        reviseLoomInput()
    }

    func updateForumTopicIcon(_ fileId: Int64?) {
        scrollupOnNextTransition = true
        if selectedForumIcon != fileId {
            selectedForumIcon = fileId
            reviseLoomInput()
        }
    }

    private func updateGlobalStorySearch() {
        if let query, query.hasPrefix("#") || query.hasPrefix("$"), query.length > 1, searchTags?.publicPosts == true || searchTags?.peerTag != nil {
            let storyContext = SearchStoryListContext(account: context.account, source: .hashtag(searchTags?.peerTag, query))
            globalStorySearchContext = storyContext
            globalStorySearchState.set(storyContext.state |> map(Optional.init))
        } else {
            globalStorySearchState.set(.single(nil))
            globalStorySearchContext = nil
        }
    }

    private func connect() {
        guard let screen else { return }
        loomSearch.onAction = { [weak self] action, key, token, detail in
            self?.handleLoomResult(action, key: key, token: token, detail: detail)
        }
        loomSearch.onLeaveEnd = { [weak self] in
            guard let self, self.pendingPage == nil else { return }
            self.requestedPage = nil
        }
        loomSearch.onAdImpression = { [weak self] id in
            self?.context.engine.messages.markAdAsSeen(opaqueId: id)
        }
        loomSearch.onApprovalUnlock = { [weak self] in
            self?.refreshGlobalPostSearchState()
        }
        loomSearch.onWindowChanged = { [weak self] old, new in
            self?.installLoomKeys(from: old, to: new)
        }

        request(with: nil)
        if searchTags?.listType == .globalPosts {
            refreshGlobalPostSearchState()
        }

        let context = self.context
        let loomSearch = self.loomSearch
        let sources = ChatListSearchSources(context: context, target: target, options: options, communityId: communityId, pages: searchMessagesState.get(), stories: globalStorySearchState.get(), completePage: { [weak self] request in
            self?.completePage(request)
        })
        let appearanceToken = Atomic(value: 0)
        let appearance = appearanceSignal |> map { ($0, appearanceToken.modify { $0 + 1 }) }
        let stage = screen.viewOnStage |> filter { $0 } |> distinctUntilChanged
        let items = combineLatest(stage, loomInput.get()) |> mapToSignal { _, input in
            sources.raw(input) |> map { ($0, input) }
        }
        let updates = combineLatest(queue: prepareQueue, items, appearance, context.globalPeerHandler.get() |> distinctUntilChanged, HiddenChatsContext.context(for: context.account).visibility)
        |> map { value, appearance, location, visibility in
            var (output, input) = value
            if case var .record(record) = output.payload.raw {
                record["visibility"] = ChatListSearchRaw.visibility(visibility)
                record["appearance"] = .int(appearance.1)
                output.payload.raw = .record(record)
            }
            return (loomSearch.evaluateOnPrepareQueue(output.payload), output, input, output.clearsLocation ? nil : location)
        }
        |> deliverOnMainQueue
        disposable.set(updates.start(next: { [weak self] evaluated, output, input, location in
            self?.apply(evaluated, output: output, input: input, location: location)
        }))
    }

    private func refreshGlobalPostSearchState() {
        refreshGlobalPostSearchStateDisposable.set(context.engine.messages.refreshGlobalPostSearchState().startStrict())
    }

    private func apply(_ evaluated: ChatListSearchEvaluated, output: SearchRawOutput, input: ChatListSearchInput, location: ChatLocation?) {
        guard input.revision == revision, input.scope == searchScope else { return }
        resultsScope = input.scope
        isLoading.set(.single(output.loading))
        let previousPage = currentMessagesSearchState
        currentMessagesSearchState = output.messageResult.flatMap { result in output.messageState.map { (result, $0) } }
        let canPage = !target.isForum && output.messageState != nil && output.messageResult?.completed == false
        loomSearch.onNearEnd = canPage ? { [weak self] in self?.pageLoomSearch() } : nil
        loomSearch.apply(evaluated, location: location, scrollToTop: scrollupOnNextTransition, keepSelection: searchTags?.listType != nil)
        if !loomSearch.isAllLoading {
            awaitingRows = false
            if pendingReturn {
                pendingReturn = false
                openKeyboardSelection()
            }
        }
        if canPage && (previousPage?.1 != output.messageState || previousPage?.0.completed != false) {
            loomSearch.scheduleVisibilityCheck()
        }
        scrollupOnNextTransition = false
    }

    private func completePage(_ request: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingPage == request else { return }
            self.pendingPage = nil
            self.loomSearch.scheduleVisibilityCheck()
        }
    }

    private func pageLoomSearch() {
        guard loomSearch.isInteractive, hasResultsForScope, !target.isForum, pendingPage == nil,
              let (result, cursor) = currentMessagesSearchState, !result.completed,
              requestedPage != cursor else { return }
        lastPageRequest += 1
        pendingPage = lastPageRequest
        requestedPage = cursor
        searchMessagesState.set(.init(scope: searchScope, messages: .init(result: result, state: cursor), pageRequest: lastPageRequest))
    }

    private func installLoomKeys(from old: Window?, to new: Window?) {
        old?.removeAllHandlers(for: self)
        guard let new else { return }
        for direction in [-1, 1] {
            new.set(handler: { [weak self] event in
                guard let self, self.acceptsKey(event), self.highlightEnabled else { return .rejected }
                if self.hasResultsForScope { self.loomSearch.moveHighlight(direction) }
                return .invoked
            }, with: self, for: direction < 0 ? .UpArrow : .DownArrow, priority: .modal)
        }
        new.set(handler: { [weak self] event in
            guard let self, self.acceptsKey(event) else { return .rejected }
            guard self.hasResultsForScope, !self.awaitingRows else {
                self.pendingReturn = true
                return .invoked
            }
            if self.marked, self.loomSearch.keyboardSelection(first: false) == nil { return .rejected }
            self.openKeyboardSelection()
            return .invoked
        }, with: self, for: .Return, priority: .modal)
    }

    private func acceptsKey(_ event: NSEvent) -> Bool {
        loomSearch.isInteractive && searchFieldIsFirstResponder && event.modifierFlags.intersection([.option, .command, .control, .shift]).isEmpty
    }

    func openKeyboardSelection() {
        guard let placement = loomSearch.keyboardSelection(first: !marked) else { return }
        handleLoomResult("open", key: placement.key, token: placement.token, detail: "", forceClose: true)
    }

    private var searchFieldIsFirstResponder: Bool {
        if let field = owningSearchField {
            return field.state == .Focus && (loomSearch.currentWindow ?? window)?.firstResponder === field.input
        }
        return (window?.firstResponder as? NSText)?.delegate is LoomSearchField
    }

    func moveLoomSearchSelection(_ direction: Int, wraps: Bool) {
        guard loomSearch.isInteractive, hasResultsForScope,
              let placement = loomSearch.keyboardSelection(direction: direction, wraps: wraps) else { return }
        handleLoomResult("open", key: placement.key, token: placement.token, detail: "")
        loomSearch.menuView?.revealWhenReady(id: placement.key, flash: false)
    }

    private func messageRow(_ key: String, payload: ChatListSearchPayload, size: NSSize? = nil) -> ChatListMessageRowItem? {
        payload.messagesByKey[key].flatMap { makeSearchMessageRow($0, context: context, target: target, initialSize: size ?? screen?.atomicSize.with { $0 } ?? .zero) }
    }

    private func searchPeerRowMenu(peer: Peer, chatPeerId: PeerId? = nil, isRecent: Bool, adPeer: AdPeer? = nil) -> Signal<ChatListRowMenu?, NoError> {
        let context = self.context
        let remove = isRecent ? SearchPeerMenuRemoval(kind: "recent", perform: {
            _ = context.engine.peers.removeRecentlySearchedPeer(peerId: peer.id).start()
        }) : nil
        let openInWindow = target.isForum ? nil : openPeerInWindow(peer, chatPeerId: chatPeerId, adPeer: adPeer)
        return searchPeerMenu(peer: peer, context: context, target: target, canPin: true, remove: remove, adPeer: adPeer, openInWindow: openInWindow)
    }

    private func openPeerInWindow(_ peer: Peer, chatPeerId: PeerId?, adPeer: AdPeer?) -> () -> Void {
        let context = self.context
        return {
            let openPeerId = chatPeerId ?? peer.id
            if let adPeer {
                context.engine.messages.markAdAction(opaqueId: adPeer.opaqueId, media: false, fullscreen: false)
            }
            _ = context.engine.peers.addRecentlySearchedPeer(peerId: openPeerId).start()
            _ = (context.engine.storeSearchPeer(peer) |> deliverOnMainQueue).start(completed: {
                AppActions.perform(.chatListOpenPeerInNewWindow, context, openPeerId)
            })
        }
    }

    private func handleLoomResult(_ action: String, key: String, token: Int, detail: String, forceClose: Bool = false) {
        guard hasResultsForScope, let row = loomSearch.current(key, token: token), let payload = loomSearch.payload else { return }
        let valid = loomSearch.activation(key, token: token)
        let event = loomSearch.menuView?.menuEvent ?? Platform.current.input.nativeEvent
        let isRecent = key.hasPrefix("recent.") || (key.hasPrefix("secret.") && payload.isRecentMode)

        switch action {
        case "open":
            guard row.selectable else { return }
            if row.kind == "stories", payload.storyState != nil {
                if let query {
                    LoomScreens.present("stories.search_results", context: context, native: ["source": SearchStoryListContext.Source.hashtag(searchTags?.peerTag, query), "presentation": theme, "list": globalStorySearchContext as Any])
                }
                return
            }
            loomSearch.select(key)
            activateSearchRow(row, payload: payload, forceClose: forceClose)
        case "separator":
            if key == "separator.15000", let cached = payload.cachedHashtag {
                context.bindings.globalSearch(query ?? "", nil, hasResultsForScope ? cached : nil)
            } else if key == "separator.20000" {
                AppActions.perform(.chatShowHashtagSearchMessages, context, (cleanQuery, searchTags?.myMessages == true, hasResultsForScope ? currentMessagesSearchState : nil))
            } else if key == "separator.0", payload.isRecentMode {
                let context = self.context
                LoomAppUI.ask(L.search.confirmClearHistory, destructive: true, for: context.window) { answer in
                    guard answer.ok else { return }
                    _ = (context.engine.peers.recentlySearchedPeers() |> take(1) |> mapToSignal {
                        combineLatest($0.map { context.engine.peers.removeRecentlySearchedPeer(peerId: $0.peer.peerId) })
                    }).start()
                }
            }
        case "messageSource":
            guard let source = SearchControllerMessaagesSourceValue(id: detail) else { return }
            let changed = messagesSource != source
            messagesSource = source
            if changed { reviseLoomInput() }
        case "control":
            if isRecent {
                if let rawId = row.peerId {
                    _ = context.engine.peers.removeRecentlySearchedPeer(peerId: PeerId(rawId)).start()
                }
            } else if let rawId = row.peerId, let peer = payload.renderedPeersById[rawId]?.peer ?? payload.peersById[rawId] {
                setPeerAsTag?(peer)
            }
        case "miniApp":
            if row.kind == "message" {
                if let item = messageRow(key, payload: payload, size: .zero), item.miniAppCaption != nil {
                    item.openWebApp()
                }
            } else if let peer = loomSearch.peerForKey(key), peer.botInfo?.flags.contains(.hasWebApp) == true {
                AppActions.perform(.featureOpenMainMiniApp, context, .init(peer))
                _ = context.engine.peers.addRecentlySearchedPeer(peerId: peer.id).start()
            }
        case "story":
            guard let peer = loomSearch.peerForKey(key) else { return }
            AppActions.perform(.chatShowStories, context, (false, loomSearch.storyIndex(peerId: peer.id, key: key, token: token), true))
        case "menu":
            var menu: Signal<ChatListRowMenu?, NoError>?
            if row.kind == "message" {
                menu = messageRow(key, payload: payload)?.loomMenu()
            } else if let peer = loomSearch.peerForKey(key) {
                if key == "saved" {
                    menu = searchPeerRowMenu(peer: peer, isRecent: false)
                } else if key.hasPrefix("global.") {
                    menu = searchPeerRowMenu(peer: peer, isRecent: false, adPeer: loomSearch.adForKey(key))
                } else {
                    menu = searchPeerRowMenu(peer: peer, chatPeerId: row.peerId.map(PeerId.init), isRecent: isRecent)
                }
            }
            if let menu { showLoomSearchRowMenu(menu, event: event, valid: valid) }
        case "popular", "popularMenu":
            guard let top = payload.topPeers, let rawId = Int64(detail),
                  let peer = ([top.selfPeer] + top.peers).first(where: { $0.id.toInt64() == rawId }) else { return }
            let saved = peer.id == top.selfPeer.id
            if action == "popular" {
                Analytics.shared.send(AnalyticsEvents.searchResultSelect(resultKind: .recent))
                open(.chatId(.chatList(peer.id), peer.id, -1), nil, false)
                if !saved {
                    _ = context.engine.peers.addRecentlySearchedPeer(peerId: peer.id).start()
                }
            } else {
                let type: PopularItemType = saved ? .savedMessages(peer) : .peer(peer, top.unread[peer.id], top.online[peer.id] == true)
                showLoomSearchRowMenu(popularPeerMenu(for: type, context: context), event: event, valid: valid)
            }
        case "ad":
            if let ad = loomSearch.adForKey(key) {
                let menu = searchSponsoredRowMenu(ad, context: context, report: { [weak loomSearch = self.loomSearch] in loomSearch?.reportAd(key, $0) }, removeAd: { [weak self] adPeer, all in
                    self?.loomSearch.excludeAd(adPeer.opaqueId, all: all)
                })
                showLoomSearchRowMenu(.single(menu), event: event, valid: valid)
            }
        case "approve":
            guard let query, !query.isEmpty else { return }
            approveLoomSearch(query: query, postState: payload.postState, valid: valid)
        case "disclaimer":
            LoomAppUI.info(L.bot.grossingDisclaimerAlertText, title: L.bot.grossingDisclaimerAlertHeader, ok: L.bot.grossingDisclaimerAlertOk, for: context.window)
        default:
            break
        }
    }

    private var cleanQuery: String {
        (query ?? "").replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
    }

    private func approveLoomSearch(query: String, postState: TelegramGlobalPostSearchState?, valid: @escaping () -> Bool) {
        guard let postState else {
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .settings, false, nil, nil))
            return
        }
        let approve: (String, StarsAmount?) -> Void = { [weak self] q, stars in
            guard let self, let window = self.window else { return }
            self.approvedGlobalPostQuery = .init(query: q, price: stars)
            self.reviseLoomInput(keepApproval: true)
            if let stars {
                LoomAppUI.toast(L.globalSearch.payAlertStarsSpent(L.star.listItemCount(Int(stars.value))), for: window)
            }
        }
        if postState.remainingFreeSearches > 0 {
            approve(query, nil)
            return
        }
        let price = postState.price
        let context = self.context
        _ = (context.starsContext.state |> take(1) |> deliverOnMainQueue).startStandalone(next: { state in
            if let state, state.balance.value >= price.value {
                guard valid() else { return }
                approve(query, price)
            } else {
                AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, "global_search", price.value, nil))
            }
        })
    }

    private func showLoomSearchRowMenu(_ signal: Signal<ChatListRowMenu?, NoError>, event: NSEvent?, valid: @escaping () -> Bool) {
        searchMenu.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] menu in
            guard valid(), let menu, let self, let event = self.searchMenuEvent(event) else { return }
            let perform = menu.perform
            let guarded = ChatListRowMenu(record: menu.record, opened: menu.opened, perform: { id in
                if valid() { perform(id) }
            }, hover: menu.hover)
            self.loomSearch.showRowMenu(guarded, event: event)
        }))
    }

    private func searchMenuEvent(_ event: NSEvent?) -> NSEvent? {
        guard let view = loomSearch.menuView else { return nil }
        return event.flatMap { $0.window === view.window ? $0 : nil } ?? view.window.flatMap { window in
            NSEvent.mouseEvent(with: .rightMouseDown, location: window.mouseLocationOutsideOfEventStream, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
    }

    private var analyticsMessageResultKind: AnalyticsEvents.SearchResultSelectResultKind {
        if searchTags?.listType == .globalPosts { return .globalPost }
        guard let tags = searchTags?.messageTags else { return .message }
        if tags == .webPage { return .link }
        if tags == .file { return .file }
        if tags == .music { return .music }
        if tags == .voiceOrInstantVideo { return .voice }
        return .media
    }

    private func activateSearchRow(_ row: ChatListSearchLoomResults.Placement, payload: ChatListSearchPayload, forceClose: Bool) {
        let context = self.context
        var peer: Peer?
        var peerId: PeerId?
        var messageId: MessageId?
        var message: Message?
        var isGlobal = false
        var id: UIChatListEntryId?
        var resultKind: AnalyticsEvents.SearchResultSelectResultKind?
        var isRecentApp = false
        var adPeer: AdPeer?

        switch row.kind {
        case "topic":
            guard let item = payload.topicsByKey[row.key] else { return }
            id = .chatId(item.id, item.renderedPeer.peerId, -1)
            resultKind = .chat
        case "message":
            guard let item = messageRow(row.key, payload: payload) else { return }
            resultKind = analyticsMessageResultKind
            peer = item.peer
            messageId = item.message?.id
            message = item.message
            peerId = item.peerId
            id = item.entryId
            if let message = item.message {
                context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
            }
        case "peer":
            peer = loomSearch.peerForKey(row.key)
            adPeer = loomSearch.adForKey(row.key)
            isRecentApp = row.peerId.map(payload.recentAppIds.contains) ?? false
            if peer != nil {
                if row.key == "saved" {
                    peerId = context.peerId
                    resultKind = .chat
                } else if let rawId = row.peerId {
                    peerId = PeerId(rawId)
                    isGlobal = row.key.hasPrefix("global.")
                    resultKind = isGlobal ? .globalPeer : row.key.hasPrefix("recent.") || (row.key.hasPrefix("secret.") && payload.isRecentMode) ? .recent : .chat
                }
            }
            if let peer {
                if case .savedMessages = target {
                    id = .chatId(.chatList(peer.id), peer.id, -1)
                } else if peerIsChannelForum(peer) {
                    id = .forum(peer.id)
                } else if let peerId {
                    id = .chatId(.chatList(peerId), peerId, -1)
                }
            }
        case "popular":
            peerId = context.peerId
            id = .chatId(.chatList(context.peerId), context.peerId, -1)
            resultKind = .recent
        default:
            break
        }

        if let resultKind {
            Analytics.shared.send(AnalyticsEvents.searchResultSelect(resultKind: resultKind))
        }

        let storedPeer: Signal<PeerId, NoError> = peer.map(context.engine.storeSearchPeer) ?? peerId.map { .single($0) } ?? .complete()

        if let query, let peerId, messageId == nil {
            if let postId = (AppActions.perform(.chatListInApp, context, (query, peerId)) ?? nil)?.postId {
                messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: postId)
            }
        }

        let recently: Signal<Void, NoError> = if let peerId, row.kind != "message" {
            context.engine.peers.addRecentlySearchedPeer(peerId: peerId)
        } else {
            .single(Void())
        }
        _ = combineLatest(storedPeer, recently).start()

        highlightEnabled = false
        loomSearch.clearHighlight()
        marked = true

        let close = forceClose || (messageId == nil && !isGlobal && searchTags?.listType == nil)

        if let message, let tags = searchTags, tags.publicPosts || tags.myMessages {
            if AppActions.perform(.chatFocusHashtagSearchMessage, context, (cleanQuery, tags.myMessages, message)) == true {
                return
            }
        }

        if let peerId, searchTags?.listType == .bots, peer != nil, !isRecentApp {
            AppActions.perform(.chatListPushPeerInfo, context, (context.bindings.rootNavigation(), peerId))
            return
        }

        if let adPeer {
            context.engine.messages.markAdAction(opaqueId: adPeer.opaqueId, media: false, fullscreen: false)
        }

        if let id {
            open(id, messageId, close)
        }
    }

    private func stage(_ event: String) {
        switch event {
        case "connect": connect()
        case "enter": loomSearch.onStage = true
        case "top": loomSearch.scrollToTop()
        case "leave":
            isLoading.set(.single(false))
            loomSearch.onStage = false
            pendingReturn = false
            searchMenu.set(nil)
        default: break
        }
    }

    func updateHighlightEvents(_ hasChat: Bool) {
        highlightEnabled = !hasChat
        if hasChat { loomSearch.clearHighlight() }
    }
}
