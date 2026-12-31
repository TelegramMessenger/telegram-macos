import FeatureNavigation
import AppAnalytics
import ChatCore
import ChatHistoryModel
import ChatModeTypes
@_exported import PeerMediaPaging
import InputDataUI
import LoomApp; import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import PlatformServices
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

func sharedMediaAppearance(_ appearance: Appearance, isEmbeddedInProfile: Bool, profileTheme: ProfileColors?) -> Appearance {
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

final class PeerMediaSearch: PeerMediaSearchable {
    var onTheTop = true
    let search = Promise<SearchState>(SearchState(state: .None, request: nil))
    private let presentation = ValuePromise<MediaSearchState>(ignoreRepeated: true)
    private var isFocused = false

    var mediaSearchValue: Signal<MediaSearchState, NoError> { presentation.get() }

    func toggleSearch() {
        setSearchValue(.single(SearchState(state: isFocused ? .None : .Focus, request: nil)))
    }

    func setSearchValue(_ value: Signal<SearchState, NoError>) {
        search.set(value |> deliverOnMainQueue |> beforeNext { [weak self] in self?.isFocused = $0.state == .Focus })
    }

    func measure(_ view: LoomView?, messages: [String: EngineRawMessage]) {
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
        view.set("viewport", Viewport(y: scroll.scrollOffset.y, top: scroll.contentInsetTop, height: bounds.height - scroll.contentInsetBottom, items: items).loomValue)
    }

    func publish(_ state: MediaSearchState) {
        presentation.set(state)
    }
}

extension ChatInteraction {
    func focusSharedMessage(_ id: EngineMessage.Id, highlight: Bool) {
        focusMessageId(nil, .init(messageId: id, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: highlight), inset: 0))
    }
}

class PeerMediaScope {
    let context: any AccountContextProtocol
    let peerId: EnginePeer.Id
    let threadInfo: ThreadInfo?
    let tags: EngineMessage.Tags
    let chatInteraction: ChatInteraction
    let isEmbeddedInProfile: Bool
    let profileTheme: Signal<ProfileColors?, NoError>
    let analyticsContext: AnalyticsContext
    let page = PeerMediaSearch()
    let searchLoadMore = ValuePipe<Void>()
    let images: LoomMediaImages
    var indexed: [String: EngineRawMessage] = [:]
    var searchState = SearchState(state: .None, request: nil)
    var update: ((Value) -> Void)?
    var galleryContent: InteractionContentViewProtocol?
    weak var screen: LoomScreenController?
    weak var view: LoomView?
    var batch: Int { max(1, view?.value(of: "batch")?.asInt ?? 1) }
    var chatLocationInput: EngineChatLocationInput { PeerMediaHistorySupport.chatLocationInput(context: context, peerId: peerId, threadInfo: threadInfo) }

    init(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, _ threadInfo: ThreadInfo?, _ tags: EngineMessage.Tags, _ interaction: ChatInteraction, _ embedded: Bool, _ profileTheme: Signal<ProfileColors?, NoError>, _ analyticsContext: AnalyticsContext) {
        self.context = context
        self.peerId = peerId
        self.threadInfo = threadInfo
        self.tags = tags
        chatInteraction = interaction
        isEmbeddedInProfile = embedded
        self.profileTheme = profileTheme
        self.analyticsContext = analyticsContext
        images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    func configuration(title: String? = nil, meta: [String: Value] = [:], layers: @escaping LoomHostedLayerFactory, publish: @escaping (String, String, LoomRecord) -> Void) -> LoomScreenConfiguration {
        LoomScreenConfiguration(title: title, state: ["session": "shared"], layers: layers, images: images, meta: meta, configure: { [self] in
            guard let screen = $0 as? LoomScreenController else { return }
            screen.isEmbeddedPage = true
            screen.scrollElasticity = .none
            _ = screen.hostObject("page") { self }
            _ = screen.hostObject("peermedia.search") { self.page }
            self.screen = screen
            screen.onPublish = { value in
                guard case let .record(fields) = value, let action = fields["action"]?.asString else { return }
                publish(action, fields["id"]?.text ?? "", fields)
            }
        })
    }

    func messageAction(_ action: String, on message: EngineRawMessage, grid: Bool) {
        switch action {
        case "select":
            chatInteraction.update { $0.withToggledSelectedMessage(message.id) }
        case "forward" where grid || canForwardMessage(message, chatInteraction: chatInteraction):
            chatInteraction.forwardMessages([message])
        case "delete":
            if grid || (!isRichSharedMediaItem(message) && canDeleteMessage(message, account: context.account, chatLocation: chatInteraction.chatLocation, mode: .history)) {
                chatInteraction.deleteMessages([message.id], nil)
            }
        case "goto" where !grid, "showMessage" where grid:
            chatInteraction.focusSharedMessage(message.id, highlight: grid)
        default:
            break
        }
    }

    func presentSharedGallery(_ message: EngineRawMessage, grid: GalleryAppearType? = nil, file: TelegramMediaFile? = nil) {
        let prefix = grid == nil ? "thumb_" : "art."
        galleryContent = screen?.interactionContent { stableId in
            guard let entry = stableId.base as? ChatHistoryEntryId, case let .message(item) = entry else { return nil }
            return prefix + LoomMediaImages.key(item.id)
        }
        if let file {
            context.openGallery(.file(file, message), from: galleryContent)
            return
        }
        let reversed = grid != nil
        let location = threadInfo.map { ChatLocation.thread($0.message) } ?? chatInteraction.chatLocation
        let opening = GalleryOpening.message(message, type: grid ?? .history, reversed: reversed,
            mode: PeerMediaHistorySupport.chatMode(threadInfo: threadInfo), location: location,
            holder: threadInfo?.contextHolder, cachedData: chatInteraction.presentation.cachedData)
        context.openGallery(opening, from: galleryContent, interactions: GalleryMessageInteractions { [weak self, weak chatInteraction] item in
            let interaction = reversed ? chatInteraction : self?.chatInteraction
            interaction?.focusSharedMessage(item.id, highlight: true)
        })
    }

    func attach(_ update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        view = screen?.loomView
        let previousSizeChange = view?.onFrameSizeChange
        view?.onFrameSizeChange = { [weak self] previous, current in
            if let self, previous.width != current.width { page.measure(view, messages: indexed) }
            previousSizeChange?(previous, current)
        }
        return { [weak view] in view?.onFrameSizeChange = previousSizeChange }
    }

    static func selected(_ selection: Set<EngineMessage.Id>, indexed: [String: EngineRawMessage]) -> [String: Bool] {
        var ids: [String: Bool] = [:]
        for id in selection {
            let key = LoomMediaImages.key(id)
            if indexed[key] != nil { ids[key] = true }
        }
        return ids
    }

    func searchMessages(_ query: String, photos: Bool) -> Signal<[EngineRawMessage]?, NoError> {
        let target = SearchMessagesLocation.peer(peerId: peerId, fromId: nil, tags: tags, reactions: photos ? [] : nil, threadId: threadInfo?.message.threadId, minDate: nil, maxDate: nil)
        return peerMediaSearchMessages(loadMore: searchLoadMore.signal()) { [context] cursor in
            let results = context.engine.messages.searchMessages(location: target, query: query, state: cursor)
            return photos ? (results |> delay(0.2, queue: .concurrentDefaultQueue())) : results
        } |> deliverOnMainQueue
    }
}

enum PeerMediaHistorySupport {
    static var latestLocation: ChatHistoryLocation {
        .Navigation(index: .upperBound, anchorIndex: .upperBound, count: 100, side: .upper)
    }

    static func samePeer(_ lhs: EngineRawPeer?, _ rhs: EngineRawPeer?) -> Bool {
        guard let lhs, let rhs else {
            return lhs == nil && rhs == nil
        }
        return lhs === rhs || lhs.isEqual(rhs)
    }

    static func sameCachedData(_ lhs: EngineCachedPeerData?, _ rhs: EngineCachedPeerData?) -> Bool {
        guard let lhs, let rhs else {
            return lhs == nil && rhs == nil
        }
        return lhs === rhs || lhs.isEqual(to: rhs)
    }

    static func chatLocationInput(context: any AccountContextProtocol, peerId: EnginePeer.Id, threadInfo: ThreadInfo?) -> EngineChatLocationInput {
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
        laterId: EngineMessage.Index?,
        earlierId: EngineMessage.Index?,
        holeLater: Bool,
        anchorIndex: EngineMessageHistoryAnchorIndex,
        currentLocation: ChatHistoryLocation?,
        count: Int = 100,
        side: TableSavingSide = .lower,
        anchorMessageIndex: () -> EngineMessage.Index?
    ) -> ChatHistoryLocation? {
        let index: EngineMessageHistoryAnchorIndex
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

    static func deliverPendingVoteFeedback(entries: [ChatHistoryEntry], pending: inout [EngineMessage.Id: Set<Data>], rows: any PeerMediaChatRowsHost) {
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
                guard let rows, let poll = message.anyMedia as? TelegramMediaPoll else { return }
                rows.givePollVoteFeedback(poll, for: message.id)
            }
        }
    }
}

final class PeerMediaChatRowsDriver: LoomPageBackend {
    struct Page {
        let history: EngineRawMessageHistoryView
        let initialData: ChatHistoryCombinedInitialData
    }

    private enum VoteOutcome {
        case applied(TelegramMediaPoll?)
        case failed(Value?)
    }

    private static let rowIdPrefix = "m"

    let context: any AccountContextProtocol
    let peerId: EnginePeer.Id
    let isEmbeddedInProfile: Bool
    let profileTheme: Signal<ProfileColors?, NoError>
    let analyticsContext: AnalyticsContext
    private(set) weak var historyView: LoomView?
    let rows: any PeerMediaChatRowsHost
    private let chatLocation: ChatLocation
    private let saved: SavedMessagesHistory?
    private var isSavedMessages: Bool { saved != nil }
    private let location = Promise<ChatHistoryLocation>()
    private let locationContext = Atomic<ChatLocationContextHolder?>(value: nil)
    private let subscription = MetaDisposable()
    private var pollRequests: [EngineMessage.Id: MetaDisposable] = [:]
    private var untrackedCloseRequests: [EngineMessage.Id: Disposable] = [:]

    var appearance: Appearance
    var currentLocation = PeerMediaHistorySupport.latestLocation
    var page: Page?
    var paging: PeerMediaHistoryDirection?
    var answers: [EngineMessage.Id: ChatPollStateData] = [:]
    var revealed: Set<EngineMessage.Id> = []
    private var voteFeedback: [EngineMessage.Id: Set<Data>] = [:]
    private var entries: [(id: Int, entry: ChatHistoryEntry)] = []
    private var update: ((Value) -> Void)?
    private var restoringScroll = false

    init?<Context: AccountContextProtocol>(
        context: Context,
        peerId: EnginePeer.Id,
        isEmbeddedInProfile: Bool,
        profileTheme: Signal<ProfileColors?, NoError>,
        analyticsContext: AnalyticsContext?,
        interaction: ChatInteraction,
        isSavedMessages: Bool
    ) {
        self.context = context
        self.peerId = peerId
        self.isEmbeddedInProfile = isEmbeddedInProfile
        self.profileTheme = profileTheme
        saved = isSavedMessages ? SavedMessagesHistory() : nil
        chatLocation = isSavedMessages ? .makeSaved(context.peerId, peerId: peerId) : .peer(peerId)
        let mode: ChatMode = isSavedMessages ? .thread(mode: .saved(origin: .init(peerId: peerId, namespace: 0, id: 0))) : .history
        self.appearance = sharedMediaAppearance(appAppearance, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: nil)
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        self.analyticsContext = origin
        guard let rows = PeerMediaUIHooks.makeChatRowsHost(context, chatLocation, mode, isSavedMessages, origin, interaction) else { return nil }
        self.rows = rows
        location.set(.single(currentLocation))
    }

    deinit {
        subscription.dispose()
        for request in pollRequests.values { request.dispose() }
        for request in untrackedCloseRequests.values { request.dispose() }
        rows.clean()
    }

    func configuration() -> LoomScreenConfiguration? {
        var config = rows.configuration
        let attach = config.configure
        config.configure = { [self] page in
            attach?(page)
            screen = page as? LoomScreenController
            _ = screen?.hostObject("page") { self }
        }
        return config
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == (isSavedMessages ? .mediaSavedMessages : .mediaPolls) else { return nil }
        guard let screen else { return {} }
        return subscribe(screen) { emit(LoomAppDataUpdate($0)) }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard action.operation.rawValue.hasPrefix(isSavedMessages ? "peerMediaSavedMessages." : "peerMediaPolls.") else { return false }
        switch action.fields {
        case .pollsPage(let direction), .savedPage(let direction):
            if let direction = PeerMediaHistoryDirection(rawValue: direction) { schedulePage(direction) }
        case .savedSearch(let query):
            saved?.search(query, in: self)
        case .pollsClose(let row), .savedClose(let row):
            closePoll(row: row)
        case .pollsReveal(let row):
            revealMedia(row: row)
        case .savedReveal(let row, let message):
            revealMedia(row: row, messageKey: message)
        case .pollsVote(let row, let items, let submit), .savedVote(let row, let items, let submit):
            if let options = LoomAppData.pollOptions(.list(items)) { vote(row: row, options: options, submit: submit, call: call) }
        default:
            return false
        }
        return true
    }

    private(set) weak var screen: LoomScreenController?

    func resetToLatest() {
        paging = nil
        if currentLocation != PeerMediaHistorySupport.latestLocation {
            page = nil
            currentLocation = PeerMediaHistorySupport.latestLocation
            location.set(.single(currentLocation))
        }
    }

    private func subscribe(_ screen: LoomScreenController, update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        historyView = screen.loomView
        if !isSavedMessages || screen.analyticsContext == nil { screen.analyticsContext = analyticsContext }
        let send: (String, [Value]) -> Void = { [weak screen] in _ = screen?.handle($0, $1) }
        let isSaved = isSavedMessages
        let window = (historyView?.window as? PlatformWindow) ?? context.hostWindow
        rows.attach(
            window: window,
            vote: { [weak self] id, options, submit in
                guard let row = self?.row(for: id) else { return }
                send(isSaved ? "savedVote" : "pollsVote", [.int(row), .list(options.map { .string($0.base64EncodedString()) }), .bool(submit)])
            },
            closePoll: { [weak self] id in
                if let row = self?.row(for: id) { send(isSaved ? "savedClosePoll" : "pollsClose", [.int(row)]) }
            },
            revealMedia: { [weak self] id in
                guard let row = self?.row(for: id) else { return }
                let args: [Value] = isSaved ? [.int(row), .string(Self.messageKey(id))] : [.int(row)]
                send(isSaved ? "savedRevealMedia" : "pollsReveal", args)
            }
        )

        let disposables = DisposableSet()
        subscription.set(disposables)
        if let saved {
            saved.subscribe(self, disposables: disposables)
        } else {
            disposables.add((combineLatest(appearanceSignal, profileTheme) |> deliverOnMainQueue).start(next: { [weak self] appearance, profileTheme in
                guard let self else { return }
                self.appearance = sharedMediaAppearance(appearance, isEmbeddedInProfile: self.isEmbeddedInProfile, profileTheme: profileTheme)
                self.publish()
            }))
        }
        disposables.add((context.engine.data.subscribe(EngineItem.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStrict(next: { [weak self] peer in
            self?.rows.updateMainPeer(peer)
        }))
        let tag: EngineHistoryViewInputTag? = isSaved ? nil : .tag(.polls)
        let history = location.get() |> mapToSignal { [context, locationContext, chatLocation] location in
            chatHistoryViewForLocation(location, context: context, chatLocation: chatLocation, fixedCombinedReadStates: { nil }, tag: tag, chatLocationContextHolder: locationContext)
        } |> deliverOnMainQueue
        disposables.add(history.start(next: { [weak self] result in
            guard let self, case let .HistoryView(view, _, _, initialData) = result,
                  !view.isLoading || !view.entries.isEmpty else { return }
            let anchor = self.paging.flatMap { direction in self.visibleAnchor(isSaved ? direction : .newer) }
            self.paging = nil
            self.page = Page(history: view, initialData: initialData)
            self.restoringScroll = anchor != nil
            self.publish()
            if let anchor { PeerMediaHistorySupport.restoreAnchor(anchor, in: self.historyView, rowIdPrefix: Self.rowIdPrefix) }
            self.restoringScroll = false
        }))
        publish()
        return { [weak self, weak window] in
            disposables.dispose()
            self?.rows.detach(window: window)
            self?.historyView = nil
            self?.update = nil
        }
    }

    func publish() {
        guard let update else { return }
        let presentation = appearance.presentation
        let hasHistory = page != nil
        let query = saved?.query ?? ""
        let results = saved?.searchResult
        let messages = saved?.matches ?? page?.history.entries ?? []
        let chatEntries: [ChatHistoryEntry] = !isSavedMessages && !hasHistory ? [] : messageEntries(
            messages, renderType: presentation.bubbled ? .bubble : .list, pollAnswersLoading: answers,
            groupingPhotos: isSavedMessages, searchState: results, chatTheme: presentation, mediaRevealed: revealed,
            automaticDownload: page?.initialData.autodownloadSettings ?? .defaultSettings,
            accountPeerId: context.peerId, contentConfig: context.contentConfig
        ).reversed()
        rows.referencePresentation = presentation
        let ids = rows.update(chatEntries)
        entries = zip(ids, chatEntries).compactMap { id, entry in id.asInt.map { ($0, entry) } }
        update(.record(["ready": true, "bubbled": .bool(presentation.bubbled), "hasHistory": .bool(hasHistory),
            "query": .string(query), "hasSearchResult": .bool(results != nil),
            (isSavedMessages ? "isEmbeddedInProfile" : "embeddedInProfile"): .bool(isEmbeddedInProfile),
            "rows": isSavedMessages || hasHistory ? .list(ids) : .null]))
        PeerMediaHistorySupport.deliverPendingVoteFeedback(entries: chatEntries, pending: &voteFeedback, rows: rows)
    }

    private func visibleAnchor(_ direction: PeerMediaHistoryDirection) -> PeerMediaScrollAnchor? {
        let isSaved = isSavedMessages
        return PeerMediaHistorySupport.visibleAnchor(in: historyView, entries: entries, rowIdPrefix: Self.rowIdPrefix, direction: direction) {
            isSaved ? $0.firstMessage != nil : $0.message != nil
        }
    }

    func schedulePage(_ direction: PeerMediaHistoryDirection) {
        guard !restoringScroll else { return }
        DispatchQueue.main.async { [weak self] in self?.loadPage(direction) }
    }

    private func loadPage(_ direction: PeerMediaHistoryDirection) {
        guard saved?.loadMore() != true, paging == nil, !restoringScroll, let history = page?.history else { return }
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

    static func messageKey(_ id: EngineMessage.Id) -> String {
        "\(id.peerId.toInt64()):\(id.namespace):\(id.id)"
    }

    private func row(for messageId: EngineMessage.Id) -> Int? {
        entries.first { isSavedMessages ? $0.entry.messages.contains { $0.id == messageId } : $0.entry.message?.id == messageId }?.id
    }

    private func entry(in row: Int) -> ChatHistoryEntry? {
        entries.first { $0.id == row }?.entry
    }

    func vote(row: Int, options: [Data], submit: Bool, call: LoomCall) {
        guard let message = entry(in: row)?.message,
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
        let engine = context.engine
        let request = engine.messages.requestMessageSelectPollOption(messageId: id, opaqueIdentifiers: options) |> deliverOnMainQueue
        if options.isEmpty { call.send("pollRetraction", [.int(row), .bool(true)]) }
        let isSaved = isSavedMessages
        let result = request
            |> map { VoteOutcome.applied($0) }
            |> `catch` { error -> Signal<VoteOutcome, NoError> in
                if isSaved, case .restrictedToSubscribers = error {
                    return engine.data.get(EngineItem.Messages.Message(id: id)) |> map { message in
                        guard let message = message?._asMessage(), let poll = message.anyMedia as? TelegramMediaPoll else { return .failed(nil) }
                        return .failed(SavedMessagesHistory.voteRestriction(poll: poll, chatPeer: message.peers[id.peerId]))
                    }
                }
                return .single(.failed(nil))
            }
            |> deliverOnMainQueue
        let failedEvent = isSaved ? "savedVoteFailed" : "pollsVoteFailed"
        pending.set(result.start(next: { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case let .applied(poll?):
                self.saved?.voted(id, poll)
                self.voteFeedback[id] = PeerMediaHistorySupport.selectedPollOptions(in: poll)
            case .applied(nil): break
            case let .failed(restriction):
                call.send(failedEvent, isSaved ? [restriction ?? .null] : [])
            }
        }, completed: { [weak self] in
            if options.isEmpty { call.send("pollRetraction", [.int(row), .bool(false)]) }
            self?.finishVote(id)
        }))
    }

    private func finishVote(_ id: EngineMessage.Id) {
        pollRequests.removeValue(forKey: id)?.dispose()
        answers[id] = nil
        publish()
    }

    func closePoll(row: Int) {
        guard let message = entry(in: row)?.message,
              !isSavedMessages || message.anyMedia is TelegramMediaPoll,
              pollRequests[message.id] == nil else { return }
        let id = message.id
        let request = context.engine.messages.requestClosePoll(messageId: id)
        guard isSavedMessages else {
            untrackedCloseRequests.removeValue(forKey: id)?.dispose()
            untrackedCloseRequests[id] = request.start()
            return
        }
        let pending = MetaDisposable()
        pollRequests[id] = pending
        pending.set((request |> deliverOnMainQueue).start(completed: { [weak self] in
            self?.finishVote(id)
        }))
    }

    func revealMedia(row: Int, messageKey: String? = nil) {
        let id = messageKey.map { key in entry(in: row)?.messages.first(where: { Self.messageKey($0.id) == key })?.id } ?? entry(in: row)?.message?.id
        guard let id, revealed.insert(id).inserted else { return }
        publish()
    }
}
