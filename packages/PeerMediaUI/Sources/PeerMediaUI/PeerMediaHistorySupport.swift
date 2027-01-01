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

enum PeerMediaHistoryDirection: String {
    case newer
    case older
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

    func measure(_ screen: LoomScreenController?, messages: [String: EngineRawMessage]) {
        struct Frame: Encodable { let id: String; let x, y, height: Double }
        struct Viewport: LoomEncodableRecord { let y, top, height: Double; let items: [Frame] }
        guard let screen, let view = screen.platformView, !messages.isEmpty, let scroll = view.pageScroll else { return }
        let items = view.visibleRows().filter { messages[$0.key.text] != nil }.map { Frame(id: $0.key.text, x: $0.rect.minX, y: $0.rect.minY, height: $0.rect.height) }
        screen.set("viewport", Viewport(y: scroll.scrollOffset.y, top: scroll.contentInsetTop, height: scroll.frame.height - scroll.contentInsetBottom, items: items).loomValue)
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
    var batch: Int { max(1, screen?.slotValue("batch")?.asInt ?? 1) }
    var chatLocationInput: EngineChatLocationInput { threadInfo.map { context.chatLocationInput(for: .thread($0.message), contextHolder: $0.contextHolder) } ?? .peer(peerId: peerId, threadId: nil) }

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
        let view = screen?.platformView
        let previousSizeChange = view?.onFrameSizeChange
        view?.onFrameSizeChange = { [weak self] previous, current in
            if let self, previous.width != current.width { page.measure(screen, messages: indexed) }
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
}
