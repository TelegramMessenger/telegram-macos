import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
@_exported import PeerMediaPaging
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import PlatformServices
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

typealias PeerMediaHistoryData = (
    peer: Signal<EnginePeer?, NoError>,
    wallpaper: Signal<TelegramWallpaper?, NoError>,
    refreshTags: Signal<Never, NoError>,
    search: (String) -> Signal<[Message], NoError>,
    vote: (MessageId, [Data]) -> Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError>,
    message: (MessageId) -> Signal<EngineMessage?, NoError>,
    close: (MessageId) -> Signal<Void, NoError>
)

func sharedMediaAppearance(_ appearance: Appearance, isEmbeddedInProfile: Bool, profileTheme: PeerMediaProfileColors?) -> Appearance {
    guard isEmbeddedInProfile else { return appearance }
    let current = appearance.presentation
    let presentation = current.bubbled ? current : current.withUpdatedChatMode(true)
    if let profileTheme {
        let colors = current.colors.withMediaBubbleColors(fill: profileTheme.backgroundColor, text: profileTheme.textColor, accent: profileTheme.accentColor)
        return .init(language: appearance.language, presentation: presentation.withUpdatedColors(colors))
    }
    return current.bubbled ? appearance : .init(language: appearance.language, presentation: presentation)
}

enum PeerMediaHistoryDirection: String {
    case newer
    case older
}

struct PeerMediaScrollAnchor: Equatable {
    let row: Int
    let offset: CGFloat
}

open class PeerMediaSearchBase: PeerMediaSearchable {
    let search = Promise<SearchState>(SearchState(state: .None, request: nil))
    private let presentation = ValuePromise<MediaSearchState>(ignoreRepeated: true)
    private var isFocused = false

    public init() {}

    public var mediaSearchValue: Signal<MediaSearchState, NoError> { presentation.get() }

    public func toggleSearch() {
        setSearchValue(.single(SearchState(state: isFocused ? .None : .Focus, request: nil)))
    }

    public func setSearchValue(_ value: Signal<SearchState, NoError>) {
        search.set(value |> deliverOnMainQueue |> beforeNext { [weak self] in self?.isFocused = $0.state == .Focus })
    }

    func measure(_ view: LoomView?, messages: [String: Message]) {
        struct Frame: Encodable { let id: String; let x, y, height: Double }
        struct Viewport: LoomEncodableRecord { let y, top, height: Double; let items: [Frame] }
        guard let view, !messages.isEmpty, let scroll = view.firstScroll() else { return }
        let bounds = view.rect(of: scroll)
        var items: [Frame] = []
        scroll.forEachDescendant { element in
            let key = element.style.id
            guard messages[key] != nil else { return }
            let rect = view.rect(of: element)
            items.append(Frame(id: key, x: rect.minX - bounds.minX, y: rect.minY - bounds.minY, height: rect.height))
        }
        view.runtime.set("viewport", Viewport(y: scroll.scrollOffset.y, top: scroll.contentInsetTop, height: bounds.height - scroll.contentInsetBottom, items: items).loomValue)
    }

    func publish(_ state: MediaSearchState) {
        presentation.set(state)
    }
}

enum PeerMediaHistorySupport {
    static var latestLocation: ChatHistoryLocation {
        .Navigation(index: .upperBound, anchorIndex: .upperBound, count: 100, side: .upper)
    }

    static func samePeer(_ lhs: Peer?, _ rhs: Peer?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (l?, r?): return l === r || l.isEqual(r)
        default: return false
        }
    }

    static func sameCachedData(_ lhs: CachedPeerData?, _ rhs: CachedPeerData?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (l?, r?): return l === r || l.isEqual(to: r)
        default: return false
        }
    }

    static func chatLocationInput(context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?) -> ChatLocationInput {
        threadInfo.map { context.chatLocationInput(for: .thread($0.message), contextHolder: $0.contextHolder) } ?? .peer(peerId: peerId, threadId: nil)
    }

    static func chatMode(threadInfo: ThreadInfo?) -> ChatMode {
        threadInfo.map { .thread(mode: .topic(origin: $0.message.effectiveTopId)) } ?? .history
    }

    static func isLocationAtUpperBound(_ location: ChatHistoryLocation) -> Bool {
        switch location {
        case .Navigation(index: .upperBound, anchorIndex: .upperBound, count: _, side: _),
             .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: _, scrollPosition: _, count: _, animated: _):
            return true
        default:
            return false
        }
    }

    static func visibleAnchor(
        in view: LoomView?,
        entries: [(id: Int, entry: ChatHistoryEntry)],
        rowIdPrefix: String,
        direction: PeerMediaHistoryDirection,
        hasMessage: (ChatHistoryEntry) -> Bool
    ) -> PeerMediaScrollAnchor? {
        guard let view, let scroll = view.firstScroll() else { return nil }
        let viewport = view.rect(of: scroll)
        let ordered = direction == .newer ? entries : Array(entries.reversed())
        for (id, entry) in ordered where hasMessage(entry) {
            guard let element = view.element(id: "\(rowIdPrefix)\(id)") else { continue }
            let rect = view.rect(of: element)
            if rect.intersects(viewport) {
                return PeerMediaScrollAnchor(row: id, offset: rect.minY - viewport.minY)
            }
        }
        return nil
    }

    static func restoreAnchor(_ anchor: PeerMediaScrollAnchor, in view: LoomView?, rowIdPrefix: String) {
        guard let view else { return }
        view.updateNow()
        guard let scroll = view.firstScroll(), let element = view.element(id: "\(rowIdPrefix)\(anchor.row)") else { return }
        let offset = view.rect(of: element).minY - view.rect(of: scroll).minY
        view.scroll(scroll, toOffset: scroll.scrollOffset.y + offset - anchor.offset, animated: false)
    }

    static func nextLocation(
        direction: PeerMediaHistoryDirection,
        laterId: MessageIndex?,
        earlierId: MessageIndex?,
        holeLater: Bool,
        anchorIndex: MessageHistoryAnchorIndex,
        currentLocation: ChatHistoryLocation?,
        count: Int = 100,
        side: TableSavingSide = .lower,
        anchorMessageIndex: () -> MessageIndex?
    ) -> ChatHistoryLocation? {
        let index: MessageHistoryAnchorIndex
        if direction == .newer, laterId == nil {
            guard !holeLater, let currentLocation, !isLocationAtUpperBound(currentLocation), anchorIndex != .upperBound else { return nil }
            index = .upperBound
        } else {
            guard direction == .newer || earlierId != nil,
                  let messageIndex = anchorMessageIndex() else { return nil }
            index = .message(messageIndex)
        }
        let next = ChatHistoryLocation.Navigation(index: index, anchorIndex: index, count: count, side: side)
        return next != currentLocation ? next : nil
    }

    static func selectedPollOptions(in poll: TelegramMediaPoll) -> Set<Data> {
        Set(poll.results.voters?.filter(\.selected).map(\.opaqueIdentifier) ?? [])
    }

    static func deliverPendingVoteFeedback(entries: [ChatHistoryEntry], pending: inout [MessageId: Set<Data>], rows: any PeerMediaChatRowsHost) {
        for (id, expected) in pending {
            guard let entry = entries.first(where: { $0.message?.id == id }) else {
                pending[id] = nil
                continue
            }
            guard let message = entry.message,
                  let poll = message.media.first(where: { $0 is TelegramMediaPoll }) as? TelegramMediaPoll,
                  selectedPollOptions(in: poll) == expected else { continue }
            pending[id] = nil
            DispatchQueue.main.async { [weak rows] in
                rows?.givePollVoteFeedback(message)
            }
        }
    }
}

final class PeerMediaChatRowsDriver {
    struct Page {
        let history: MessageHistoryView
        let initialData: ChatHistoryCombinedInitialData
    }

    struct Config {
        let chatLocation: ChatLocation
        let mode: ChatMode
        let isSavedMessages: Bool
        let tag: MessageTags?
        let scrollTopEvent, voteEvent, closeEvent, revealEvent, voteFailedEvent: String
    }

    private enum VoteOutcome {
        case applied(TelegramMediaPoll?)
        case failed(Value?)
    }

    private static let rowIdPrefix = "m"

    let context: any AccountContextProtocol
    let peerId: PeerId
    let isEmbeddedInProfile: Bool
    let profileTheme: Signal<PeerMediaProfileColors?, NoError>
    let analyticsContext: AnalyticsContext
    private(set) weak var historyView: LoomView?
    let rows: any PeerMediaChatRowsHost
    private let config: Config
    private let location = Promise<ChatHistoryLocation>()
    private let locationContext = Atomic<ChatLocationContextHolder?>(value: nil)
    private let subscription = MetaDisposable()
    private var pollRequests: [MessageId: MetaDisposable] = [:]
    private var untrackedCloseRequests: [MessageId: Disposable] = [:]

    var appearance: Appearance
    var currentLocation = PeerMediaHistorySupport.latestLocation
    var page: Page?
    var paging: PeerMediaHistoryDirection?
    var answers: [MessageId: ChatPollStateData] = [:]
    var revealed: Set<MessageId> = []
    private var voteFeedback: [MessageId: Set<Data>] = [:]
    private var entries: [(id: Int, entry: ChatHistoryEntry)] = []
    private var update: ((Value) -> Void)?
    private var lastScrollY: CGFloat = 0
    private var restoringScroll = false

    var canPage: () -> Bool = { true }
    var onVoted: ((MessageId, TelegramMediaPoll) -> Void)?
    var subscribeExtra: ((DisposableSet) -> Void)?
    var buildPayload: ((TelegramPresentationTheme) -> ([ChatHistoryEntry], ([Value]) -> Value))?

    init<Context: AccountContextProtocol>(
        context: Context,
        peerId: PeerId,
        isEmbeddedInProfile: Bool,
        profileTheme: Signal<PeerMediaProfileColors?, NoError>,
        analyticsContext: AnalyticsContext?,
        config: Config
    ) {
        self.context = context
        self.peerId = peerId
        self.isEmbeddedInProfile = isEmbeddedInProfile
        self.profileTheme = profileTheme
        self.config = config
        self.appearance = sharedMediaAppearance(appAppearance, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: nil)
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        self.analyticsContext = origin
        self.rows = PeerMediaUIHooks.shared.makeChatRowsHost(context, config.chatLocation, config.mode, config.isSavedMessages, origin)
        location.set(.single(currentLocation))
    }

    deinit {
        subscription.dispose()
        for request in pollRequests.values { request.dispose() }
        for request in untrackedCloseRequests.values { request.dispose() }
        rows.clean()
    }

    private(set) var data: PeerMediaHistoryData?

    func configuration(search: @escaping (String) -> Void = { _ in }) -> LoomScreenConfiguration? {
        guard var config = rows.configuration, let appContext = context as? any LoomAppDataAccountProviding else { return nil }
        let (backend, data) = appContext.loomAppData.mediaHistory(peerId: peerId, saved: self.config.isSavedMessages, observe: { update in
            guard let screen = self.screen else { return {} }
            return self.subscribe(screen, update: update)
        }, page: { if let direction = PeerMediaHistoryDirection(rawValue: $0) { self.schedulePage(direction) } },
        vote: vote, close: closePoll, reveal: revealMedia, search: search)
        self.data = data
        let attach = config.configure
        config.configure = { [self] page in
            attach?(page)
            screen = page as? LoomScreenController
            _ = screen?.hostObject("mediaHistory") { backend }
        }
        return config
    }

    private weak var screen: LoomScreenController?

    func resetToLatest() {
        paging = nil
        if currentLocation != PeerMediaHistorySupport.latestLocation {
            page = nil
            currentLocation = PeerMediaHistorySupport.latestLocation
            location.set(.single(currentLocation))
        }
    }

    private func subscribe(_ screen: LoomScreenController, update: @escaping (Value) -> Void) -> () -> Void {
        guard let data else { return {} }
        self.update = update
        historyView = screen.loomView
        if !config.isSavedMessages || screen.analyticsContext == nil { screen.analyticsContext = analyticsContext }
        let send: (String, [Value]) -> Void = { [weak screen] in _ = screen?.handle($0, $1) }
        let config = self.config
        screen.onScroll = { [weak self] y, height in
            guard let self else { return }
            let previousY = self.lastScrollY
            self.lastScrollY = y
            if !self.restoringScroll, y < previousY, y <= height { send(config.scrollTopEvent, []) }
        }

        let window = (historyView?.window as? PlatformWindow) ?? context.hostWindow
        rows.attach(
            window: window,
            vote: { [weak self] id, options, submit in
                guard let row = self?.row(for: id) else { return }
                send(config.voteEvent, [.int(row), .list(options.map { .string($0.base64EncodedString()) }), .bool(submit)])
            },
            closePoll: { [weak self] id in
                if let row = self?.row(for: id) { send(config.closeEvent, [.int(row)]) }
            },
            revealMedia: { [weak self] message in
                guard let row = self?.row(for: message.id) else { return }
                let args: [Value] = config.isSavedMessages ? [.int(row), .string(Self.messageKey(message.id))] : [.int(row)]
                send(config.revealEvent, args)
            }
        )

        let disposables = DisposableSet()
        subscription.set(disposables)
        if let subscribeExtra {
            subscribeExtra(disposables)
        } else {
            disposables.add((combineLatest(appearanceSignal, profileTheme) |> deliverOnMainQueue).start(next: { [weak self] appearance, profileTheme in
                guard let self else { return }
                self.appearance = sharedMediaAppearance(appearance, isEmbeddedInProfile: self.isEmbeddedInProfile, profileTheme: profileTheme)
                self.publish()
            }))
        }
        disposables.add((data.peer |> deliverOnMainQueue).startStrict(next: { [weak self] peer in
            self?.rows.updateMainPeer(peer?._asPeer())
        }))
        let tag = config.tag.map { HistoryViewInputTag.tag($0) }
        let history = location.get() |> mapToSignal { [context, locationContext] location in
            chatHistoryViewForLocation(location, context: context, chatLocation: config.chatLocation, fixedCombinedReadStates: { nil }, tag: tag, chatLocationContextHolder: locationContext)
        } |> deliverOnMainQueue
        disposables.add(history.start(next: { [weak self] result in
            guard let self, case let .HistoryView(view, _, _, initialData) = result,
                  !view.isLoading || !view.entries.isEmpty else { return }
            let anchor = self.paging.flatMap { direction in self.visibleAnchor(config.isSavedMessages ? direction : .newer) }
            self.paging = nil
            self.page = Page(history: view, initialData: initialData)
            self.restoringScroll = anchor != nil
            self.publish()
            if let anchor { PeerMediaHistorySupport.restoreAnchor(anchor, in: self.historyView, rowIdPrefix: Self.rowIdPrefix) }
            self.restoringScroll = false
        }))
        publish()
        return { [weak self, weak screen, weak window] in
            disposables.dispose()
            self?.rows.detach(window: window)
            self?.historyView = nil
            self?.update = nil
            screen?.onScroll = nil
        }
    }

    func publish() {
        guard let update, let buildPayload else { return }
        let presentation = appearance.presentation
        let (chatEntries, wrap) = buildPayload(presentation)
        rows.referencePresentation = presentation
        let ids = rows.update(chatEntries)
        entries = zip(ids, chatEntries).compactMap { id, entry in id.asInt.map { ($0, entry) } }
        update(wrap(ids))
        PeerMediaHistorySupport.deliverPendingVoteFeedback(entries: chatEntries, pending: &voteFeedback, rows: rows)
    }

    private func visibleAnchor(_ direction: PeerMediaHistoryDirection) -> PeerMediaScrollAnchor? {
        let isSaved = config.isSavedMessages
        return PeerMediaHistorySupport.visibleAnchor(in: historyView, entries: entries, rowIdPrefix: Self.rowIdPrefix, direction: direction) {
            isSaved ? $0.firstMessage != nil : $0.message != nil
        }
    }

    func schedulePage(_ direction: PeerMediaHistoryDirection) {
        guard !restoringScroll else { return }
        DispatchQueue.main.async { [weak self] in self?.loadPage(direction) }
    }

    private func loadPage(_ direction: PeerMediaHistoryDirection) {
        guard canPage(), paging == nil, !restoringScroll, let history = page?.history else { return }
        guard let next = PeerMediaHistorySupport.nextLocation(
            direction: direction,
            laterId: history.laterId,
            earlierId: history.earlierId,
            holeLater: history.holeLater,
            anchorIndex: history.anchorIndex,
            currentLocation: currentLocation,
            anchorMessageIndex: {
                guard let anchor = self.visibleAnchor(direction),
                      let entry = self.entry(in: anchor.row) else { return nil }
                return entry.index
            }
        ) else { return }
        currentLocation = next
        paging = direction
        location.set(.single(next))
    }

    static func messageKey(_ id: MessageId) -> String {
        "\(id.peerId.toInt64()):\(id.namespace):\(id.id)"
    }

    private func row(for messageId: MessageId) -> Int? {
        if config.isSavedMessages {
            return entries.first { $0.entry.messages.contains { $0.id == messageId } }?.id
        }
        return entries.first { $0.entry.message?.id == messageId }?.id
    }

    private func entry(in row: Int) -> ChatHistoryEntry? {
        entries.first { $0.id == row }?.entry
    }

    func vote(row: Int, options: [Data], submit: Bool, call: LoomCall) {
        guard let data, let message = entry(in: row)?.message,
              let poll = message.media.first(where: { $0 is TelegramMediaPoll }) as? TelegramMediaPoll,
              options.allSatisfy({ option in poll.options.contains { $0.opaqueIdentifier == option } }),
              pollRequests[message.id] == nil else { return }
        let id = message.id
        answers[id] = ChatPollStateData(identifiers: options, isLoading: submit && !options.isEmpty)
        if submit { voteFeedback[id] = nil }
        publish()
        guard submit else { return }

        untrackedCloseRequests.removeValue(forKey: id)?.dispose()
        let pending = MetaDisposable()
        pollRequests[id] = pending
        let request = data.vote(id, options) |> deliverOnMainQueue
        if options.isEmpty { call.send("pollRetraction", [.int(row), .bool(true)]) }
        let isSaved = config.isSavedMessages
        let result = request
            |> map { VoteOutcome.applied($0) }
            |> `catch` { error -> Signal<VoteOutcome, NoError> in
                if isSaved, case .restrictedToSubscribers = error {
                    return data.message(id) |> map { message in
                        guard let message = message?._asMessage(), let poll = message.anyMedia as? TelegramMediaPoll else { return .failed(nil) }
                        return .failed(SavedMessagesHistory.voteRestriction(poll: poll, chatPeer: message.peers[id.peerId]))
                    }
                }
                return .single(.failed(nil))
            }
            |> deliverOnMainQueue
        let failedEvent = config.voteFailedEvent
        pending.set(result.start(next: { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case let .applied(poll):
                if let poll {
                    self.onVoted?(id, poll)
                    self.voteFeedback[id] = PeerMediaHistorySupport.selectedPollOptions(in: poll)
                }
            case let .failed(restriction):
                call.send(failedEvent, isSaved ? [restriction ?? .null] : [])
            }
        }, completed: { [weak self] in
            if options.isEmpty { call.send("pollRetraction", [.int(row), .bool(false)]) }
            self?.finishVote(id)
        }))
    }

    private func finishVote(_ id: MessageId) {
        pollRequests.removeValue(forKey: id)?.dispose()
        answers[id] = nil
        publish()
    }

    func closePoll(row: Int) {
        guard let data, let message = entry(in: row)?.message,
              !config.isSavedMessages || message.anyMedia is TelegramMediaPoll,
              pollRequests[message.id] == nil else { return }
        let id = message.id
        guard config.isSavedMessages else {
            untrackedCloseRequests.removeValue(forKey: id)?.dispose()
            untrackedCloseRequests[id] = data.close(id).start()
            return
        }
        let pending = MetaDisposable()
        pollRequests[id] = pending
        let request = data.close(id) |> deliverOnMainQueue
        pending.set(request.start(completed: { [weak self] in
            self?.finishVote(id)
        }))
    }

    func revealMedia(row: Int, messageKey: String? = nil) {
        let id = messageKey.map { key in entry(in: row)?.messages.first(where: { Self.messageKey($0.id) == key })?.id } ?? entry(in: row)?.message?.id
        guard let id, revealed.insert(id).inserted else { return }
        publish()
    }
}
